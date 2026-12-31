import Foundation

/// 用户设置。默认值以规格为准；解码时缺失字段回落默认值，
/// 保证旧版本存档在新增字段后仍可读。
public struct Settings: Codable, Equatable, Sendable {
    /// 剪切板历史保留条数上限。
    public var historyLimit: Int
    /// 截图完成自动保存 PNG 到目标目录。
    public var autoSavePNG: Bool
    /// 自动保存目标目录路径；未选择时为 nil。
    public var autoSaveDirectoryPath: String?
    /// 选中历史后自动粘贴（默认开，未授辅助功能权限时自动引导并退回只复制）。
    public var autoPaste: Bool
    /// 暂停记录剪切板历史。
    public var pauseRecording: Bool
    /// 开机启动。
    public var launchAtLogin: Bool
    /// 四个动作的全局快捷键绑定。
    public var hotkeys: HotkeyBindings
    /// 编辑器当前颜色与工具参数记忆。
    public var editor: EditorPreferences

    public init(
        historyLimit: Int = 50,
        autoSavePNG: Bool = false,
        autoSaveDirectoryPath: String? = nil,
        autoPaste: Bool = true,
        pauseRecording: Bool = false,
        launchAtLogin: Bool = false,
        hotkeys: HotkeyBindings = .defaults,
        editor: EditorPreferences = EditorPreferences()
    ) {
        self.historyLimit = historyLimit
        self.autoSavePNG = autoSavePNG
        self.autoSaveDirectoryPath = autoSaveDirectoryPath
        self.autoPaste = autoPaste
        self.pauseRecording = pauseRecording
        self.launchAtLogin = launchAtLogin
        self.hotkeys = hotkeys
        self.editor = editor
    }

    private enum CodingKeys: String, CodingKey {
        case historyLimit
        case autoSavePNG
        case autoSaveDirectoryPath
        case autoPaste
        case pauseRecording
        case launchAtLogin
        case hotkeys
        case editor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Settings()
        historyLimit = try container.decodeIfPresent(Int.self, forKey: .historyLimit)
            ?? defaults.historyLimit
        autoSavePNG = try container.decodeIfPresent(Bool.self, forKey: .autoSavePNG)
            ?? defaults.autoSavePNG
        autoSaveDirectoryPath = try container.decodeIfPresent(
            String.self, forKey: .autoSaveDirectoryPath)
        autoPaste = try container.decodeIfPresent(Bool.self, forKey: .autoPaste)
            ?? defaults.autoPaste
        pauseRecording = try container.decodeIfPresent(Bool.self, forKey: .pauseRecording)
            ?? defaults.pauseRecording
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin)
            ?? defaults.launchAtLogin
        hotkeys = try container.decodeIfPresent(HotkeyBindings.self, forKey: .hotkeys)
            ?? defaults.hotkeys
        editor = try container.decodeIfPresent(EditorPreferences.self, forKey: .editor)
            ?? defaults.editor
        self = normalized()
    }

    /// 历史保留条数的允许范围；过小失去历史意义，过大徒增存储与扫描成本。
    public static let historyLimitRange = 10...2000

    /// 归一化：条数钳制、空白保存目录视为未选择。
    /// 解码与设置界面保存前都走这里，保证任何来源的设置都合法。
    public func normalized() -> Settings {
        var copy = self
        copy.historyLimit = min(
            max(historyLimit, Self.historyLimitRange.lowerBound),
            Self.historyLimitRange.upperBound)
        if let path = copy.autoSaveDirectoryPath,
           path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.autoSaveDirectoryPath = nil
        }
        return copy
    }
}

/// 设置的 UserDefaults 持久化。`UserDefaults` 可注入以便测试隔离。
public final class SettingsStore: @unchecked Sendable {
    public static let defaultKey = "clipin.settings.v1"

    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = SettingsStore.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    /// 无存档或存档损坏时返回默认设置，绝不因设置问题阻止启动。
    public func load() -> Settings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(Settings.self, from: data)
        else {
            return Settings()
        }
        return settings
    }

    public func save(_ settings: Settings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }

    public func update(_ mutate: (inout Settings) -> Void) {
        var settings = load()
        mutate(&settings)
        save(settings)
    }
}
