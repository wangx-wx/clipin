import AppKit
import ClipinCore

/// 编辑画布：冻结帧底图 + 选区外压暗 + 矢量标注 + 选中框 + 尺寸标签。
/// 鼠标事件转交 EditorController 处理。
@MainActor
final class EditorView: NSView {
    weak var controller: EditorController?
    let screen: NSScreen
    let frozenCGImage: CGImage

    init(screen: NSScreen, frozenCGImage: CGImage) {
        self.screen = screen
        self.frozenCGImage = frozenCGImage
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
    }

    /// 冻结帧放独立图层：拖选区/画标注重绘只画压暗与标注，
    /// 不每帧重绘整屏图（闪动与卡顿来源）。控制器 show 时调用。
    func installFrozenLayer(baseFrame: CGRect) {
        let frozenLayer = CALayer()
        frozenLayer.actions = [
            "contents": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
        ]
        frozenLayer.frame = localRect(baseFrame)
        frozenLayer.contents = frozenCGImage
        frozenLayer.contentsGravity = .resize
        frozenLayer.contentsScale = screen.backingScaleFactor
        frozenLayer.zPosition = -1
        layer?.addSublayer(frozenLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func globalPoint(from event: NSEvent) -> CGPoint {
        CGPoint(
            x: event.locationInWindow.x + screen.frame.minX,
            y: event.locationInWindow.y + screen.frame.minY)
    }

    private func localRect(_ global: CGRect) -> CGRect {
        global.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
    }

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        controller?.mouseDown(at: globalPoint(from: event), clickCount: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) {
        controller?.mouseDragged(to: globalPoint(from: event))
    }

    override func mouseUp(with event: NSEvent) {
        controller?.mouseUp(at: globalPoint(from: event))
    }

    override func rightMouseDown(with event: NSEvent) {
        controller?.cancel()
    }

    override func mouseMoved(with event: NSEvent) {
        controller?.updateCursor(at: globalPoint(from: event))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil))
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let controller else { return }

        let selection = controller.selection
        let local = localRect(selection)

        // 贴图编辑只编辑图片本身，不画选区外蒙版。
        if !controller.lockSelection {
            let dimPath = NSBezierPath(rect: bounds)
            dimPath.appendRect(local)
            dimPath.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.35).setFill()
            dimPath.fill()
        }

        // 标注裁剪在选区内绘制。
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: local).addClip()
        let offset = screen.frame.origin
        AnnotationRenderer.drawAll(
            controller.state.annotations,
            draft: controller.draft,
            offset: offset,
            canvasBounds: local
        ) { [weak controller] item in
            controller?.mosaicImage(for: item)
        }
        NSGraphicsContext.restoreGraphicsState()

        if let selected = controller.state.selected {
            drawSelectionBox(around: localRect(selected.bounds))
        }

        if !controller.lockSelection {
            Theme.accent.setStroke()
            let border = NSBezierPath(rect: local)
            border.lineWidth = 1.5
            border.stroke()
            drawHandles(around: local)
            drawSizeLabel(selection: selection, placement: controller.toolbarPlacement)
        }
    }

    private func drawSelectionBox(around rect: CGRect) {
        let box = rect.insetBy(dx: -4, dy: -4)
        Theme.accent.setStroke()
        let path = NSBezierPath(rect: box)
        path.lineWidth = 1
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.stroke()
    }

    private func drawHandles(around rect: CGRect) {
        let size: CGFloat = 7
        let centers = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.midX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.midY),
            CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.midX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
        ]
        for center in centers {
            let handle = CGRect(
                x: center.x - size / 2, y: center.y - size / 2,
                width: size, height: size)
            NSColor.white.setFill()
            NSBezierPath(rect: handle).fill()
            NSColor.black.withAlphaComponent(0.25).setStroke()
            NSBezierPath(rect: handle).stroke()
        }
    }

    private func drawSizeLabel(selection: CGRect, placement: ToolbarPlacementKind) {
        let pixelSize = CaptureMetrics.pixelSize(
            of: selection, scale: screen.backingScaleFactor)
        let text = CaptureMetrics.labelText(for: pixelSize)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let labelSize = CGSize(width: textSize.width + 16, height: textSize.height + 8)
        let globalFrame = ToolbarPlacement.labelFrame(
            selection: selection, labelSize: labelSize,
            placement: placement, in: screen.frame)
        let frame = localRect(globalFrame)
        NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 0.85).setFill()
        NSBezierPath(
            roundedRect: frame,
            xRadius: frame.height / 2,
            yRadius: frame.height / 2).fill()
        (text as NSString).draw(
            at: CGPoint(x: frame.minX + 8, y: frame.minY + 4),
            withAttributes: attributes)
    }
}
