import AppKit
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

    /// 后台取窗口列表（不是截快照，不阻塞覆盖层出现）。
    private func loadWindowCandidates() {
        Task { @MainActor [weak self] in
            guard let self, !finished,
                  let content = try? await SCShareableContent.current
            else { return }
            let primaryHeight = NSScreen.screens
                .first { $0.frame.origin == .zero }?.frame.height
                ?? NSScreen.main?.frame.height ?? 0
            let frames = content.windows.compactMap { window -> CGRect? in
                guard window.isOnScreen, window.windowLayer == 0,
                      window.owningApplication?.bundleIdentifier
                        != Bundle.main.bundleIdentifier,
                      window.frame.width >= 40,
                      window.frame.height >= 40
                else { return nil }
                return WindowSelectionGeometry.appKitFrame(
                    fromQuartzFrame: window.frame,
                    primaryScreenHeight: primaryHeight)
            }
            for entry in windows {
                (entry.window.contentView as? CaptureOverlayView)?
                    .setWindowCandidates(frames)
            }
        }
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

    init(screen: NSScreen, frozenImage: CGImage? = nil) {
        self.screen = screen
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
        if let frozenImage {
            // 冻结帧放独立图层，拖选区重绘只画压暗与边框，不重绘整图。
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

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let dim = NSColor.black.withAlphaComponent(0.35)
        // 未框选且没悬停窗口时不压暗，避免按下快捷键先闪一下。
        guard let selection = selection ?? hoveredWindow else { return }
        let local = localRect(selection)

        // 选区外压暗（even-odd 挖空选区）。
        let path = NSBezierPath(rect: bounds)
        path.appendRect(local)
        path.windingRule = .evenOdd
        dim.setFill()
        path.fill()

        // 选区边框：品牌蓝 1.5pt。
        Theme.accent.setStroke()
        let border = NSBezierPath(rect: local)
        border.lineWidth = 1.5
        border.stroke()

        if self.selection != nil {
            drawHandles(around: local)
        }
        drawSizeLabel(selection: selection)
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
            let outline = NSBezierPath(rect: handle)
            outline.lineWidth = 1
            outline.stroke()
        }
    }

    private func drawSizeLabel(selection: CGRect) {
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
        let globalFrame = CaptureMetrics.labelFrame(
            selection: selection, labelSize: labelSize, in: screen.frame)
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
