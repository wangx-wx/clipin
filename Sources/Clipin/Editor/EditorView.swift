import AppKit
import QuartzCore
import ClipinCore

/// 编辑画布容器：冻结帧底图 + 矢量 CAShapeLayer（压暗/边框/手柄/选中框）+ 选区尺寸标注子视图。
/// 通过 wantsUpdateLayer 避免为整屏视图分配全屏位图 Backing Store，大幅降低编辑期内存峰值。
@MainActor
final class EditorView: NSView {
    weak var controller: EditorController?
    let screen: NSScreen
    let frozenCGImage: CGImage

    private var frozenLayer: CALayer?
    private let dimLayer = CAShapeLayer()
    private let mosaicCanvas = RasterAnnotationCanvasView(mode: .mosaics)
    private let vectorOverlay = VectorAnnotationLayer()
    private let foregroundRasterCanvas = RasterAnnotationCanvasView(mode: .textAndBadges)
    private let selectionBoxLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let sizeBadgeBackground = CALayer()
    private let sizeBadgeText = CATextLayer()

    init(screen: NSScreen, frozenCGImage: CGImage) {
        self.screen = screen
        self.frozenCGImage = frozenCGImage
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setupLayers()
    }

    override var wantsUpdateLayer: Bool { true }

    private func setupLayers() {
        guard let root = layer else { return }
        let noAnim: [String: CAAction] = [
            "path": NSNull(), "bounds": NSNull(), "position": NSNull(),
            "frame": NSNull(), "hidden": NSNull(), "contents": NSNull(),
            "string": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull(),
        ]

        dimLayer.actions = noAnim
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.35).cgColor
        dimLayer.zPosition = 0
        root.addSublayer(dimLayer)

        mosaicCanvas.wantsLayer = true
        mosaicCanvas.layer?.zPosition = 0.5
        addSubview(mosaicCanvas)

        vectorOverlay.rootLayer.zPosition = 1
        root.addSublayer(vectorOverlay.rootLayer)

        foregroundRasterCanvas.wantsLayer = true
        foregroundRasterCanvas.layer?.zPosition = 1.5
        addSubview(foregroundRasterCanvas)

        selectionBoxLayer.actions = noAnim
        selectionBoxLayer.fillColor = nil
        selectionBoxLayer.lineWidth = 1
        selectionBoxLayer.lineDashPattern = [4, 3]
        selectionBoxLayer.zPosition = 2
        root.addSublayer(selectionBoxLayer)

        borderLayer.actions = noAnim
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.5
        borderLayer.zPosition = 3
        root.addSublayer(borderLayer)

        handlesLayer.actions = noAnim
        handlesLayer.fillColor = NSColor.white.cgColor
        handlesLayer.strokeColor = NSColor.black.withAlphaComponent(0.25).cgColor
        handlesLayer.lineWidth = 1
        handlesLayer.zPosition = 4
        root.addSublayer(handlesLayer)

        sizeBadgeBackground.actions = noAnim
        sizeBadgeBackground.backgroundColor = NSColor(
            srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 0.85).cgColor
        sizeBadgeBackground.zPosition = 5
        sizeBadgeText.actions = noAnim
        sizeBadgeText.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeBadgeText.fontSize = 11
        sizeBadgeText.foregroundColor = NSColor.white.cgColor
        sizeBadgeText.alignmentMode = .center
        sizeBadgeText.contentsScale = screen.backingScaleFactor
        sizeBadgeBackground.addSublayer(sizeBadgeText)
        root.addSublayer(sizeBadgeBackground)
    }

    /// 冻结帧放独立图层：拖选区/画标注重绘只更新轻量矢量层与选区标注层；
    /// 若原图明显超分（如 4K 贴图在 1x 屏编辑），仅显示层按屏降采样，导出仍用原图。
    func installFrozenLayer(baseFrame: CGRect) {
        let frozenLayer = CALayer()
        frozenLayer.actions = [
            "contents": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
        ]
        frozenLayer.frame = localRect(baseFrame)
        let displayImage = Self.makeDisplayImageIfNeeded(
            frozenCGImage,
            displaySize: baseFrame.size,
            backingScale: screen.backingScaleFactor) ?? frozenCGImage
        frozenLayer.contents = displayImage
        frozenLayer.contentsGravity = .resize
        frozenLayer.contentsScale = screen.backingScaleFactor
        frozenLayer.zPosition = -1
        layer?.addSublayer(frozenLayer)
        self.frozenLayer = frozenLayer
    }

    /// 关闭前显式清空冻结帧图层纹理引用，加速 WindowServer / CoreAnimation 释放 GPU 表面。
    func releaseSurface() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frozenLayer?.contents = nil
        frozenLayer?.removeFromSuperlayer()
        frozenLayer = nil
        vectorOverlay.release()
        mosaicCanvas.controller = nil
        mosaicCanvas.isHidden = true
        foregroundRasterCanvas.controller = nil
        foregroundRasterCanvas.isHidden = true
        CATransaction.commit()
    }

    private static func makeDisplayImageIfNeeded(
        _ source: CGImage,
        displaySize: CGSize,
        backingScale: CGFloat
    ) -> CGImage? {
        guard let target = CaptureMetrics.displayLayerPixelSize(
            imagePixelSize: CGSize(width: source.width, height: source.height),
            displaySize: displaySize,
            backingScale: backingScale)
        else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: target.width,
            height: target.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
        return ctx.makeImage()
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

    // MARK: - 图层同步（零全屏位图缓冲）

    override func updateLayer() {
        guard let controller else { return }
        let selection = controller.selection
        let local = localRect(selection)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if controller.lockSelection {
            dimLayer.isHidden = true
            borderLayer.isHidden = true
            handlesLayer.isHidden = true
            sizeBadgeBackground.isHidden = true
        } else {
            dimLayer.isHidden = false
            let dimPath = CGMutablePath()
            dimPath.addRect(bounds)
            dimPath.addRect(local)
            dimLayer.path = dimPath

            borderLayer.isHidden = false
            borderLayer.strokeColor = Theme.accent.cgColor
            borderLayer.path = CGPath(rect: local, transform: nil)

            handlesLayer.isHidden = false
            handlesLayer.path = Self.handlesPath(around: local)

            updateSizeLabel(selection: selection, placement: controller.toolbarPlacement)
        }

        if let selected = controller.state.selected {
            selectionBoxLayer.isHidden = false
            selectionBoxLayer.strokeColor = Theme.accent.cgColor
            let box = localRect(selected.bounds).insetBy(dx: -4, dy: -4)
            selectionBoxLayer.path = CGPath(rect: box, transform: nil)
        } else {
            selectionBoxLayer.isHidden = true
        }

        let plan = AnnotationRenderPlan.build(
            annotations: controller.state.annotations,
            draft: controller.draft)
        vectorOverlay.update(
            plan: plan,
            localSelection: local,
            selectionOrigin: selection.origin,
            backingScale: screen.backingScaleFactor)

        syncRasterCanvas(
            mosaicCanvas,
            items: plan.mosaics,
            selection: selection,
            controller: controller)
        syncRasterCanvas(
            foregroundRasterCanvas,
            items: plan.foregrounds.filter { $0.kind == .text || $0.kind == .badge },
            selection: selection,
            controller: controller)

        CATransaction.commit()
    }

    private func syncRasterCanvas(
        _ canvas: RasterAnnotationCanvasView,
        items: [Annotation],
        selection: CGRect,
        controller: EditorController
    ) {
        let subPlan = AnnotationRenderPlan(
            mosaics: canvas.mode == .mosaics ? items : [],
            spotlights: [],
            spotlightDimAlpha: nil,
            foregrounds: canvas.mode == .textAndBadges ? items : [])
        guard let globalBounds = subPlan.rasterBounds(clippedTo: selection) else {
            canvas.controller = nil
            canvas.items = []
            canvas.isHidden = true
            return
        }
        let localBounds = localRect(globalBounds)
        canvas.controller = controller
        canvas.items = items
        canvas.canvasOrigin = globalBounds.origin
        if canvas.frame != localBounds {
            canvas.frame = localBounds
        }
        canvas.isHidden = false
        canvas.needsDisplay = true
    }

    private func updateSizeLabel(selection: CGRect, placement: ToolbarPlacementKind) {
        let pixelSize = CaptureMetrics.pixelSize(
            of: selection, scale: screen.backingScaleFactor)
        let text = CaptureMetrics.labelText(for: pixelSize)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let labelSize = CGSize(width: ceil(textSize.width) + 16, height: ceil(textSize.height) + 8)
        let globalFrame = ToolbarPlacement.labelFrame(
            selection: selection, labelSize: labelSize,
            placement: placement, in: screen.frame)
        let frame = localRect(globalFrame)
        sizeBadgeBackground.isHidden = false
        sizeBadgeBackground.frame = frame
        sizeBadgeBackground.cornerRadius = frame.height / 2
        sizeBadgeText.string = text
        sizeBadgeText.frame = CGRect(
            x: 0,
            y: floor((frame.height - textSize.height) / 2),
            width: frame.width,
            height: ceil(textSize.height))
    }

    var visibleRasterCanvasFramesForTesting: [CGRect] {
        [mosaicCanvas, foregroundRasterCanvas]
            .filter { !$0.isHidden }
            .map(\.frame)
    }

    static func handlesPath(around rect: CGRect) -> CGPath {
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
        let path = CGMutablePath()
        for center in centers {
            path.addRect(CGRect(
                x: center.x - size / 2, y: center.y - size / 2,
                width: size, height: size))
        }
        return path
    }
}

/// 仅覆盖马赛克或文字/编号最小联合包围盒的轻量位图画布：
/// 纯矢量划线与聚光灯完全由 VectorAnnotationLayer (CAShapeLayer) 渲染，不触发此处位图分配。
@MainActor
private final class RasterAnnotationCanvasView: NSView {
    enum Mode { case mosaics, textAndBadges }

    let mode: Mode
    weak var controller: EditorController?
    var items: [Annotation] = []
    var canvasOrigin: CGPoint = .zero

    init(mode: Mode) {
        self.mode = mode
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let controller, !items.isEmpty else { return }
        for item in items {
            AnnotationRenderer.draw(
                item,
                offset: canvasOrigin,
                canvasBounds: bounds
            ) { [weak controller] target in
                controller?.mosaicImage(for: target)
            }
        }
    }
}
