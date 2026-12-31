import Foundation
import Testing
import ClipinCore

@Suite("ClipboardHistory")
struct HistoryTests {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("新增文字置顶")
    func recordTextPutsNewestFirst() {
        var history = ClipboardHistory(limit: 300)
        history.recordText("第一条", sourceAppName: nil, at: t0)
        history.recordText("第二条", sourceAppName: "Safari", at: t0.addingTimeInterval(60))
        #expect(history.items.map(\.text) == ["第二条", "第一条"])
        #expect(history.items[0].kind == .text)
        #expect(history.items[0].sourceAppName == "Safari")
    }

    @Test("重复文字去重并移到最前，不新增")
    func duplicateTextMovesToFront() {
        var history = ClipboardHistory(limit: 300)
        let first = history.recordText("重复", sourceAppName: nil, at: t0)
        history.recordText("中间", sourceAppName: nil, at: t0.addingTimeInterval(10))
        let again = history.recordText("重复", sourceAppName: nil, at: t0.addingTimeInterval(20))
        #expect(history.items.count == 2)
        #expect(history.items[0].text == "重复")
        #expect(again?.item.id == first?.item.id)
        #expect(history.items[0].createdAt == t0.addingTimeInterval(20))
    }

    @Test("重复图片按哈希去重")
    func duplicateImageMovesToFront() {
        var history = ClipboardHistory(limit: 300)
        history.recordImage(hash: "abc", pixelWidth: 100, pixelHeight: 50,
                            sourceAppName: nil, at: t0)
        history.recordText("文字", sourceAppName: nil, at: t0.addingTimeInterval(10))
        history.recordImage(hash: "abc", pixelWidth: 100, pixelHeight: 50,
                            sourceAppName: nil, at: t0.addingTimeInterval(20))
        #expect(history.items.count == 2)
        #expect(history.items[0].kind == .image)
        #expect(history.items[0].imageHash == "abc")
    }

    @Test("超过上限淘汰最旧并回报被淘汰条目")
    func limitEvictsOldest() {
        var history = ClipboardHistory(limit: 2)
        history.recordText("一", sourceAppName: nil, at: t0)
        history.recordText("二", sourceAppName: nil, at: t0.addingTimeInterval(1))
        let result = history.recordText("三", sourceAppName: nil, at: t0.addingTimeInterval(2))
        #expect(history.items.map(\.text) == ["三", "二"])
        #expect(result?.removed.map(\.text) == ["一"])
    }

    @Test("调小上限立即淘汰")
    func shrinkingLimitEvicts() {
        var history = ClipboardHistory(limit: 300)
        for i in 0..<5 {
            history.recordText("条目\(i)", sourceAppName: nil,
                               at: t0.addingTimeInterval(Double(i)))
        }
        let removed = history.setLimit(2)
        #expect(history.items.count == 2)
        #expect(removed.count == 3)
    }

    @Test("暂停记录时不新增")
    func pausedDoesNotRecord() {
        var history = ClipboardHistory(limit: 300)
        history.isPaused = true
        let result = history.recordText("不该记录", sourceAppName: nil, at: t0)
        #expect(result == nil)
        #expect(history.items.isEmpty)
    }

    @Test("空白文字不记录")
    func blankTextIgnored() {
        var history = ClipboardHistory(limit: 300)
        let blank = history.recordText("   \n ", sourceAppName: nil, at: t0)
        #expect(blank == nil)
        #expect(history.items.isEmpty)
    }

    @Test("删除单条与清空")
    func removeAndClear() {
        var history = ClipboardHistory(limit: 300)
        history.recordText("一", sourceAppName: nil, at: t0)
        history.recordText("二", sourceAppName: nil, at: t0.addingTimeInterval(1))
        let target = history.items[1]
        let removed = history.remove(id: target.id)
        #expect(removed?.text == "一")
        #expect(history.items.count == 1)
        let removedAgain = history.remove(id: target.id)
        #expect(removedAgain == nil)
        let clearedItems = history.clear()
        #expect(clearedItems.count == 1)
        #expect(history.items.isEmpty)
    }

    @Test("搜索文字大小写不敏感，空查询返回全部")
    func searchText() {
        var history = ClipboardHistory(limit: 300)
        history.recordText("Hello World", sourceAppName: nil, at: t0)
        history.recordText("另一条", sourceAppName: nil, at: t0.addingTimeInterval(1))
        #expect(history.search("hello").count == 1)
        #expect(history.search("WORLD").first?.text == "Hello World")
        #expect(history.search("").count == 2)
        #expect(history.search("不存在").isEmpty)
    }

    @Test("搜索图片按类型与尺寸元数据匹配")
    func searchImageMetadata() {
        var history = ClipboardHistory(limit: 300)
        history.recordImage(hash: "abc", pixelWidth: 1280, pixelHeight: 720,
                            sourceAppName: "预览", at: t0)
        history.recordText("文字", sourceAppName: nil, at: t0.addingTimeInterval(1))
        #expect(history.search("图片").first?.kind == .image)
        #expect(history.search("1280").first?.kind == .image)
        #expect(history.search("预览").first?.kind == .image)
    }

    @Test("敏感类型判定")
    func sensitiveTypes() {
        #expect(PasteboardSensitivity.isSensitive(types: ["org.nspasteboard.ConcealedType"]))
        #expect(PasteboardSensitivity.isSensitive(types: ["org.nspasteboard.TransientType"]))
        #expect(PasteboardSensitivity.isSensitive(types: ["org.nspasteboard.AutoGeneratedType"]))
        #expect(PasteboardSensitivity.isSensitive(
            types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
        #expect(!PasteboardSensitivity.isSensitive(types: ["public.utf8-plain-text"]))
        #expect(!PasteboardSensitivity.isSensitive(types: []))
    }

    @Test("内容哈希稳定且区分内容")
    func contentHash() {
        let a = ContentHash.sha256Hex(Data("clipin".utf8))
        #expect(a == ContentHash.sha256Hex(Data("clipin".utf8)))
        #expect(a != ContentHash.sha256Hex(Data("other".utf8)))
        #expect(a.count == 64)
    }

    @Test("键盘上下流索引：空列表返回 nil，正常增减并在首尾钳制")
    func keyboardNavigationSelectionIndex() {
        #expect(HistoryPanelLogic.nextSelectionIndex(current: 0, count: 0, delta: 1) == nil)
        #expect(HistoryPanelLogic.nextSelectionIndex(current: -1, count: 3, delta: 1) == 0)
        #expect(HistoryPanelLogic.nextSelectionIndex(current: -1, count: 3, delta: -1) == 0)
        #expect(HistoryPanelLogic.nextSelectionIndex(current: 0, count: 3, delta: 1) == 1)
        #expect(HistoryPanelLogic.nextSelectionIndex(current: 2, count: 3, delta: 1) == 2)
        #expect(HistoryPanelLogic.nextSelectionIndex(current: 1, count: 3, delta: -1) == 0)
        #expect(HistoryPanelLogic.nextSelectionIndex(current: 0, count: 3, delta: -1) == 0)
    }

    @Test("双栏右侧预览元数据文案：区分图片像素尺寸与文字字符数")
    func previewMetaText() {
        let img = HistoryItem(
            kind: .image, imageHash: "h", pixelWidth: 1920, pixelHeight: 1080,
            sourceAppName: "Clipin", createdAt: t0)
        let txt = HistoryItem(
            kind: .text, text: "Hello Clipin", sourceAppName: "终端", createdAt: t0)
        #expect(HistoryPanelLogic.previewMeta(for: img, relativeTime: "刚刚") == "图片 · 1920×1080 · 刚刚")
        #expect(HistoryPanelLogic.previewMeta(for: txt, relativeTime: "3 分钟前") == "文字 · 12 字符 · 3 分钟前")
    }

    @Test("超长文本预览截断保护：短文本原样返回，超长截断并附提示")
    func previewTextTruncation() {
        #expect(HistoryPanelLogic.previewText(for: "短文本", maxLength: 10) == "短文本")
        let exact = String(repeating: "a", count: 10)
        #expect(HistoryPanelLogic.previewText(for: exact, maxLength: 10) == exact)
        let long = String(repeating: "b", count: 25)
        let truncated = HistoryPanelLogic.previewText(for: long, maxLength: 10)
        #expect(truncated.hasPrefix(String(repeating: "b", count: 10)))
        #expect(truncated.contains("仅预览前 10 字"))
    }

    @Test("预览解码像素上限按屏幕倍率计算并钳制合理范围")
    func previewPixelLimitByScale() {
        #expect(HistoryPanelLogic.previewPixelLimit(displayMaxSide: 320, backingScale: 1) == 320)
        #expect(HistoryPanelLogic.previewPixelLimit(displayMaxSide: 320, backingScale: 2) == 640)
        #expect(HistoryPanelLogic.previewPixelLimit(displayMaxSide: 520, backingScale: 2) == 1024)
        #expect(HistoryPanelLogic.previewPixelLimit(displayMaxSide: 10, backingScale: 1) == 128)
        #expect(HistoryPanelLogic.previewPixelLimit(displayMaxSide: 2000, backingScale: 3) == 1024)
    }

    @Test("剪切板历史面板默认 840×580，小屏留边收缩且不低于最小尺寸")
    func panelSizeDefaultsAndClamps() {
        let standard = HistoryPanelLogic.panelSize(visibleWidth: 1512, visibleHeight: 944)
        #expect(standard.width == 840)
        #expect(standard.height == 580)

        let compact = HistoryPanelLogic.panelSize(visibleWidth: 800, visibleHeight: 540)
        #expect(compact.width == 752)
        #expect(compact.height == 492)

        let tiny = HistoryPanelLogic.panelSize(visibleWidth: 500, visibleHeight: 400)
        #expect(tiny.width == 620)
        #expect(tiny.height == 450)
    }
}
