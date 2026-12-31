import AppKit
import ClipinCore
import ImageIO

/// 单张贴图面板：无边框置顶、不抢焦点、全屏应用之上可见。
/// 拖动移动、滚轮缩放、⌘+滚轮透明度、双击关闭、右键菜单。
@MainActor
final class PinPanelController: NSObject {
    struct Callbacks {
        var onFrameChange: (CGRect) -> Void
        var onOpacityChange: (Double) -> Void
        var onEdit: () -> Void
        var onToggleShadow: () -> Void
        var onClose: () -> Void
        var onCloseAll: () -> Void
        var onCopy: () -> Void
        var onSave: () -> Void
    }

    private(set) var state: PinState
    private let baseSize: CGSize
    private let callbacks: Callbacks
    private let panel: PinPanel
    private let pinView: PinView
    private var percentWorkItem: DispatchWorkItem?

    init(state: PinState, pngData: Data, callbacks: Callbacks) {
        self.state = state
        self.baseSize = state.frame.size
        self.callbacks = callbacks
        panel = PinPanel(contentRect: state.frame)
        pinView = PinView(frame: CGRect(origin: .zero, size: state.frame.size))
        super.init()
        pinView.controller = self
        pinView.setImage(Self.decodeOriginal(data: pngData))
        panel.contentView = pinView
        apply(state)
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func closePanel() {
        percentWorkItem?.cancel()
        percentWorkItem = nil
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        pinView.controller = nil
        pinView.setImage(nil)
    }

    /// 同步状态到面板：位置/尺寸、透明度、窗口阴影。
    func apply(_ newState: PinState) {
        state = newState
        panel.setFrame(newState.frame, display: true)
        pinView.frame = CGRect(origin: .zero, size: newState.frame.size)
        panel.alphaValue = CGFloat(newState.opacity)
        panel.hasShadow = newState.hasShadow
        panel.invalidateShadow()
        pinView.needsDisplay = true
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    /// 右键编辑期间暂时收起贴图并释放显示解码图，避免与编辑器冻结帧双份位图叠加。
    func setEditing(_ editing: Bool) {
        if editing {
            panel.orderOut(nil)
            pinView.setImage(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    /// 结束编辑：若取消编辑且原图已释放，则从管理器传入的原图 PNG 恢复显示。
    func endEditing(restoringPNGData pngData: Data?) {
        if let pngData {
            pinView.setImage(Self.decodeOriginal(data: pngData))
            pinView.needsDisplay = true
        }
        panel.orderFrontRegardless()
    }

    /// 编辑回贴：换图不换位置/尺寸/透明度/阴影。
    func replaceImage(pngData newData: Data) {
        pinView.setImage(Self.decodeOriginal(data: newData))
        pinView.needsDisplay = true
    }

    // MARK: - 交互（PinView 转发）

    fileprivate func mouseDown(clickCount: Int) {
        if clickCount == 2 {
            // 双击直接关闭当前贴图。
            callbacks.onClose()
        }
    }

    fileprivate func dragMoved(toOrigin origin: CGPoint) {
        var frame = panel.frame
        frame.origin = origin
        if let visible = panel.screen?.visibleFrame {
            frame = PinGeometry.clampedOrigin(frame: frame, visibleFrame: visible)
        }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        state.frame = frame
    }

    fileprivate func dragEnded() {
        callbacks.onFrameChange(panel.frame)
    }

    fileprivate func resizeDragged(toWidth width: CGFloat) {
        let scale = width / max(baseSize.width, 1)
        zoom(toScale: scale, anchor: CGPoint(
            x: panel.frame.minX, y: panel.frame.maxY))
        callbacks.onFrameChange(panel.frame)
    }

    fileprivate func scrollZoom(deltaY: CGFloat, anchor: CGPoint) {
        let current = PinGeometry.scale(frame: panel.frame, baseSize: baseSize)
        let factor = exp(deltaY * 0.01)
        zoom(toScale: current * factor, anchor: anchor)
        callbacks.onFrameChange(panel.frame)
    }

    private func zoom(toScale target: CGFloat, anchor: CGPoint) {
        let frame = PinGeometry.frame(
            zooming: panel.frame, baseSize: baseSize,
            toScale: target, anchor: anchor)
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        pinView.frame = CGRect(origin: .zero, size: frame.size)
        state.frame = frame
        pinView.needsDisplay = true
        showPercent(scale: PinGeometry.scale(frame: frame, baseSize: baseSize))
    }

    private func showPercent(scale: CGFloat) {
        pinView.showPercent(PinGeometry.percentText(scale: scale))
        percentWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pinView.hidePercent()
        }
        percentWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    /// ⌘+滚轮调透明度，钳制 0.1...1.0，百分比胶囊提示。
    fileprivate func scrollOpacity(deltaY: CGFloat) {
        let next = min(1.0, max(0.1, state.opacity + Double(deltaY) * 0.002))
        state.opacity = next
        panel.alphaValue = CGFloat(next)
        callbacks.onOpacityChange(next)
        pinView.showPercent("\(Int((next * 100).rounded()))%")
        percentWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pinView.hidePercent()
        }
        percentWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    fileprivate func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let items: [(String, Selector, Bool)] = [
            ("编辑（标注）", #selector(editClicked), false),
            ("复制", #selector(copyClicked), false),
            ("保存为 PNG…", #selector(saveClicked), false),
            ("窗口阴影", #selector(shadowClicked), state.hasShadow),
            ("关闭", #selector(closeClicked), false),
            ("全部关闭", #selector(closeAllClicked), false),
        ]
        for (title, action, checked) in items {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func copyClicked() { callbacks.onCopy() }
    @objc private func saveClicked() { callbacks.onSave() }
    @objc private func editClicked() { callbacks.onEdit() }
    @objc private func shadowClicked() { callbacks.onToggleShadow() }
    @objc private func closeClicked() { callbacks.onClose() }
    @objc private func closeAllClicked() { callbacks.onCloseAll() }

    /// 原图像素完整解码，图层 1:1 显示，不缩略不重采样。
    private static func decodeOriginal(data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// 不抢焦点的无边框置顶面板；fullScreenAuxiliary 保证全屏应用之上可见。
final class PinPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isFloatingPanel = true
        // 抬高层级但低于截图覆盖层（screenSaver），全屏之上仍可见。
        level = NSWindow.Level(
            rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 贴图内容视图：绘图、拖动、滚轮、双击、右键。
@MainActor
final class PinView: NSView {
    weak var controller: PinPanelController?
    private let imageLayer = CALayer()

    /// 图层直接承载原图：contentsScale 与屏幕倍率一致时逐像素上屏。
    func setImage(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        imageLayer.contents = image
        imageLayer.contentsGravity = .resize
        imageLayer.contentsScale = window?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor ?? 2
        imageLayer.frame = bounds
    }

    private var dragStartMouse: CGPoint = .zero
    private var dragStartOrigin: CGPoint = .zero
    private var resizing = false
    private let percentLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(imageLayer)
        imageLayer.frame = bounds
        percentLabel.font = NSFont.monospacedDigitSystemFont(
            ofSize: 11, weight: .medium)
        percentLabel.textColor = .white
        percentLabel.wantsLayer = true
        percentLabel.layer?.backgroundColor =
            NSColor.black.withAlphaComponent(0.65).cgColor
        percentLabel.layer?.cornerRadius = 8
        percentLabel.alignment = .center
        percentLabel.isHidden = true
        addSubview(percentLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        imageLayer.frame = bounds
        imageLayer.contentsScale = window?.backingScaleFactor
            ?? imageLayer.contentsScale
    }

    func showPercent(_ text: String) {
        percentLabel.stringValue = text
        percentLabel.sizeToFit()
        let size = CGSize(
            width: percentLabel.frame.width + 16,
            height: percentLabel.frame.height + 6)
        percentLabel.frame = CGRect(
            x: bounds.maxX - size.width - 8, y: 8,
            width: size.width, height: size.height)
        percentLabel.alphaValue = 1
        percentLabel.isHidden = false
    }

    func hidePercent() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            percentLabel.alphaValue = 0
            percentLabel.isHidden = true
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            percentLabel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.percentLabel.isHidden = true }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            controller?.mouseDown(clickCount: 2)
            return
        }
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window?.frame.origin ?? .zero
        // 右下角 18pt 为缩放手柄区。
        let point = convert(event.locationInWindow, from: nil)
        resizing = point.x > bounds.maxX - 18 && point.y < 18
    }

    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        if resizing {
            guard let window else { return }
            controller?.resizeDragged(
                toWidth: mouse.x - window.frame.minX)
            return
        }
        controller?.dragMoved(toOrigin: CGPoint(
            x: dragStartOrigin.x + mouse.x - dragStartMouse.x,
            y: dragStartOrigin.y + mouse.y - dragStartMouse.y))
    }

    override func mouseUp(with event: NSEvent) {
        if !resizing { controller?.dragEnded() }
        resizing = false
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas
            ? event.scrollingDeltaY : event.deltaY * 10
        guard delta != 0 else { return }
        if event.modifierFlags.contains(.command) {
            controller?.scrollOpacity(deltaY: delta)
        } else {
            controller?.scrollZoom(deltaY: delta, anchor: NSEvent.mouseLocation)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        controller?.contextMenu()
    }
}
