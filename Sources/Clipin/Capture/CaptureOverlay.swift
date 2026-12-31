import AppKit
import QuartzCore
import ClipinCore
@preconcurrency import ScreenCaptureKit

/// 框选覆盖层：每块屏幕一个无边框置顶窗口。
/// 快速模式拖拽松开即完成；选区限制在单屏内（跨屏留后续评估）。
/// 覆盖层按需创建、关闭释放；M3 编辑器将在此基础上加冻结帧与工具栏。
@MainActor
final class CaptureOverlayController {
    private var windows: [(displayID: CGDirectDisplayID?, frame: CGRect, window: EditorWindow)] = []
    private let onFinish: (CGRect, NSScreen) -> Void
    private let onCancel: () -> Void
    /// 预截冻结帧（自定义截图）：覆盖层直接画冻结画面，
    /// 松开进编辑器时画面不变，不闪桌面。
    private let frozenImages: [CGDirectDisplayID: CGImage]
    /// true 时 finish 不关覆盖层，由调用方在编辑器显示后接管或关闭（无缝交接）。
    private let keepOpenOnFinish: Bool
    /// 自定义截图悬停识别窗口：高亮鼠标下窗口，单击选整窗，拖动自由框选。
    private let detectWindows: Bool
    private var finished = false
    /// 本次会话缓存的共享内容与后台预截整屏任务（避免松手时重复 XPC 与等待抓屏）。
    private var cachedContent: SCShareableContent?
    private var prefetchDisplayID: CGDirectDisplayID?
    private var prefetchTask: Task<CGImage?, Never>?

    init(
        frozenImages: [CGDirectDisplayID: CGImage] = [:],
        keepOpenOnFinish: Bool = false,
        detectWindows: Bool = false,
        onFinish: @escaping (CGRect, NSScreen) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.frozenImages = frozenImages
        self.keepOpenOnFinish = keepOpenOnFinish
        self.detectWindows = detectWindows
        self.onFinish = onFinish
        self.onCancel = onCancel
    }

    func show() {
        for screen in NSScreen.screens {
            let frozen = screen.displayID.flatMap { frozenImages[$0] }
            let view = CaptureOverlayView(screen: screen, frozenImage: frozen)
            view.onFinish = { [weak self] selection in
                self?.finish(selection: selection, screen: screen)
            }
            view.onCancel = { [weak self] in self?.cancel() }
            view.onDragBegan = { [weak self] activeView in
                self?.clearSelections(except: activeView)
            }
            let window = EditorWindow(screen: screen, contentView: view)
            window.onKeyDown = { [weak self] event in
                guard event.keyCode == 53 else { return false } // Esc
                self?.cancel()
                return true
            }
            windows.append((screen.displayID, screen.frame, window))
            window.orderFrontRegardless()
        }
        // 不调用 NSApp.activate：保持原前台应用处于激活状态（系统控件不变灰），
        // 由 nonactivatingPanel 成为 key panel 接收 Esc。
        let mouse = NSEvent.mouseLocation
        let target = windows.first { $0.window.frame.contains(mouse) }?.window ?? windows.first?.window
        target?.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
        if detectWindows { loadWindowCandidates() }
    }

    /// 同步通过 CGWindowListCopyWindowInfo 按严格 Z-order（从前到后）读取可见窗口列表（0ms 即用），
    /// 同时在后台预截当前屏整屏帧，让用户松手时 0 延迟弹出编辑器工具栏。
    private func loadWindowCandidates() {
        let frames = Self.frontToBackWindowFrames()
        for entry in self.windows {
            (entry.window.contentView as? CaptureOverlayView)?
                .setWindowCandidates(frames)
        }

        let targetScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        prefetchDisplayID = targetScreen?.displayID
        prefetchTask = Task { @MainActor [weak self] () -> CGImage? in
            guard let self, !finished,
                  let content = try? await QuickCaptureService.fetchShareableContent(),
                  !Task.isCancelled
            else { return nil }
            self.cachedContent = content
            guard self.keepOpenOnFinish, let targetScreen, !Task.isCancelled else {
                return nil
            }
            return try? await QuickCaptureService.captureImage(
                selection: targetScreen.frame, screen: targetScreen, cachedContent: content)
        }
    }

    /// CGWindowListCopyWindowInfo 由 WindowServer 保证严格按屏幕 Z-order（从最前到最后）返回，
    /// 解决 SCShareableContent.windows 无序导致命中下层窗口的问题，并过滤透明幽灵窗口。
    private static func frontToBackWindowFrames() -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let primaryHeight = NSScreen.screens
            .first { $0.frame.origin == .zero }?.frame.height
            ?? NSScreen.main?.frame.height ?? 0
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let candidates: [WindowSelectionGeometry.WindowCandidate] = rawList.compactMap { info in
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            else { return nil }
            return WindowSelectionGeometry.WindowCandidate(
                quartzFrame: rect, layer: layer, alpha: alpha, ownerPID: pid)
        }
        return WindowSelectionGeometry.orderedAppKitFrames(
            from: candidates, excludingPID: currentPID, primaryScreenHeight: primaryHeight)
    }

    /// 供编辑器松手时取出预截冻结帧与已缓存的 SCShareableContent。
    func takePrefetchedCapture(for screen: NSScreen) async -> (content: SCShareableContent?, frozen: CGImage?) {
        let image: CGImage?
        if let task = prefetchTask, screen.displayID == prefetchDisplayID {
            image = await task.value
        } else {
            prefetchTask?.cancel()
            image = nil
        }
        prefetchTask = nil
        let content = cachedContent
        cachedContent = nil
        return (content, image)
    }

    /// 移交目标屏幕的覆盖窗口给编辑器原地复用，关闭其余屏幕的覆盖窗口，
    /// 避免“关闭旧窗口 + 打开新窗口”的跨窗口交接闪烁。
    func detachWindow(for screen: NSScreen) -> EditorWindow? {
        let targetIndex = windows.firstIndex { entry in
            if let screenID = screen.displayID, let entryID = entry.displayID {
                return entryID == screenID
            }
            return entry.frame == screen.frame
        }
        var detached: EditorWindow?
        for (index, entry) in windows.enumerated() {
            if index == targetIndex {
                detached = entry.window
            } else {
                entry.window.orderOut(nil)
                entry.window.contentView = nil
            }
        }
        windows.removeAll()
        return detached
    }

    func close() {
        prefetchTask?.cancel()
        prefetchTask = nil
        cachedContent = nil
        for entry in windows {
            entry.window.orderOut(nil)
            entry.window.contentView = nil
        }
        windows.removeAll()
    }

    private func clearSelections(except activeView: CaptureOverlayView) {
        for entry in windows {
            if let view = entry.window.contentView as? CaptureOverlayView, view !== activeView {
                view.clearSelection()
            }
        }
    }

    private func finish(selection: CGRect, screen: NSScreen) {
        guard !finished else { return }
        finished = true
        if !keepOpenOnFinish { close() }
        onFinish(selection, screen)
    }

    private func cancel() {
        guard !finished else { return }
        finished = true
        close()
        onCancel()
    }
}

/// 单屏覆盖视图：选区外压暗、品牌蓝边框、八手柄、实际像素尺寸标签。
@MainActor
final class CaptureOverlayView: NSView {
    var onFinish: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    var onDragBegan: ((CaptureOverlayView) -> Void)?

    private let screen: NSScreen
    /// 选区（AppKit 全局坐标）。
    private var selection: CGRect?
    private var dragStart: CGPoint?
    /// 窗口候选（AppKit 全局坐标，前到后）与当前悬停命中的窗口。
    private var windowCandidates: [CGRect] = []
    private var hoveredWindow: CGRect?

    private let dimLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let sizeBadgeBackground = CALayer()
    private let sizeBadgeText = CATextLayer()

    init(screen: NSScreen, frozenImage: CGImage? = nil) {
        self.screen = screen
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setupLayers()
        if let frozenImage {
            // 冻结帧放独立图层，拖选区只更新矢量 CAShapeLayer，不重绘整图。
            let frozenLayer = CALayer()
            frozenLayer.frame = bounds
            frozenLayer.contents = frozenImage
            frozenLayer.contentsGravity = .resize
            // 按屏幕倍率显示，2x 冻结帧像素与屏幕 1:1，不压糊。
            frozenLayer.contentsScale = screen.backingScaleFactor
            frozenLayer.zPosition = -1
            layer?.addSublayer(frozenLayer)
        }
    }

    override var wantsUpdateLayer: Bool { true }

    private func setupLayers() {
        guard let root = layer else { return }
        let noAnim: [String: CAAction] = [
            "path": NSNull(), "bounds": NSNull(), "position": NSNull(),
            "frame": NSNull(), "hidden": NSNull(), "string": NSNull(),
            "strokeColor": NSNull(),
        ]

        dimLayer.actions = noAnim
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.35).cgColor
        dimLayer.isHidden = true
        root.addSublayer(dimLayer)

        borderLayer.actions = noAnim
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.5
        borderLayer.isHidden = true
        root.addSublayer(borderLayer)

        handlesLayer.actions = noAnim
        handlesLayer.fillColor = NSColor.white.cgColor
        handlesLayer.strokeColor = NSColor.black.withAlphaComponent(0.25).cgColor
        handlesLayer.lineWidth = 1
        handlesLayer.isHidden = true
        root.addSublayer(handlesLayer)

        sizeBadgeBackground.actions = noAnim
        sizeBadgeBackground.backgroundColor = NSColor(
            srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 0.85).cgColor
        sizeBadgeBackground.isHidden = true
        sizeBadgeText.actions = noAnim
        sizeBadgeText.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeBadgeText.fontSize = 11
        sizeBadgeText.foregroundColor = NSColor.white.cgColor
        sizeBadgeText.alignmentMode = .center
        sizeBadgeText.contentsScale = screen.backingScaleFactor
        sizeBadgeBackground.addSublayer(sizeBadgeText)
        root.addSublayer(sizeBadgeBackground)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func clearSelection() {
        selection = nil
        dragStart = nil
        hoveredWindow = nil
        needsDisplay = true
    }

    func setWindowCandidates(_ candidates: [CGRect]) {
        windowCandidates = candidates
        updateHoveredWindow(at: NSEvent.mouseLocation)
    }

    private func updateHoveredWindow(at point: CGPoint) {
        let hit = screen.frame.contains(point)
            ? WindowSelectionGeometry.frontmost(
                at: point, candidates: windowCandidates, in: screen.frame)
            : nil
        if hit != hoveredWindow {
            hoveredWindow = hit
            needsDisplay = true
        }
    }

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        let point = globalPoint(from: event)
        dragStart = point
        updateHoveredWindow(at: point)
        onDragBegan?(self)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let point = globalPoint(from: event)
        // 没拖出阈值仍算单击候选，不提前画选区压暗。
        guard selection != nil
                || hypot(point.x - dragStart.x, point.y - dragStart.y) > 4
        else { return }
        hoveredWindow = nil
        selection = CaptureMetrics.snapped(
            SelectionGeometry.normalized(
                from: dragStart, to: globalPoint(from: event),
                in: screen.frame),
            scale: screen.backingScaleFactor)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        dragStart = nil
        if let selection,
           selection.width >= SelectionGeometry.minimumSize,
           selection.height >= SelectionGeometry.minimumSize {
            onFinish?(selection)
            return
        }
        // 单击命中窗口：选整个窗口（如浏览器全窗）。
        if let hoveredWindow {
            onFinish?(CaptureMetrics.snapped(
                hoveredWindow, scale: screen.backingScaleFactor))
            return
        }
        // 桌面空白单击视为取消，不复制不存文件。
        onCancel?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        if dragStart == nil {
            updateHoveredWindow(at: globalPoint(from: event))
        }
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

    private func globalPoint(from event: NSEvent) -> CGPoint {
        // 窗口与屏幕同框，窗口坐标即屏幕内坐标，加屏幕原点得全局坐标。
        CGPoint(
            x: event.locationInWindow.x + screen.frame.minX,
            y: event.locationInWindow.y + screen.frame.minY)
    }

    private func localRect(_ global: CGRect) -> CGRect {
        global.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
    }

    // MARK: - 图层同步（零全屏位图缓冲）

    override func updateLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // 未框选且没悬停窗口时不压暗，避免按下快捷键先闪一下。
        guard let activeSelection = selection ?? hoveredWindow else {
            dimLayer.isHidden = true
            borderLayer.isHidden = true
            handlesLayer.isHidden = true
            sizeBadgeBackground.isHidden = true
            CATransaction.commit()
            return
        }
        let local = localRect(activeSelection)

        dimLayer.isHidden = false
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        dimPath.addRect(local)
        dimLayer.path = dimPath

        borderLayer.isHidden = false
        borderLayer.strokeColor = Theme.accent.cgColor
        borderLayer.path = CGPath(rect: local, transform: nil)

        if self.selection != nil {
            handlesLayer.isHidden = false
            handlesLayer.path = EditorView.handlesPath(around: local)
        } else {
            handlesLayer.isHidden = true
        }

        updateSizeLabel(selection: activeSelection)
        CATransaction.commit()
    }

    private func updateSizeLabel(selection: CGRect) {
        let pixelSize = CaptureMetrics.pixelSize(
            of: selection, scale: screen.backingScaleFactor)
        let text = CaptureMetrics.labelText(for: pixelSize)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let labelSize = CGSize(width: ceil(textSize.width) + 16, height: ceil(textSize.height) + 8)
        let globalFrame = CaptureMetrics.labelFrame(
            selection: selection, labelSize: labelSize, in: screen.frame)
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
}
