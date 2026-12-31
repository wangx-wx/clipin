import AppKit
import Testing
@testable import ClipinApp

@Suite("WelcomeWindow UI", .serialized)
@MainActor
struct WelcomeWindowTests {

    @Test("欢迎授权窗：460pt 宽、三项功能与快捷键、权限卡默认待授权、按钮不越界不重叠")
    func welcomeWindowLayoutAndContent() {
        UITestSupport.ensureAppReady()
        var closed = false
        let controller = WelcomeWindowController { closed = true }
        defer { controller.close() }

        guard let window = controller.window, let content = window.contentView else {
            Issue.record("WelcomeWindowController 缺少窗口或 contentView")
            return
        }
        content.layoutSubtreeIfNeeded()

        #expect(abs(content.bounds.width - 460) < 1.0)
        #expect(content.bounds.height >= 400)

        let texts = UITestSupport.allLabelTexts(in: content)
        #expect(texts.contains("纯本机 · 不联网"))
        #expect(texts.contains("欢迎使用 Clipin"))
        #expect(texts.contains("快速截图与自定义标注"))
        #expect(texts.contains("桌面悬浮贴图"))
        #expect(texts.contains("剪切板历史"))
        #expect(texts.contains("⌥⌘A"))
        #expect(texts.contains("⌥⌘S"))
        #expect(texts.contains("⌥⌘P"))
        #expect(texts.contains("⌥⌘V"))
        #expect(texts.contains("待授权"))

        let laterBtn = UITestSupport.findControl(in: content, accessibilityLabel: "稍后再说")
        let openBtn = UITestSupport.findControl(in: content, accessibilityLabel: "前往系统设置授权 →")
        let closeDot = UITestSupport.findButton(in: content, title: "关闭欢迎窗口")
        #expect(laterBtn != nil)
        #expect(openBtn != nil)
        #expect(closeDot != nil)

        if let laterBtn, let openBtn {
            let rLater = UITestSupport.rectInRoot(laterBtn, root: content)
            let rOpen = UITestSupport.rectInRoot(openBtn, root: content)
            #expect(UITestSupport.isWithinBounds(rLater, outer: content.bounds))
            #expect(UITestSupport.isWithinBounds(rOpen, outer: content.bounds))
            #expect(!rLater.intersects(rOpen))
            #expect(rLater.maxX < rOpen.minX)
        }

        controller.close()
        #expect(closed)
        #expect(window.contentView == nil)
    }

    @Test("权限检测通过后状态卡切换为已授权，主按钮变为开始使用")
    func welcomeWindowTransitionsToGranted() {
        UITestSupport.ensureAppReady()
        let controller = WelcomeWindowController {}
        defer { controller.close() }

        guard let content = controller.window?.contentView else {
            Issue.record("WelcomeWindowController 缺少 contentView")
            return
        }
        controller.handlePermissionGranted()

        let texts = UITestSupport.allLabelTexts(in: content)
        #expect(texts.contains("已授权"))
        #expect(texts.contains("已获得「屏幕录制」权限"))
        #expect(UITestSupport.findControl(in: content, accessibilityLabel: "开始使用") != nil)
    }
}
