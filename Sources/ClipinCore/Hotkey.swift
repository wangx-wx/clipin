import Foundation

/// Clipin 的四个可绑定全局快捷键动作。
public enum AppAction: String, CaseIterable, Codable, Sendable {
    case quickCapture
    case customCapture
    case pin
    case clipboardHistory

    public var displayName: String {
        switch self {
        case .quickCapture: return "快速截图"
        case .customCapture: return "自定义截图"
        case .pin: return "贴图"
        case .clipboardHistory: return "剪切板历史"
        }
    }
}

/// 快捷键修饰键集合。原始值是 Clipin 自己的位定义，与 Carbon 掩码的换算见 `carbonFlags`。
public struct HotkeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let command = HotkeyModifiers(rawValue: 1 << 0)
    public static let option = HotkeyModifiers(rawValue: 1 << 1)
    public static let control = HotkeyModifiers(rawValue: 1 << 2)
    public static let shift = HotkeyModifiers(rawValue: 1 << 3)

    /// Carbon `RegisterEventHotKey` 使用的修饰键掩码
    /// （cmdKey / shiftKey / optionKey / controlKey）。
    public var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.command) { flags |= 256 }
        if contains(.shift) { flags |= 512 }
        if contains(.option) { flags |= 2048 }
        if contains(.control) { flags |= 4096 }
        return flags
    }

    /// 按 macOS 菜单惯例顺序 ⌃⌥⇧⌘ 输出符号。
    public var displayString: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        rawValue = try container.decode(Int.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// 一个全局快捷键组合。`keyCode` 为 macOS 虚拟键码，`keyLabel` 为展示用键名。
public struct Hotkey: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: HotkeyModifiers
    public var keyLabel: String

    public init(keyCode: UInt32, modifiers: HotkeyModifiers, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    public var displayString: String {
        modifiers.displayString + keyLabel
    }
}

/// 四个动作的快捷键绑定；任一动作可清空为 `nil`（不绑定）。
public struct HotkeyBindings: Codable, Equatable, Sendable {
    public var quickCapture: Hotkey?
    public var customCapture: Hotkey?
    public var pin: Hotkey?
    public var clipboardHistory: Hotkey?

    public init(
        quickCapture: Hotkey?,
        customCapture: Hotkey?,
        pin: Hotkey?,
        clipboardHistory: Hotkey?
    ) {
        self.quickCapture = quickCapture
        self.customCapture = customCapture
        self.pin = pin
        self.clipboardHistory = clipboardHistory
    }

    /// 默认绑定：⌥1 / ⌥2 / ⌥3 / ⇧⌘V。
    public static let defaults = HotkeyBindings(
        quickCapture: Hotkey(keyCode: 18, modifiers: [.option], keyLabel: "1"),
        customCapture: Hotkey(keyCode: 19, modifiers: [.option], keyLabel: "2"),
        pin: Hotkey(keyCode: 20, modifiers: [.option], keyLabel: "3"),
        clipboardHistory: Hotkey(keyCode: 9, modifiers: [.command, .shift], keyLabel: "V")
    )

    public subscript(action: AppAction) -> Hotkey? {
        get {
            switch action {
            case .quickCapture: return quickCapture
            case .customCapture: return customCapture
            case .pin: return pin
            case .clipboardHistory: return clipboardHistory
            }
        }
        set {
            switch action {
            case .quickCapture: quickCapture = newValue
            case .customCapture: customCapture = newValue
            case .pin: pin = newValue
            case .clipboardHistory: clipboardHistory = newValue
            }
        }
    }

    public struct Conflict: Equatable, Sendable {
        public let hotkey: Hotkey
        public let actions: [AppAction]
    }

    /// 同一组合绑到多个动作时返回冲突列表；清空（nil）的动作不参与。
    public func conflicts() -> [Conflict] {
        var byHotkey: [Hotkey: [AppAction]] = [:]
        for action in AppAction.allCases {
            if let hotkey = self[action] {
                byHotkey[hotkey, default: []].append(action)
            }
        }
        return byHotkey
            .filter { $0.value.count > 1 }
            .map { Conflict(hotkey: $0.key, actions: $0.value) }
            .sorted { $0.hotkey.displayString < $1.hotkey.displayString }
    }

    /// 设置新绑定前检查：该组合是否已被其他动作占用。
    public func conflictingAction(for hotkey: Hotkey, excluding action: AppAction) -> AppAction? {
        for other in AppAction.allCases where other != action {
            if self[other] == hotkey {
                return other
            }
        }
        return nil
    }
}
