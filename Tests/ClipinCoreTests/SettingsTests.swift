import Foundation
import Testing
import ClipinCore

@Suite("Settings")
struct SettingsTests {

    @Test("默认值与规格一致")
    func defaultsMatchSpec() {
        let settings = Settings()
        #expect(settings.historyLimit == 50)
        #expect(settings.autoSavePNG == false)
        #expect(settings.autoSaveDirectoryPath == nil)
        #expect(settings.autoPaste == true)
        #expect(settings.pauseRecording == false)
        #expect(settings.launchAtLogin == false)
        #expect(settings.hotkeys == .defaults)
    }

    @Test("Codable 往返保留清空的快捷键")
    func codableRoundTripPreservesClearedHotkey() throws {
        var settings = Settings()
        settings.historyLimit = 100
        settings.autoSavePNG = true
        settings.autoSaveDirectoryPath = "/tmp/clipin-test"
        settings.hotkeys[.pin] = nil

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        #expect(decoded == settings)
        #expect(decoded.hotkeys[.pin] == nil)
    }

    @Test("空对象解码回落默认值")
    func decodingEmptyObjectFallsBackToDefaults() throws {
        let decoded = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        #expect(decoded == Settings())
    }

    @Test("部分字段解码其余保留默认")
    func decodingPartialObjectKeepsOtherDefaults() throws {
        let json = Data(#"{"historyLimit": 50, "autoPaste": true}"#.utf8)
        let decoded = try JSONDecoder().decode(Settings.self, from: json)
        #expect(decoded.historyLimit == 50)
        #expect(decoded.autoPaste == true)
        #expect(decoded.autoSavePNG == false)
        #expect(decoded.hotkeys == .defaults)
    }
}

@Suite("SettingsStore")
final class SettingsStoreTests {

    private let suiteName: String
    private let defaults: UserDefaults

    init() {
        suiteName = "clipin.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test("无存档时返回默认值")
    func loadReturnsDefaultsWhenNothingStored() {
        let store = SettingsStore(defaults: defaults)
        #expect(store.load() == Settings())
    }

    @Test("保存读取往返")
    func saveLoadRoundTrip() {
        let store = SettingsStore(defaults: defaults)
        var settings = Settings()
        settings.historyLimit = 42
        settings.pauseRecording = true
        settings.hotkeys[.clipboardHistory] = nil
        store.save(settings)
        #expect(store.load() == settings)
    }

    @Test("存档损坏时返回默认值")
    func loadReturnsDefaultsWhenStoredDataCorrupted() {
        defaults.set(Data("not json".utf8), forKey: SettingsStore.defaultKey)
        let store = SettingsStore(defaults: defaults)
        #expect(store.load() == Settings())
    }

    @Test("update 修改并持久化")
    func updateMutatesAndPersists() {
        let store = SettingsStore(defaults: defaults)
        store.update { $0.launchAtLogin = true }
        #expect(store.load().launchAtLogin == true)
    }
}
