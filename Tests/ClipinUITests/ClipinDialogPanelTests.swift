import AppKit
import Testing
@testable import ClipinApp

@Suite("ClipinDialogPanel UI", .serialized)
@MainActor
struct ClipinDialogPanelTests {

    @Test("更新提示弹窗：380pt 宽、含版本徽章与步骤卡片、所有按钮不越界不重叠")
    func updateDialogLayoutAndNonOverlap() {
        UITestSupport.ensureAppReady()
        let beforeCount = ClipinDialogPanel.activeCount

        let panel = ClipinDialogPanel.present(
            tag: "test.update",
            width: 380,
            tone: .accent,
            symbolName: "arrow.down.circle",
            title: "发现新版本",
            badge: "v1.0.1 → v1.0.2",
            message: "可直接在应用内下载、校验 SHA-256 并自动重启完成更新。",
            steps: ["步骤一说明", "步骤二说明"],
            leadingLinkTitle: "查看更新日志",
            leadingLinkHandler: {},
            actions: [
                .init(title: "稍后", style: .secondary),
                .init(title: "下载并更新", style: .primary),
            ])
        defer { panel.dismiss() }

        #expect(panel.isFloatingPanel)
        #expect(ClipinDialogPanel.activeCount == beforeCount + 1)

        guard let surface = panel.contentView else {
            Issue.record("ClipinDialogPanel contentView 不应为空")
            return
        }
        surface.layoutSubtreeIfNeeded()
        #expect(abs(surface.bounds.width - 380) < 1.0)
        #expect(surface.bounds.height > 120)

        let texts = UITestSupport.allLabelTexts(in: surface)
        #expect(texts.contains("发现新版本"))
        #expect(texts.contains("v1.0.1 → v1.0.2"))
        #expect(texts.contains("步骤一说明"))
        #expect(texts.contains("步骤二说明"))

        let laterBtn = UITestSupport.findControl(in: surface, accessibilityLabel: "稍后")
        let primaryBtn = UITestSupport.findControl(in: surface, accessibilityLabel: "下载并更新")
        let linkBtn = UITestSupport.findButton(in: surface, title: "查看更新日志")
        #expect(laterBtn != nil)
        #expect(primaryBtn != nil)
        #expect(linkBtn != nil)

        if let laterBtn, let primaryBtn, let linkBtn {
            let rLater = UITestSupport.rectInRoot(laterBtn, root: surface)
            let rPrimary = UITestSupport.rectInRoot(primaryBtn, root: surface)
            let rLink = UITestSupport.rectInRoot(linkBtn, root: surface)
            #expect(UITestSupport.isWithinBounds(rLater, outer: surface.bounds))
            #expect(UITestSupport.isWithinBounds(rPrimary, outer: surface.bounds))
            #expect(UITestSupport.isWithinBounds(rLink, outer: surface.bounds))
            #expect(!rLater.intersects(rPrimary))
            #expect(!rLink.intersects(rLater))
            #expect(!rLink.intersects(rPrimary))
            // 方案 2：双按钮等宽并排，链接按钮居中位于按钮下方（AppKit 坐标系下 maxY 更小）
            #expect(abs(rLater.width - rPrimary.width) < 1.5)
            #expect(rLater.maxX < rPrimary.minX)
            #expect(rLink.maxY <= rLater.minY)
        }
    }

    @Test("普通主按钮响应回车，Esc 关闭并彻底释放 contentView")
    func primaryEnterAndEscapeDismiss() {
        UITestSupport.ensureAppReady()
        var primaryTriggered = false
        var dismissed = false

        let p1 = ClipinDialogPanel.present(
            tag: "test.enter",
            width: 360,
            tone: .success,
            symbolName: "checkmark.circle",
            title: "已是最新版本",
            message: "无需更新。",
            actions: [.init(title: "好", style: .primary) { primaryTriggered = true }],
            onDismiss: { dismissed = true })

        if let enterEvent = UITestSupport.makeKeyDownEvent(keyCode: 36, characters: "\r") {
            p1.keyDown(with: enterEvent)
        }
        #expect(primaryTriggered)
        #expect(dismissed)
        #expect(p1.contentView == nil)

        var escDismissed = false
        let p2 = ClipinDialogPanel.present(
            tag: "test.esc",
            width: 360,
            tone: .warning,
            symbolName: "exclamationmark.circle",
            title: "提示",
            message: "测试 Esc 关闭",
            actions: [.init(title: "好", style: .primary)],
            onDismiss: { escDismissed = true })

        if let escEvent = UITestSupport.makeKeyDownEvent(keyCode: 53) {
            p2.keyDown(with: escEvent)
        }
        #expect(escDismissed)
        #expect(p2.contentView == nil)
    }

    @Test("危险操作（清空历史）按回车绝不误触")
    func dangerActionDoesNotTriggerOnEnter() {
        UITestSupport.ensureAppReady()
        var dangerTriggered = false

        let panel = ClipinDialogPanel.present(
            tag: "test.danger",
            width: 360,
            tone: .danger,
            symbolName: "trash",
            title: "清空全部剪切板历史？",
            message: "不可撤销。",
            actions: [
                .init(title: "取消", style: .secondary),
                .init(title: "清空历史", style: .danger) { dangerTriggered = true },
            ])
        defer { panel.dismiss() }

        if let enterEvent = UITestSupport.makeKeyDownEvent(keyCode: 36, characters: "\r") {
            panel.keyDown(with: enterEvent)
        }
        #expect(!dangerTriggered)
        #expect(panel.contentView != nil)
    }

    @Test("同 tag 连续弹出自动去重，不叠加重复弹窗")
    func sameTagDeduplicatesDialogs() {
        UITestSupport.ensureAppReady()
        let baseline = ClipinDialogPanel.activeCount

        let first = ClipinDialogPanel.present(
            tag: "test.dedup",
            width: 360,
            tone: .accent,
            symbolName: "info.circle",
            title: "第一个",
            message: "内容 1",
            actions: [.init(title: "好", style: .primary)])
        let second = ClipinDialogPanel.present(
            tag: "test.dedup",
            width: 360,
            tone: .accent,
            symbolName: "info.circle",
            title: "第二个",
            message: "内容 2",
            actions: [.init(title: "好", style: .primary)])
        defer { second.dismiss() }

        #expect(first.contentView == nil)
        #expect(second.contentView != nil)
        #expect(ClipinDialogPanel.activeCount == baseline + 1)
    }

    @Test("进度面板包含进度条与文案，关闭后释放 contentView")
    func progressPanelLayoutAndRelease() {
        UITestSupport.ensureAppReady()
        let panel = ClipinProgressPanel.present(
            title: "正在更新 Clipin",
            message: "正在下载并校验 v1.0.2 安装包…")
        guard let surface = panel.contentView else {
            Issue.record("ClipinProgressPanel contentView 不应为空")
            return
        }
        let texts = UITestSupport.allLabelTexts(in: surface)
        #expect(texts.contains("正在更新 Clipin"))
        #expect(texts.contains("正在下载并校验 v1.0.2 安装包…"))
        let hasProgress = UITestSupport.allSubviews(in: surface).contains { $0 is NSProgressIndicator }
        #expect(hasProgress)

        panel.dismiss()
        #expect(panel.contentView == nil)
    }
}
