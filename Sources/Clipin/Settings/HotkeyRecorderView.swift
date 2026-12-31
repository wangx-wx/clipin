import AppKit
import ClipinCore

/// 快捷键录制控件：点击进入录制态捕获下一次按键，
/// Esc 取消、Delete 清空（判定在 ClipinCore.HotkeyRecording）。
/// 录制期间由外部暂停全局热键注册，避免按到现组合触发动作本身。
@MainActor
final class HotkeyRecorderView: NSButton {
    let appAction: AppAction
    /// 捕获到按键时回调，返回 true 表示录制结束。
    var onKey: ((UInt32, HotkeyModifiers, String) -> Bool)?
    /// 录制开始/结束通知（外部据此暂停/恢复全局热键）。
    var onRecordingChange: ((Bool) -> Void)?

    private(set) var isRecording = false
    private var hotkey: Hotkey?

    init(action: AppAction, hotkey: Hotkey?) {
        self.appAction = action
        self.hotkey = hotkey
        super.init(frame: .zero)
        bezelStyle = .rounded
        font = .systemFont(ofSize: 12)
        target = self
        self.action = #selector(clicked)
        widthAnchor.constraint(equalToConstant: 110).isActive = true
        refreshTitle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(hotkey: Hotkey?) {
        self.hotkey = hotkey
        if !isRecording {
            refreshTitle()
        }
    }

    private func refreshTitle() {
        title = hotkey?.displayString ?? "未绑定"
        toolTip = "点击录制\(appAction.displayName)快捷键，Esc 取消，Delete 清空"
        setAccessibilityLabel(
            "\(appAction.displayName)快捷键，当前\(hotkey?.displayString ?? "未绑定")")
    }

    @objc private func clicked() {
        if isRecording {
            endRecording()
        } else {
            beginRecording()
        }
    }

    private func beginRecording() {
        isRecording = true
        title = "按下快捷键…"
        setAccessibilityLabel("正在录制\(appAction.displayName)快捷键，按 Esc 取消")
        window?.makeFirstResponder(self)
        onRecordingChange?(true)
    }

    func endRecording() {
        guard isRecording else { return }
        isRecording = false
        refreshTitle()
        onRecordingChange?(false)
    }

    override var acceptsFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        if isRecording {
            endRecording()
        }
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        handle(event)
    }

    /// 录制期间拦截菜单快捷键（如 ⌘Q），当作录制输入而不是执行菜单。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording else {
            return super.performKeyEquivalent(with: event)
        }
        handle(event)
        return true
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(
            [.command, .option, .control, .shift])
        var modifiers: HotkeyModifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        let keyCode = UInt32(event.keyCode)
        let label = HotkeyRecording.keyLabel(
            keyCode: keyCode, characters: event.charactersIgnoringModifiers)
        if onKey?(keyCode, modifiers, label) == true {
            endRecording()
        }
    }
}
