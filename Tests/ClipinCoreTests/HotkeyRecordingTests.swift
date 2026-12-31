import Foundation
import Testing
import ClipinCore

@Suite("HotkeyRecording")
struct HotkeyRecordingTests {

    private func evaluate(
        keyCode: UInt32,
        modifiers: HotkeyModifiers,
        label: String = "A",
        action: AppAction = .pin,
        bindings: HotkeyBindings = .defaults
    ) -> HotkeyRecordingOutcome {
        HotkeyRecording.evaluate(
            keyCode: keyCode, modifiers: modifiers, keyLabel: label,
            for: action, in: bindings)
    }

    @Test("合法组合被接受")
    func validComboAccepted() {
        let outcome = evaluate(keyCode: 0, modifiers: [.control, .option])
        #expect(outcome == .accepted(
            Hotkey(keyCode: 0, modifiers: [.control, .option], keyLabel: "A")))
    }

    @Test("无修饰键拒绝")
    func noModifierRejected() {
        #expect(evaluate(keyCode: 0, modifiers: []) == .rejectedNoModifier)
    }

    @Test("F1~F12 功能键允许不加辅助键单按，且保留冲突检测")
    func functionKeysAllowedWithoutModifier() {
        let f1 = evaluate(keyCode: 122, modifiers: [], label: "F1", action: .quickCapture)
        #expect(f1 == .accepted(Hotkey(keyCode: 122, modifiers: [], keyLabel: "F1")))
        let f12 = evaluate(keyCode: 111, modifiers: [], label: "F12", action: .pin)
        #expect(f12 == .accepted(Hotkey(keyCode: 111, modifiers: [], keyLabel: "F12")))

        var bindings = HotkeyBindings.defaults
        bindings[.quickCapture] = Hotkey(keyCode: 122, modifiers: [], keyLabel: "F1")
        let conflict = evaluate(
            keyCode: 122, modifiers: [], label: "F1", action: .pin, bindings: bindings)
        #expect(conflict == .conflict(.quickCapture))
    }

    @Test("只有 Shift 拒绝，避免影响正常输入大写")
    func shiftOnlyRejected() {
        #expect(evaluate(keyCode: 0, modifiers: [.shift]) == .rejectedNoModifier)
    }

    @Test("Shift 配合其他修饰键接受")
    func shiftWithCommandAccepted() {
        let outcome = evaluate(keyCode: 0, modifiers: [.shift, .command])
        #expect(outcome == .accepted(
            Hotkey(keyCode: 0, modifiers: [.shift, .command], keyLabel: "A")))
    }

    @Test("Esc 取消录制，不改绑定")
    func escapeCancels() {
        #expect(evaluate(keyCode: 53, modifiers: []) == .cancelled)
        #expect(evaluate(keyCode: 53, modifiers: [.command]) == .cancelled)
    }

    @Test("Delete 与 Forward Delete 清空绑定")
    func deleteClears() {
        #expect(evaluate(keyCode: 51, modifiers: []) == .cleared)
        #expect(evaluate(keyCode: 117, modifiers: []) == .cleared)
    }

    @Test("带修饰键的 Delete 是普通组合，可绑定")
    func modifiedDeleteIsBindable() {
        let outcome = evaluate(keyCode: 51, modifiers: [.command], label: "⌫")
        #expect(outcome == .accepted(
            Hotkey(keyCode: 51, modifiers: [.command], keyLabel: "⌫")))
    }

    @Test("只按修饰键本身不产生结果，继续等待")
    func modifierOnlyKeyIgnored() {
        // 55=⌘ 58=⌥ 59=⌃ 56=⇧
        for code: UInt32 in [54, 55, 56, 58, 59, 60, 61, 62, 63] {
            #expect(evaluate(keyCode: code, modifiers: [.command]) == .ignored)
        }
    }

    @Test("与已有动作冲突时拒绝并指出占用者")
    func conflictRejectedWithOwner() {
        // ⌥1 已被快速截图占用
        let outcome = evaluate(keyCode: 18, modifiers: [.option], label: "1")
        #expect(outcome == .conflict(.quickCapture))
    }

    @Test("录回自己当前组合不算冲突")
    func ownCurrentComboIsNotConflict() {
        let outcome = evaluate(
            keyCode: 20, modifiers: [.option], label: "3", action: .pin)
        #expect(outcome == .accepted(
            Hotkey(keyCode: 20, modifiers: [.option], keyLabel: "3")))
    }

    @Test("对方清空后其组合可被占用")
    func clearedActionComboReusable() {
        var bindings = HotkeyBindings.defaults
        bindings[.quickCapture] = nil
        let outcome = evaluate(
            keyCode: 18, modifiers: [.option], label: "1", bindings: bindings)
        #expect(outcome == .accepted(
            Hotkey(keyCode: 18, modifiers: [.option], keyLabel: "1")))
    }

    @Test("特殊键键名映射")
    func specialKeyLabels() {
        #expect(HotkeyRecording.keyLabel(keyCode: 49, characters: " ") == "Space")
        #expect(HotkeyRecording.keyLabel(keyCode: 36, characters: "\r") == "↩")
        #expect(HotkeyRecording.keyLabel(keyCode: 48, characters: "\t") == "⇥")
        #expect(HotkeyRecording.keyLabel(keyCode: 51, characters: nil) == "⌫")
        #expect(HotkeyRecording.keyLabel(keyCode: 117, characters: nil) == "⌦")
        #expect(HotkeyRecording.keyLabel(keyCode: 123, characters: nil) == "←")
        #expect(HotkeyRecording.keyLabel(keyCode: 124, characters: nil) == "→")
        #expect(HotkeyRecording.keyLabel(keyCode: 125, characters: nil) == "↓")
        #expect(HotkeyRecording.keyLabel(keyCode: 126, characters: nil) == "↑")
        #expect(HotkeyRecording.keyLabel(keyCode: 122, characters: nil) == "F1")
        #expect(HotkeyRecording.keyLabel(keyCode: 111, characters: nil) == "F12")
    }

    @Test("普通键键名取字符大写")
    func characterKeyLabels() {
        #expect(HotkeyRecording.keyLabel(keyCode: 0, characters: "a") == "A")
        #expect(HotkeyRecording.keyLabel(keyCode: 18, characters: "1") == "1")
        #expect(HotkeyRecording.keyLabel(keyCode: 27, characters: "-") == "-")
    }

    @Test("无字符的未知键回落键码文案")
    func unknownKeyLabelFallback() {
        #expect(HotkeyRecording.keyLabel(keyCode: 200, characters: nil) == "Key200")
        #expect(HotkeyRecording.keyLabel(keyCode: 200, characters: "") == "Key200")
    }

    @Test("恢复默认只影响该动作")
    func restoreDefaultPerAction() {
        var bindings = HotkeyBindings.defaults
        bindings[.pin] = nil
        bindings[.quickCapture] = Hotkey(
            keyCode: 0, modifiers: [.control], keyLabel: "A")
        bindings.restoreDefault(for: .pin)
        #expect(bindings[.pin]?.displayString == "⌥3")
        #expect(bindings[.quickCapture]?.displayString == "⌃A")
    }
}

@Suite("SettingsNormalization")
struct SettingsNormalizationTests {

    @Test("历史条数钳制到 10...2000")
    func historyLimitClamped() {
        #expect(Settings(historyLimit: 0).normalized().historyLimit == 10)
        #expect(Settings(historyLimit: -5).normalized().historyLimit == 10)
        #expect(Settings(historyLimit: 99_999).normalized().historyLimit == 2000)
        #expect(Settings(historyLimit: 300).normalized().historyLimit == 300)
    }

    @Test("解码时历史条数同样钳制")
    func historyLimitClampedOnDecode() throws {
        let decoded = try JSONDecoder().decode(
            Settings.self, from: Data(#"{"historyLimit": 0}"#.utf8))
        #expect(decoded.historyLimit == 10)
    }

    @Test("空保存目录归一化为未选择")
    func emptyAutoSaveDirectoryNormalized() {
        var settings = Settings()
        settings.autoSaveDirectoryPath = "   "
        #expect(settings.normalized().autoSaveDirectoryPath == nil)
        settings.autoSaveDirectoryPath = "/tmp/clipin"
        #expect(settings.normalized().autoSaveDirectoryPath == "/tmp/clipin")
    }
}
