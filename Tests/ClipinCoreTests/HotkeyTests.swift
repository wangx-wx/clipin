import Foundation
import Testing
import ClipinCore

@Suite("Hotkey")
struct HotkeyTests {

    @Test("默认绑定与规格一致")
    func defaultBindingsMatchSpec() {
        let bindings = HotkeyBindings.defaults
        #expect(bindings[.quickCapture]?.displayString == "⌥1")
        #expect(bindings[.customCapture]?.displayString == "⌥2")
        #expect(bindings[.pin]?.displayString == "⌥3")
        #expect(bindings[.clipboardHistory]?.displayString == "⇧⌘V")
    }

    @Test("默认绑定无冲突")
    func defaultBindingsHaveNoConflicts() {
        #expect(HotkeyBindings.defaults.conflicts().isEmpty)
    }

    @Test("显示字符串按 macOS 修饰键顺序")
    func displayStringOrdersModifiersLikeMacOS() {
        let hotkey = Hotkey(
            keyCode: 0,
            modifiers: [.command, .shift, .option, .control],
            keyLabel: "A"
        )
        #expect(hotkey.displayString == "⌃⌥⇧⌘A")
    }

    @Test("Carbon 修饰键掩码映射")
    func carbonFlagsMapping() {
        // Carbon modifier masks: cmdKey 256, shiftKey 512, optionKey 2048, controlKey 4096.
        #expect(HotkeyModifiers.command.carbonFlags == 256)
        #expect(HotkeyModifiers.shift.carbonFlags == 512)
        #expect(HotkeyModifiers.option.carbonFlags == 2048)
        #expect(HotkeyModifiers.control.carbonFlags == 4096)
        #expect(HotkeyModifiers([.option, .command]).carbonFlags == 2048 + 256)
        #expect(HotkeyModifiers().carbonFlags == 0)
    }

    @Test("两动作同组合报冲突")
    func conflictDetectedWhenTwoActionsShareCombo() {
        var bindings = HotkeyBindings.defaults
        bindings[.pin] = bindings[.quickCapture]
        let conflicts = bindings.conflicts()
        #expect(conflicts.count == 1)
        #expect(Set(conflicts[0].actions) == [.quickCapture, .pin])
        #expect(conflicts[0].hotkey.displayString == "⌥1")
    }

    @Test("同键不同修饰键不冲突")
    func sameKeyDifferentModifiersIsNotConflict() {
        var bindings = HotkeyBindings.defaults
        bindings[.pin] = Hotkey(keyCode: 0, modifiers: [.command], keyLabel: "A")
        #expect(bindings.conflicts().isEmpty)
    }

    @Test("清空绑定不冲突")
    func clearedBindingDoesNotConflict() {
        var bindings = HotkeyBindings.defaults
        bindings[.pin] = nil
        bindings[.clipboardHistory] = nil
        #expect(bindings.conflicts().isEmpty)
        #expect(bindings[.pin] == nil)
    }

    @Test("冲突查找排除自身")
    func conflictLookupExcludingSelf() throws {
        let bindings = HotkeyBindings.defaults
        let combo = try #require(bindings[.quickCapture])
        #expect(bindings.conflictingAction(for: combo, excluding: .quickCapture) == nil)
        #expect(bindings.conflictingAction(for: combo, excluding: .pin) == .quickCapture)
    }

    @Test("Hotkey Codable 往返")
    func hotkeyCodableRoundTrip() throws {
        let hotkey = Hotkey(keyCode: 35, modifiers: [.option, .command], keyLabel: "P")
        let data = try JSONEncoder().encode(hotkey)
        let decoded = try JSONDecoder().decode(Hotkey.self, from: data)
        #expect(decoded == hotkey)
    }
}
