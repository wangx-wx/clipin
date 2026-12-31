import Foundation

/// 快捷键录制时一次按键的判定结果。纯逻辑，AppKit 层只负责捕获事件与呈现。
public enum HotkeyRecordingOutcome: Equatable, Sendable {
    /// Esc：取消录制，绑定不变。
    case cancelled
    /// Delete / Forward Delete：清空该动作绑定。
    case cleared
    /// 只按了修饰键本身：忽略，继续等待主键。
    case ignored
    /// 无可用修饰键（或只有 Shift）：拒绝，避免全局热键劫持正常输入。
    case rejectedNoModifier
    /// 组合已被其他动作占用：拒绝并指出占用者，不保存。
    case conflict(AppAction)
    /// 合法组合：保存为新绑定。
    case accepted(Hotkey)
}

public enum HotkeyRecording {
    /// macOS 虚拟键码：Esc / Delete / Forward Delete。
    public static let escapeKeyCode: UInt32 = 53
    public static let deleteKeyCode: UInt32 = 51
    public static let forwardDeleteKeyCode: UInt32 = 117

    /// 修饰键自身的虚拟键码（左右 ⌘⌥⌃⇧ 与 Fn）。
    private static let modifierKeyCodes: Set<UInt32> = [
        54, 55, 56, 58, 59, 60, 61, 62, 63,
    ]

    /// F1~F12 功能键的虚拟键码：不干扰正常打字，允许无辅助键单按。
    private static let functionKeyCodes: Set<UInt32> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
    ]

    /// 判定一次录制按键。顺序：Esc 取消 → 修饰键本身忽略 →
    /// 无修饰 Delete 清空 → 修饰键合法性 → 冲突 → 接受。
    public static func evaluate(
        keyCode: UInt32,
        modifiers: HotkeyModifiers,
        keyLabel: String,
        for action: AppAction,
        in bindings: HotkeyBindings
    ) -> HotkeyRecordingOutcome {
        if keyCode == escapeKeyCode {
            return .cancelled
        }
        if modifierKeyCodes.contains(keyCode) {
            return .ignored
        }
        let isDelete = keyCode == deleteKeyCode || keyCode == forwardDeleteKeyCode
        if isDelete, modifiers.isEmpty {
            return .cleared
        }
        // F1~F12 允许免辅助键单按；普通键至少需要一个 ⌘/⌥/⌃，避免劫持正常打字。
        let strongModifiers: HotkeyModifiers = [.command, .option, .control]
        let isFunctionKey = functionKeyCodes.contains(keyCode)
        guard isFunctionKey || !modifiers.intersection(strongModifiers).isEmpty else {
            return .rejectedNoModifier
        }
        let hotkey = Hotkey(keyCode: keyCode, modifiers: modifiers, keyLabel: keyLabel)
        if let owner = bindings.conflictingAction(for: hotkey, excluding: action) {
            return .conflict(owner)
        }
        return .accepted(hotkey)
    }

    /// 展示用键名：特殊键用符号，普通键取字符大写，未知键回落键码文案。
    public static func keyLabel(keyCode: UInt32, characters: String?) -> String {
        if let special = specialKeyLabels[keyCode] {
            return special
        }
        if let characters, !characters.isEmpty {
            return characters.uppercased()
        }
        return "Key\(keyCode)"
    }

    private static let specialKeyLabels: [UInt32: String] = [
        36: "↩",   // Return
        48: "⇥",   // Tab
        49: "Space",
        51: "⌫",   // Delete
        53: "⎋",   // Esc
        76: "⌤",   // Keypad Enter
        117: "⌦",  // Forward Delete
        123: "←",
        124: "→",
        125: "↓",
        126: "↑",
        115: "↖",  // Home
        119: "↘",  // End
        116: "⇞",  // Page Up
        121: "⇟",  // Page Down
        122: "F1",
        120: "F2",
        99: "F3",
        118: "F4",
        96: "F5",
        97: "F6",
        98: "F7",
        100: "F8",
        101: "F9",
        109: "F10",
        103: "F11",
        111: "F12",
    ]
}

extension HotkeyBindings {
    /// 把单个动作恢复为规格默认绑定，其余动作不变。
    public mutating func restoreDefault(for action: AppAction) {
        self[action] = HotkeyBindings.defaults[action]
    }
}
