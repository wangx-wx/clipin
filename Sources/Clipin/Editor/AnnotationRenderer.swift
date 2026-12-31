import AppKit
import ClipinCore

extension AnnotationColor {
    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        self.init(
            red: Double(rgb.redComponent),
            green: Double(rgb.greenComponent),
            blue: Double(rgb.blueComponent),
            alpha: Double(rgb.alphaComponent))
    }
}

/// 矢量标注绘制：编辑预览与导出合成共用同一路径，保证所见即所得。
/// 坐标为标注全局坐标减 offset（预览时 offset 为屏幕原点，
/// 导出时 offset 为选区原点）。
enum AnnotationRenderer {
    /// 批量分层绘制（编辑预览与导出合成共用）：
    /// 底层马赛克 → 统一聚光灯压暗蒙版（多聚光灯/重叠均只压暗一次且互不盖黑）→ 聚光灯白框 → 其余矢量标注。
    static func drawAll(
        _ annotations: [Annotation],
        draft: Annotation? = nil,
        offset: CGPoint,
        canvasBounds: CGRect = .zero,
        mosaicImage: (Annotation) -> NSImage?
    ) {
        let plan = AnnotationRenderPlan.build(annotations: annotations, draft: draft)
        for mosaic in plan.mosaics {
            drawMosaic(mosaic, offset: offset, image: mosaicImage(mosaic))
        }
        if !plan.spotlights.isEmpty {
            if !canvasBounds.isEmpty, let dimAlpha = plan.spotlightDimAlpha {
                drawSpotlightMask(
                    plan.spotlights, dimAlpha: dimAlpha,
                    overlap: plan.spotlightsOverlap,
                    offset: offset, canvasBounds: canvasBounds)
            }
            for spotlight in plan.spotlights {
                drawSpotlightBorder(spotlight, offset: offset)
            }
        }
        for annotation in plan.foregrounds {
            draw(
                annotation, offset: offset,
                canvasBounds: canvasBounds, mosaicImage: mosaicImage)
        }
    }

    static func draw(
        _ annotation: Annotation,
        offset: CGPoint,
        canvasBounds: CGRect = .zero,
        mosaicImage: (Annotation) -> NSImage?
    ) {
        let color = annotation.color.nsColor
        switch annotation.kind {
        case .rectangle:
            color.setStroke()
            let path = NSBezierPath(rect: annotation.rect.offsetBy(dx: -offset.x, dy: -offset.y))
            path.lineWidth = annotation.lineWidth
            path.stroke()
        case .roundedRectangle:
            color.setStroke()
            let rect = annotation.rect.offsetBy(dx: -offset.x, dy: -offset.y)
            let radius = min(10, min(rect.width, rect.height) * 0.25)
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            path.lineWidth = annotation.lineWidth
            path.stroke()
        case .ellipse:
            color.setStroke()
            let path = NSBezierPath(ovalIn: annotation.rect.offsetBy(dx: -offset.x, dy: -offset.y))
            path.lineWidth = annotation.lineWidth
            path.stroke()
        case .spotlight:
            drawSpotlight(annotation, offset: offset, canvasBounds: canvasBounds)
        case .arrow:
            drawArrow(annotation, offset: offset, color: color)
        case .brush:
            color.setStroke()
            strokePolyline(
                annotation.points.map { $0.offset(by: offset) },
                lineWidth: annotation.lineWidth)
        case .mosaic:
            drawMosaic(annotation, offset: offset, image: mosaicImage(annotation))
        case .text:
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: annotation.fontSize, weight: .medium),
                .foregroundColor: color,
            ]
            (annotation.text as NSString).draw(
                at: CGPoint(x: annotation.rect.minX - offset.x,
                            y: annotation.rect.minY - offset.y),
                withAttributes: attributes)
        case .badge:
            drawBadge(annotation, offset: offset, color: color)
        }
    }

    private static func drawArrow(_ annotation: Annotation, offset: CGPoint, color: NSColor) {
        guard annotation.points.count >= 2 else { return }
        let start = annotation.points[0].offset(by: offset)
        let end = annotation.points[1].offset(by: offset)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return }

        let ux = dx / length
        let uy = dy / length
        let nx = -uy
        let ny = ux

        switch annotation.arrowStyle {
        case .tapered:
            let headLength = min(length * 0.65, max(14, annotation.lineWidth * 4.6))
            let headHalf = max(6, annotation.lineWidth * 2.1)
            let neckHalf = max(2.2, annotation.lineWidth * 0.85)
            let tailHalf = max(0.7, annotation.lineWidth * 0.22)
            let neck = CGPoint(x: end.x - ux * headLength * 0.82, y: end.y - uy * headLength * 0.82)
            let base = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)

            let path = NSBezierPath()
            path.move(to: CGPoint(x: start.x + nx * tailHalf, y: start.y + ny * tailHalf))
            path.line(to: CGPoint(x: neck.x + nx * neckHalf, y: neck.y + ny * neckHalf))
            path.line(to: CGPoint(x: base.x + nx * headHalf, y: base.y + ny * headHalf))
            path.line(to: end)
            path.line(to: CGPoint(x: base.x - nx * headHalf, y: base.y - ny * headHalf))
            path.line(to: CGPoint(x: neck.x - nx * neckHalf, y: neck.y - ny * neckHalf))
            path.line(to: CGPoint(x: start.x - nx * tailHalf, y: start.y - ny * tailHalf))
            path.close()
            color.setFill()
            path.fill()

        case .filled:
            let headLength = min(length * 0.6, max(13, annotation.lineWidth * 4.2))
            let headHalf = max(5.5, annotation.lineWidth * 1.9)
            let base = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
            if length > headLength {
                color.setStroke()
                let shaft = NSBezierPath()
                shaft.move(to: start)
                shaft.line(to: base)
                shaft.lineWidth = annotation.lineWidth
                shaft.lineCapStyle = .round
                shaft.stroke()
            }
            let head = NSBezierPath()
            head.move(to: end)
            head.line(to: CGPoint(x: base.x + nx * headHalf, y: base.y + ny * headHalf))
            head.line(to: CGPoint(x: base.x - nx * headHalf, y: base.y - ny * headHalf))
            head.close()
            color.setFill()
            head.fill()

        case .line:
            color.setStroke()
            let line = NSBezierPath()
            line.move(to: start)
            line.line(to: end)
            line.lineWidth = annotation.lineWidth
            line.lineCapStyle = .round
            line.stroke()

            let angle = atan2(dy, dx)
            let headLength = max(12, annotation.lineWidth * 4)
            for spread in [CGFloat.pi * 5 / 6, -CGFloat.pi * 5 / 6] {
                let head = NSBezierPath()
                head.move(to: end)
                head.line(to: CGPoint(
                    x: end.x + headLength * cos(angle + spread),
                    y: end.y + headLength * sin(angle + spread)))
                head.lineWidth = annotation.lineWidth
                head.lineCapStyle = .round
                head.stroke()
            }

        case .straight:
            color.setStroke()
            let line = NSBezierPath()
            line.move(to: start)
            line.line(to: end)
            line.lineWidth = annotation.lineWidth
            line.lineCapStyle = .round
            line.stroke()

        case .wavy:
            color.setStroke()
            let amplitude = max(2.8, annotation.lineWidth * 1.15)
            let wavelength = max(12, annotation.lineWidth * 4.5)
            let step: CGFloat = 2.0
            let path = NSBezierPath()
            path.move(to: start)
            var t: CGFloat = step
            while t < length {
                let wave = sin((t / wavelength) * .pi * 2) * amplitude
                path.line(to: CGPoint(
                    x: start.x + ux * t + nx * wave,
                    y: start.y + uy * t + ny * wave))
                t += step
            }
            path.line(to: end)
            path.lineWidth = annotation.lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
    }

    private static func drawSpotlight(
        _ annotation: Annotation, offset: CGPoint, canvasBounds: CGRect
    ) {
        if !canvasBounds.isEmpty {
            drawSpotlightMask(
                [annotation], dimAlpha: annotation.spotlightDimAlpha,
                overlap: false,
                offset: offset, canvasBounds: canvasBounds)
        }
        drawSpotlightBorder(annotation, offset: offset)
    }

    /// 单个或互不重叠的聚光灯直接用 evenOdd 矢量路径填充（零离屏位图开销）；
    /// 仅当多个聚光灯区域相交时启用透明层 + `.clear` 挖空，保证重叠交集依然透亮。
    private static func drawSpotlightMask(
        _ spotlights: [Annotation],
        dimAlpha: CGFloat,
        overlap: Bool,
        offset: CGPoint,
        canvasBounds: CGRect
    ) {
        if !overlap {
            let mask = NSBezierPath(rect: canvasBounds)
            for spotlight in spotlights {
                let rect = spotlight.rect.offsetBy(dx: -offset.x, dy: -offset.y)
                guard rect.width > 0, rect.height > 0 else { continue }
                let radius = min(8, min(rect.width, rect.height) * 0.22)
                mask.append(NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius))
            }
            mask.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(dimAlpha).setFill()
            mask.fill()
            return
        }

        guard let cgContext = NSGraphicsContext.current?.cgContext else { return }
        cgContext.saveGState()
        cgContext.beginTransparencyLayer(in: canvasBounds, auxiliaryInfo: nil)
        cgContext.setFillColor(NSColor.black.withAlphaComponent(dimAlpha).cgColor)
        cgContext.fill(canvasBounds)
        cgContext.setBlendMode(.clear)
        for spotlight in spotlights {
            let rect = spotlight.rect.offsetBy(dx: -offset.x, dy: -offset.y)
            guard rect.width > 0, rect.height > 0 else { continue }
            let radius = min(8, min(rect.width, rect.height) * 0.22)
            let cutout = CGPath(
                roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            cgContext.addPath(cutout)
            cgContext.fillPath()
        }
        cgContext.endTransparencyLayer()
        cgContext.restoreGState()
    }

    private static func drawSpotlightBorder(_ annotation: Annotation, offset: CGPoint) {
        let rect = annotation.rect.offsetBy(dx: -offset.x, dy: -offset.y)
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = min(8, min(rect.width, rect.height) * 0.22)
        let cutout = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = NSColor.white.withAlphaComponent(0.75)
        glow.shadowBlurRadius = 6
        glow.shadowOffset = .zero
        glow.set()
        NSColor.white.setStroke()
        cutout.lineWidth = 2.5
        cutout.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawMosaic(_ annotation: Annotation, offset: CGPoint, image: NSImage?) {
        // 矩形马赛克（新默认）。
        if annotation.points.isEmpty {
            let rect = annotation.rect.offsetBy(dx: -offset.x, dy: -offset.y)
            guard rect.width > 0, rect.height > 0 else { return }
            if annotation.mosaicStyle == .solid {
                annotation.color.nsColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
                return
            }
            guard let image else {
                NSColor.gray.withAlphaComponent(0.45).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
                return
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation =
                annotation.mosaicStyle == .pixel ? .none : .high
            image.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            return
        }

        let points = annotation.points.map { $0.offset(by: offset) }
        guard let image else {
            // 像素化图未就绪时的占位：灰色粗线遮盖，绝不露出原内容。
            NSColor.gray.setStroke()
            strokePolyline(points, lineWidth: annotation.lineWidth)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        let clip = polylinePath(points)
        clip.lineWidth = annotation.lineWidth
        clip.lineCapStyle = .round
        clip.lineJoinStyle = .round
        // 用粗线路径的描边区域作裁剪：先描边到裁剪需借助 CGContext。
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.addPath(clip.cgPath)
            context.setLineWidth(annotation.lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.replacePathWithStrokedPath()
            context.clip()
            let bounds = annotation.bounds.offsetBy(dx: -offset.x, dy: -offset.y)
            NSGraphicsContext.current?.imageInterpolation = .none
            image.draw(in: bounds)
            context.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawBadge(_ annotation: Annotation, offset: CGPoint, color: NSColor) {
        let rect = annotation.rect.offsetBy(dx: -offset.x, dy: -offset.y)
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        let text = "\(annotation.number)"
        let font = NSFont.systemFont(
            ofSize: annotation.badgeSize * 0.55, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: annotation.color.badgeTextIsBlack
                ? NSColor.black : NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(
            at: CGPoint(x: rect.midX - size.width / 2,
                        y: rect.midY - size.height / 2),
            withAttributes: attributes)
    }

    private static func polylinePath(_ points: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.line(to: CGPoint(x: first.x + 0.1, y: first.y))
        }
        for point in points.dropFirst() {
            path.line(to: point)
        }
        return path
    }

    private static func strokePolyline(_ points: [CGPoint], lineWidth: CGFloat) {
        let path = polylinePath(points)
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }
}

extension CGPoint {
    func offset(by origin: CGPoint) -> CGPoint {
        CGPoint(x: x - origin.x, y: y - origin.y)
    }
}
