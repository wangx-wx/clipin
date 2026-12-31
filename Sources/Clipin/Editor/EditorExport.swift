import Accelerate
import AppKit
import ClipinCore
import ImageIO
import UniformTypeIdentifiers

/// 导出合成：冻结帧裁剪选区 + 矢量标注按实际像素合成一次。
/// 改用纯 CGContext + ImageIO (CGImageDestination) 编码，消除 NSBitmapImageRep 额外拷贝。
enum EditorExport {
    @MainActor
    static func renderCompositeImage(
        frozen: CGImage,
        screenFrame: CGRect,
        selection: CGRect,
        scale: CGFloat,
        annotations: [Annotation],
        mosaicImage: (Annotation) -> NSImage?
    ) -> CGImage? {
        autoreleasepool {
            let pixelSize = CaptureMetrics.pixelSize(of: selection, scale: scale)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            guard let cgContext = CGContext(
                data: nil,
                width: pixelSize.width,
                height: pixelSize.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo)
            else { return nil }

            let nsContext = NSGraphicsContext(cgContext: cgContext, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsContext
            cgContext.scaleBy(x: scale, y: scale)

            // 优先零拷贝裁剪选区再按 1:1 精确位置绘制，避免 4K/5K 整屏重绘峰值，
            // 同时防止亚像素取整或选区越界时被强行拉伸变形。
            if let plan = CaptureCoordinateConverter.cropPlan(
                selection: selection,
                screenFrame: screenFrame,
                scale: scale,
                imagePixelSize: CGSize(width: frozen.width, height: frozen.height)),
               let cropped = frozen.cropping(to: plan.cropPixelRect) {
                cgContext.draw(cropped, in: plan.drawRect)
            } else {
                cgContext.draw(frozen, in: CGRect(
                    x: screenFrame.minX - selection.minX,
                    y: screenFrame.minY - selection.minY,
                    width: screenFrame.width,
                    height: screenFrame.height))
            }

            let canvasBounds = CGRect(origin: .zero, size: selection.size)
            AnnotationRenderer.drawAll(
                annotations, offset: selection.origin,
                canvasBounds: canvasBounds, mosaicImage: mosaicImage)
            nsContext.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            return cgContext.makeImage()
        }
    }

    /// 线程安全纯 ImageIO PNG 编码，可在后台线程执行以与主线程窗口释放错峰。
    nonisolated static func encodePNG(_ cgImage: CGImage) -> Data? {
        autoreleasepool {
            let mutableData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(
                mutableData, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(dest, cgImage, nil)
            guard CGImageDestinationFinalize(dest) else { return nil }
            return mutableData as Data
        }
    }

    @MainActor
    static func renderPNG(
        frozen: CGImage,
        screenFrame: CGRect,
        selection: CGRect,
        scale: CGFloat,
        annotations: [Annotation],
        mosaicImage: (Annotation) -> NSImage?
    ) -> Data? {
        guard let composite = renderCompositeImage(
            frozen: frozen,
            screenFrame: screenFrame,
            selection: selection,
            scale: scale,
            annotations: annotations,
            mosaicImage: mosaicImage)
        else { return nil }
        return encodePNG(composite)
    }

    /// 马赛克涂抹区域像素化：裁剪冻结帧对应区域，缩小再以
    /// 无插值放大绘制，块大小由强度决定。
    static func makeMosaicImage(
        frozen: CGImage,
        annotation: Annotation,
        screenFrame: CGRect,
        scale: CGFloat
    ) -> NSImage? {
        if annotation.mosaicStyle == .solid { return nil }
        let bounds = annotation.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let pixelRect = CaptureCoordinateConverter.pixelRect(
            selection: bounds, screenFrame: screenFrame, scale: scale)
        let integral = pixelRect.integral.intersection(
            CGRect(x: 0, y: 0, width: frozen.width, height: frozen.height))
        guard integral.width >= 1, integral.height >= 1,
              let cropped = frozen.cropping(to: integral)
        else { return nil }

        if annotation.mosaicStyle == .blur {
            return Self.makeVImageBlurImage(
                cropped: cropped,
                radius: max(3, annotation.mosaicStrength * 0.9 * scale),
                logicalSize: bounds.size)
        }

        return autoreleasepool {
            let block = max(2, annotation.mosaicStrength)
            let smallWidth = max(1, Int(bounds.width / block))
            let smallHeight = max(1, Int(bounds.height / block))
            guard let smallRep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: smallWidth,
                pixelsHigh: smallHeight,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0),
                let smallContext = NSGraphicsContext(bitmapImageRep: smallRep)
            else { return nil }

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = smallContext
            smallContext.imageInterpolation = .medium
            NSImage(cgImage: cropped, size: bounds.size).draw(
                in: CGRect(x: 0, y: 0, width: smallWidth, height: smallHeight))
            smallContext.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()

            let smallImage = NSImage(size: CGSize(width: smallWidth, height: smallHeight))
            smallImage.addRepresentation(smallRep)
            // 返回以 bounds 逻辑尺寸绘制的图，绘制时关插值形成马赛克块。
            return NSImage(size: bounds.size, flipped: false) { rect in
                NSGraphicsContext.current?.imageInterpolation = .none
                smallImage.draw(in: rect)
                return true
            }
        }
    }

    /// 使用 Accelerate vImage 3-pass BoxConvolve 实现高斯模糊：
    /// 彻底绕过 CoreImage/CIContext（避免单次调用拉起 100+ MB 运行时与管线缓存），耗时 < 2ms。
    private static func makeVImageBlurImage(
        cropped: CGImage,
        radius: CGFloat,
        logicalSize: CGSize
    ) -> NSImage? {
        autoreleasepool {
            let width = cropped.width
            let height = cropped.height
            guard width > 0, height > 0 else { return nil }
            let bytesPerRow = width * 4
            let byteCount = bytesPerRow * height
            guard let srcData = malloc(byteCount),
                  let dstData = malloc(byteCount)
            else { return nil }
            defer {
                free(srcData)
                free(dstData)
            }
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            guard let ctx = CGContext(
                data: srcData, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: colorSpace, bitmapInfo: bitmapInfo)
            else { return nil }
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))

            var kernel = UInt32(max(3, Int((radius * 1.5).rounded())))
            if kernel % 2 == 0 { kernel += 1 }
            kernel = min(kernel, UInt32(max(3, min(width, height) * 2 - 1)))
            if kernel % 2 == 0 { kernel -= 1 }

            var bufA = vImage_Buffer(
                data: srcData, height: vImagePixelCount(height),
                width: vImagePixelCount(width), rowBytes: bytesPerRow)
            var bufB = vImage_Buffer(
                data: dstData, height: vImagePixelCount(height),
                width: vImagePixelCount(width), rowBytes: bytesPerRow)
            let flags = vImage_Flags(kvImageEdgeExtend)
            vImageBoxConvolve_ARGB8888(&bufA, &bufB, nil, 0, 0, kernel, kernel, nil, flags)
            vImageBoxConvolve_ARGB8888(&bufB, &bufA, nil, 0, 0, kernel, kernel, nil, flags)
            vImageBoxConvolve_ARGB8888(&bufA, &bufB, nil, 0, 0, kernel, kernel, nil, flags)

            guard let outCtx = CGContext(
                data: dstData, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: colorSpace, bitmapInfo: bitmapInfo),
                let cgBlurred = outCtx.makeImage()
            else { return nil }
            return NSImage(cgImage: cgBlurred, size: logicalSize)
        }
    }
}
