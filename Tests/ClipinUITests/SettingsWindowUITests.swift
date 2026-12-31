import AppKit
import ClipinCore
import Testing
@testable import ClipinApp

@Suite("SettingsWindow UI", .serialized)
@MainActor
struct SettingsWindowUITests {

    @Test("设置窗口包含全部核心分组，调整历史条数步进器实时同步设置")
    func settingsWindowLayoutAndHistoryLimitStepper() {
        UITestSupport.ensureAppReady()
        var latestSettings = Settings()
        var closed = false

        let controller = SettingsWindowController(
            settings: latestSettings,
            onChange: { latestSettings = $0 },
            onClearHistory: {},
            onRecordingChange: { _ in },
            onClose: { closed = true })
        defer { controller.close() }

        guard let window = controller.window, let content = window.contentView else {
            Issue.record("SettingsWindowController 缺少窗口或 contentView")
            return
        }
        content.layoutSubtreeIfNeeded()

        let texts = UITestSupport.allLabelTexts(in: content)
        #expect(texts.contains("通用"))
        #expect(texts.contains("快捷键"))
        #expect(texts.contains("截图"))
        #expect(texts.contains("剪切板"))
        #expect(texts.contains("权限"))

        // 触发历史条数步进器变更，验证设置值实时更新
        guard let stepper = UITestSupport.allSubviews(in: content)
            .compactMap({ $0 as? NSStepper }).first else {
            Issue.record("未找到历史条数步进器 NSStepper")
            return
        }
        stepper.integerValue = 450
        stepper.sendAction(stepper.action, to: stepper.target)
        #expect(latestSettings.historyLimit == 450)

        controller.close()
        #expect(closed)
    }

    @Test("点击设置窗口空白处自动退出快捷键录制并恢复全局快捷键")
    func clickingOutsideExitsHotkeyRecording() {
        UITestSupport.ensureAppReady()
        var recordingStates: [Bool] = []

        let controller = SettingsWindowController(
            settings: Settings(),
            onChange: { _ in },
            onClearHistory: {},
            onRecordingChange: { recordingStates.append($0) },
            onClose: {})
        defer { controller.close() }

        guard let window = controller.window, let content = window.contentView else {
            Issue.record("SettingsWindowController 缺少窗口或 contentView")
            return
        }
        guard let recorder = UITestSupport.allSubviews(in: content)
            .compactMap({ $0 as? HotkeyRecorderView }).first else {
            Issue.record("未找到 HotkeyRecorderView")
            return
        }

        // 点击录制框进入录制态
        recorder.performClick(nil)
        #expect(recorder.isRecording)
        #expect(recordingStates.last == true)

        // 模拟失焦（或点击外部），退出录制并恢复全局快捷键
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        #expect(!recorder.isRecording)
        #expect(recordingStates.last == false)
    }
}
