import AppKit
import ClipinCore
import Testing
@testable import ClipinApp

@Suite("HistoryPanel UI", .serialized)
@MainActor
struct HistoryPanelUITests {

    @Test("剪切板历史面板：右侧预览框放大、主按钮居左 116pt、贴图与删除严格居右不重叠")
    func historyPanelLayoutAndButtonAlignment() {
        UITestSupport.ensureAppReady()
        let tempDir = UITestSupport.makeTempDirectory(prefix: "clipin-history-ui")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = Settings()
        let service = ClipboardHistoryService(
            settings: settings,
            storage: HistoryStorage(rootDirectory: tempDir))
        service.record(.text("这是一条用于 UI 布局验证的剪切板文本内容"), sourceAppName: "Notes")

        var closed = false
        let controller = HistoryPanelController(
            service: service,
            settings: settings,
            onChoose: { _ in },
            onPin: { _ in },
            onSettingsChange: { _ in },
            openSettings: {},
            onClose: { closed = true })
        defer { controller.close() }

        controller.show()
        let panel = controller.windowForTesting
        #expect(panel.isMovableByWindowBackground)
        guard let surface = panel.contentView else {
            Issue.record("HistoryPanel contentView 不应为空")
            return
        }
        surface.layoutSubtreeIfNeeded()

        // 1. 面板尺寸符合 840×580（小屏下由 HistoryPanelLogic.panelSize 钳制）
        if let visible = NSScreen.main?.visibleFrame {
            let expected = HistoryPanelLogic.panelSize(
                visibleWidth: Double(visible.width),
                visibleHeight: Double(visible.height))
            #expect(abs(panel.frame.width - expected.width) < 1.5)
            #expect(abs(panel.frame.height - expected.height) < 1.5)
        } else {
            #expect(panel.frame.width >= 620)
            #expect(panel.frame.height >= 450)
        }

        // 2. 找到右侧预览区，验证预览框显著大于旧版 323×274
        guard let previewPane = UITestSupport.allSubviews(in: surface)
            .first(where: { $0 is HistoryPreviewPaneView }) else {
            Issue.record("未找到 HistoryPreviewPaneView")
            return
        }
        let previewPaneRect = UITestSupport.rectInRoot(previewPane, root: surface)
        #expect(previewPaneRect.width >= panel.frame.width - 275)
        #expect(previewPaneRect.height >= panel.frame.height - 90)

        // 3. 验证底部按钮：主按钮居左 (116pt)，贴图与删除居右且互不重叠
        let expectedPrimaryTitle = settings.autoPaste ? "粘贴" : "复制"
        let primaryBtn = UITestSupport.findControl(in: previewPane, accessibilityLabel: expectedPrimaryTitle)
        let pinBtn = UITestSupport.findButton(in: previewPane, title: "贴图")
        let deleteBtn = UITestSupport.findButton(in: previewPane, title: "删除")
        #expect(primaryBtn != nil)
        #expect(pinBtn != nil)
        #expect(deleteBtn != nil)

        if let primaryBtn, let pinBtn, let deleteBtn {
            let paneBounds = previewPane.bounds
            let rPrimary = UITestSupport.rectInRoot(primaryBtn, root: previewPane)
            let rPin = UITestSupport.rectInRoot(pinBtn, root: previewPane)
            let rDelete = UITestSupport.rectInRoot(deleteBtn, root: previewPane)

            #expect(UITestSupport.isWithinBounds(rPrimary, outer: paneBounds))
            #expect(UITestSupport.isWithinBounds(rPin, outer: paneBounds))
            #expect(UITestSupport.isWithinBounds(rDelete, outer: paneBounds))

            // 主按钮固定宽 116pt 且贴左侧 14pt
            #expect(abs(rPrimary.width - 116) < 1.0)
            #expect(abs(rPrimary.minX - 14) < 1.5)

            // 删除按钮贴右侧 14pt，贴图紧挨删除左侧，均严格居右且与主按钮有留白间距
            #expect(abs((paneBounds.width - rDelete.maxX) - 14) < 1.5)
            #expect(rPin.maxX < rDelete.minX)
            #expect(rPrimary.maxX + 40 < rPin.minX)
            #expect(!rPrimary.intersects(rPin))
            #expect(!rPin.intersects(rDelete))
        }

        // 4. 校验文本预览已渲染
        let textView = UITestSupport.allSubviews(in: previewPane).compactMap { $0 as? NSTextView }.first
        #expect(textView?.string.contains("UI 布局验证") == true)

        // 5. 关闭彻底释放
        controller.close()
        #expect(closed)
        #expect(panel.contentView == nil)
    }

    @Test("清空历史按钮触发统一非模态危险弹窗且连续点击防重")
    func historyClearDialogDeduplicatesAndRestoresState() {
        UITestSupport.ensureAppReady()
        let tempDir = UITestSupport.makeTempDirectory(prefix: "clipin-history-clear-ui")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = Settings()
        let service = ClipboardHistoryService(
            settings: settings,
            storage: HistoryStorage(rootDirectory: tempDir))
        service.record(.text("条目 1"), sourceAppName: "Notes")

        let controller = HistoryPanelController(
            service: service,
            settings: settings,
            onChoose: { _ in },
            onPin: { _ in },
            onSettingsChange: { _ in },
            openSettings: {},
            onClose: {})
        defer { controller.close() }

        controller.show()
        let baseline = ClipinDialogPanel.activeCount
        controller.clearClicked()
        controller.clearClicked() // 第二次应被防重拦截
        #expect(ClipinDialogPanel.activeCount == baseline + 1)

        // 关闭所有测试弹窗清理现场
        for window in NSApp.windows {
            if let dialog = window as? ClipinDialogPanel {
                dialog.dismiss()
            }
        }
        #expect(ClipinDialogPanel.activeCount == baseline)
    }
}
