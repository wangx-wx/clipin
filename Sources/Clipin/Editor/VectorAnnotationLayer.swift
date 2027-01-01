import AppKit
import QuartzCore
import ClipinCore

/// 纯 GPU 矢量标注层：用 CAShapeLayer 渲染聚光灯（含重叠布尔并集 + GPU 发光白边）
/// 以及画笔 / 箭头 / 直线 / 波浪线 / 矩形 / 圆角矩形 / 椭圆，彻底消除编辑期 20~60 MB 的全选区位图缓冲。
@MainActor
final class VectorAnnotationLayer {
    let rootLayer = CALayer()
    private let spotlightMaskLayer = CAShapeLayer()
    private let spotlightBorderLayer = CAShapeLayer()
    private let vectorContainer = CALayer()
    private var shapePool: [CAShapeLayer] = []

    private static let noAnim: [String: CAAction] = [
        "path": NSNull(), "bounds": NSNull(), "position": NSNull(),
        "frame": NSNull(), "hidden": NSNull(), "fillColor": NSNull(),
        "strokeColor": NSNull(), "lineWidth": NSNull(), "shadowColor": NSNull(),
    ]

    init() {
        rootLayer.actions = Self.noAnim
        rootLayer.masksToBounds = true

        spotlightMaskLayer.actions = Self.noAnim
        spotlightMaskLayer.fillRule = .evenOdd
        spotlightMaskLayer.zPosition = 0
        rootLayer.addSublayer(spotlightMaskLayer)

        spotlightBorderLayer.actions = Self.noAnim
        spotlightBorderLayer.fillColor = nil
        spotlightBorderLayer.strokeColor = NSColor.white.cgColor
        spotlightBorderLayer.lineWidth = 2.5
        spotlightBorderLayer.shadowColor = NSColor.white.withAlphaComponent(0.75).cgColor
        spotlightBorderLayer.shadowRadius = 6
        spotlightBorderLayer.shadowOpacity = 1.0
        spotlightBorderLayer.shadowOffset = .zero
        spotlightBorderLayer.zPosition = 1
        rootLayer.addSublayer(spotlightBorderLayer)

        vectorContainer.actions = Self.noAnim
        vectorContainer.zPosition = 2
        rootLayer.addSublayer(vectorContainer)
    }

    func update(
        plan: AnnotationRenderPlan,
        localSelection: CGRect,
        selectionOrigin: CGPoint,
        backingScale: CGFloat
    ) {
        let hasContent = !plan.spotlights.isEmpty || !plan.vectorForegrounds.isEmpty
        rootLayer.isHidden = !hasContent
        guard hasContent else {
            hideAllPooledShapes()
            spotlightMaskLayer.isHidden = true
            spotlightBorderLayer.isHidden = true
            return
        }

        if rootLayer.frame != localSelection {
            rootLayer.frame = localSelection
        }
        let localBounds = CGRect(origin: .zero, size: localSelection.size)
        updateSpotlights(
            plan.spotlights,
            dimAlpha: plan.spotlightDimAlpha,
            overlap: plan.spotlightsOverlap,
            offset: selectionOrigin,
            bounds: localBounds,
            scale: backingScale)
        updateVectorForegrounds(
            plan.vectorForegrounds,
            offset: selectionOrigin,
            scale: backingScale)
    }

    func release() {
        spotlightMaskLayer.path = nil
        spotlightBorderLayer.path = nil
        for layer in shapePool {
            layer.path = nil
            layer.removeFromSuperlayer()
        }
        shapePool.removeAll()
        rootLayer.removeFromSuperlayer()
    }

    // MARK: - 聚光灯（纯矢量 evenOdd / CGPath.union，零离屏位图）

    private func updateSpotlights(
        _ spotlights: [Annotation],
        dimAlpha: CGFloat?,
        overlap: Bool,
        offset: CGPoint,
        bounds: CGRect,
        scale: CGFloat
    ) {
        guard !spotlights.isEmpty, let dimAlpha else {
            spotlightMaskLayer.isHidden = true
            spotlightBorderLayer.isHidden = true
            return
        }

        let cutoutPaths: [CGPath] = spotlights.compactMap { spotlight in
            let rect = spotlight.rect.offsetBy(dx: -offset.x, dy: -offset.y)
            guard rect.width > 0, rect.height > 0 else { return nil }
            let radius = min(8, min(rect.width, rect.height) * 0.22)
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        guard !cutoutPaths.isEmpty else {
            spotlightMaskLayer.isHidden = true
            spotlightBorderLayer.isHidden = true
            return
        }

        let maskPath = CGMutablePath()
        maskPath.addRect(bounds)
        if overlap, cutoutPaths.count > 1 {
            var merged = cutoutPaths[0]
            for next in cutoutPaths.dropFirst() {
                merged = merged.union(next)
            }
            maskPath.addPath(merged)
        } else {
            for cutout in cutoutPaths {
                maskPath.addPath(cutout)
            }
        }

        spotlightMaskLayer.isHidden = false
        spotlightMaskLayer.contentsScale = scale
        spotlightMaskLayer.fillColor = NSColor.black.withAlphaComponent(dimAlpha).cgColor
        spotlightMaskLayer.path = maskPath

        let borderPath = CGMutablePath()
        for cutout in cutoutPaths {
            borderPath.addPath(cutout)
        }
        spotlightBorderLayer.isHidden = false
        spotlightBorderLayer.contentsScale = scale
        spotlightBorderLayer.path = borderPath
    }

    // MARK: - 前景矢量标注（矩形/圆角/椭圆/箭头/画笔）

    private func updateVectorForegrounds(
        _ items: [Annotation],
        offset: CGPoint,
        scale: CGFloat
    ) {
        var usedIndex = 0

        func nextLayer() -> CAShapeLayer {
            let layer: CAShapeLayer
            if usedIndex < shapePool.count {
                layer = shapePool[usedIndex]
            } else {
                layer = CAShapeLayer()
                layer.actions = Self.noAnim
                vectorContainer.addSublayer(layer)
                shapePool.append(layer)
            }
            usedIndex += 1
            layer.isHidden = false
            layer.contentsScale = scale
            return layer
        }

        for item in items {
            let cgColor = item.color.nsColor.cgColor
            switch item.kind {
            case .rectangle:
                let layer = nextLayer()
                let rect = item.rect.offsetBy(dx: -offset.x, dy: -offset.y)
                layer.path = CGPath(rect: rect, transform: nil)
                layer.fillColor = nil
                layer.strokeColor = cgColor
                layer.lineWidth = item.lineWidth
                layer.lineCap = .butt
                layer.lineJoin = .miter

            case .roundedRectangle:
                let layer = nextLayer()
                let rect = item.rect.offsetBy(dx: -offset.x, dy: -offset.y)
                let r = min(10, min(rect.width, rect.height) * 0.25)
                layer.path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
                layer.fillColor = nil
                layer.strokeColor = cgColor
                layer.lineWidth = item.lineWidth
                layer.lineCap = .butt
                layer.lineJoin = .round

            case .ellipse:
                let layer = nextLayer()
                let rect = item.rect.offsetBy(dx: -offset.x, dy: -offset.y)
                layer.path = CGPath(ellipseIn: rect, transform: nil)
                layer.fillColor = nil
                layer.strokeColor = cgColor
                layer.lineWidth = item.lineWidth

            case .brush:
                let layer = nextLayer()
                layer.path = Self.polylinePath(item.points, offset: offset)
                layer.fillColor = nil
                layer.strokeColor = cgColor
                layer.lineWidth = item.lineWidth
                layer.lineCap = .round
                layer.lineJoin = .round

            case .arrow:
                let parts = Self.arrowPaths(for: item, offset: offset)
                if let strokePath = parts.stroke {
                    let layer = nextLayer()
                    layer.path = strokePath
                    layer.fillColor = nil
                    layer.strokeColor = cgColor
                    layer.lineWidth = item.lineWidth
                    layer.lineCap = .round
                    layer.lineJoin = .round
                }
                if let fillPath = parts.fill {
                    let layer = nextLayer()
                    layer.path = fillPath
                    layer.fillColor = cgColor
                    layer.strokeColor = nil
                }

            case .text, .badge, .mosaic, .spotlight:
                break
            }
        }

        while usedIndex < shapePool.count {
            shapePool[usedIndex].isHidden = true
            usedIndex += 1
        }
    }

    private func hideAllPooledShapes() {
        for layer in shapePool {
            layer.isHidden = true
        }
    }

    // MARK: - 矢量路径构造（与 AnnotationRenderer 几何完全一致）

    private static func polylinePath(_ points: [CGPoint], offset: CGPoint) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        let start = first.offset(by: offset)
        path.move(to: start)
        if points.count == 1 {
            path.addLine(to: CGPoint(x: start.x + 0.1, y: start.y))
        }
        for point in points.dropFirst() {
            path.addLine(to: point.offset(by: offset))
        }
        return path
    }

    private static func arrowPaths(
        for annotation: Annotation,
        offset: CGPoint
    ) -> (stroke: CGPath?, fill: CGPath?) {
        guard annotation.points.count >= 2 else { return (nil, nil) }
        let start = annotation.points[0].offset(by: offset)
        let end = annotation.points[1].offset(by: offset)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return (nil, nil) }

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
            let fill = CGMutablePath()
            fill.move(to: CGPoint(x: start.x + nx * tailHalf, y: start.y + ny * tailHalf))
            fill.addLine(to: CGPoint(x: neck.x + nx * neckHalf, y: neck.y + ny * neckHalf))
            fill.addLine(to: CGPoint(x: base.x + nx * headHalf, y: base.y + ny * headHalf))
            fill.addLine(to: end)
            fill.addLine(to: CGPoint(x: base.x - nx * headHalf, y: base.y - ny * headHalf))
            fill.addLine(to: CGPoint(x: neck.x - nx * neckHalf, y: neck.y - ny * neckHalf))
            fill.addLine(to: CGPoint(x: start.x - nx * tailHalf, y: start.y - ny * tailHalf))
            fill.closeSubpath()
            return (nil, fill)

        case .filled:
            let headLength = min(length * 0.6, max(13, annotation.lineWidth * 4.2))
            let headHalf = max(5.5, annotation.lineWidth * 1.9)
            let base = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
            var shaft: CGMutablePath?
            if length > headLength {
                let s = CGMutablePath()
                s.move(to: start)
                s.addLine(to: base)
                shaft = s
            }
            let head = CGMutablePath()
            head.move(to: end)
            head.addLine(to: CGPoint(x: base.x + nx * headHalf, y: base.y + ny * headHalf))
            head.addLine(to: CGPoint(x: base.x - nx * headHalf, y: base.y - ny * headHalf))
            head.closeSubpath()
            return (shaft, head)

        case .line:
            let stroke = CGMutablePath()
            stroke.move(to: start)
            stroke.addLine(to: end)
            let angle = atan2(dy, dx)
            let headLength = max(12, annotation.lineWidth * 4)
            for spread in [CGFloat.pi * 5 / 6, -CGFloat.pi * 5 / 6] {
                stroke.move(to: end)
                stroke.addLine(to: CGPoint(
                    x: end.x + headLength * cos(angle + spread),
                    y: end.y + headLength * sin(angle + spread)))
            }
            return (stroke, nil)

        case .straight:
            let stroke = CGMutablePath()
            stroke.move(to: start)
            stroke.addLine(to: end)
            return (stroke, nil)

        case .wavy:
            let amplitude = max(2.8, annotation.lineWidth * 1.15)
            let wavelength = max(12, annotation.lineWidth * 4.5)
            let step: CGFloat = 2.0
            let stroke = CGMutablePath()
            stroke.move(to: start)
            var t: CGFloat = step
            while t < length {
                let wave = sin((t / wavelength) * .pi * 2) * amplitude
                stroke.addLine(to: CGPoint(
                    x: start.x + ux * t + nx * wave,
                    y: start.y + uy * t + ny * wave))
                t += step
            }
            stroke.addLine(to: end)
            return (stroke, nil)
        }
    }
}
