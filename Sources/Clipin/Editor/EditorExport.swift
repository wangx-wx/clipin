import AppKit
import CoreImage
import ClipinCore

/// 导出合成：冻结帧裁剪选区 + 矢量标注按实际像素合成一次。
/// 马赛克只处理涂抹区域的像素化，不复制整图。
enum EditorExport {
    static func renderPNG(
        frozen: CGImage,
        screenFrame: CGRect,
        selection: CGRect,
        scale: CGFloat,
        annotations: [Annotation],
        mosaicImage: (Annotation) -> NSImage?
    ) -> Data? {
        autoreleasepool {
            let pixelSize = CaptureMetrics.pixelSize(of: selection, scale: scale)
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelSize.width,
                pixelsHigh: pixelSize.height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: rep)
            else { return nil }

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            let transform = NSAffineTransform()
            transform.scale(by: scale)
            transform.concat()

            // 优先零拷贝裁剪选区再按 1:1 精确位置绘制，避免 4K/5K 整屏重绘峰值，
            // 同时防止亚像素取整或选区越界时被强行拉伸变形。
            if let plan = CaptureCoordinateConverter.cropPlan(
                selection: selection,
                screenFrame: screenFrame,
                scale: scale,
                imagePixelSize: CGSize(width: frozen.width, height: frozen.height)),
               let cropped = frozen.cropping(to: plan.cropPixelRect) {
                NSImage(cgImage: cropped, size: plan.drawRect.size)
                    .draw(in: plan.drawRect)
            } else {
                let frozenImage = NSImage(cgImage: frozen, size: screenFrame.size)
                frozenImage.draw(in: CGRect(
                    x: screenFrame.minX - selection.minX,
                    y: screenFrame.minY - selection.minY,
                    width: screenFrame.width,
                    height: screenFrame.height))
            }

            let canvasBounds = CGRect(origin: .zero, size: selection.size)
            AnnotationRenderer.drawAll(
                annotations, offset: selection.origin,
                canvasBounds: canvasBounds, mosaicImage: mosaicImage)
            context.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            return rep.representation(using: .png, properties: [:])
        }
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
            return autoreleasepool {
                let input = CIImage(cgImage: cropped)
                let clamped = input.clampedToExtent()
                let radius = max(3, annotation.mosaicStrength * 0.9 * scale)
                guard let blur = CIFilter(
                    name: "CIGaussianBlur",
                    parameters: [kCIInputImageKey: clamped, kCIInputRadiusKey: radius]
                )?.outputImage?.cropped(to: input.extent) else {
                    return nil
                }
                // 使用无缓存软件渲染，避免初始化几十 MB 常驻 Metal/CoreImage 管线缓存。
                let ciContext = CIContext(options: [
                    .useSoftwareRenderer: true,
                    .cacheIntermediates: false,
                ])
                guard let cgBlurred = ciContext.createCGImage(blur, from: input.extent) else {
                    return nil
                }
                return NSImage(cgImage: cgBlurred, size: bounds.size)
            }
        }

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
        let result = NSImage(size: bounds.size, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .none
            smallImage.draw(in: rect)
            return true
        }
        return result
    }
}
