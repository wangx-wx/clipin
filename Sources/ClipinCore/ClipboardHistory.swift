import Foundation

/// 历史集合逻辑：新增置顶、去重、上限淘汰、删除、清空、搜索。
/// 纯值类型，不碰文件与剪切板；淘汰/删除的条目回报给调用方清理图片文件。
public struct ClipboardHistory: Equatable, Sendable {
    /// 条目列表，最新在前。
    public private(set) var items: [HistoryItem]
    /// 保留上限（来自 Settings.historyLimit）。
    public private(set) var limit: Int
    /// 暂停记录时 record 系列直接返回 nil。
    public var isPaused: Bool

    public init(items: [HistoryItem] = [], limit: Int = 50, isPaused: Bool = false) {
        self.items = items
        self.limit = max(1, limit)
        self.isPaused = isPaused
    }

    public struct RecordResult: Equatable, Sendable {
        /// 记录后置顶的条目（新建或去重命中的旧条目）。
        public let item: HistoryItem
        /// 因超限被淘汰的条目，调用方据此清理图片文件。
        public let removed: [HistoryItem]
    }

    // MARK: - 记录

    @discardableResult
    public mutating func recordText(
        _ text: String, sourceAppName: String?, at date: Date = Date()
    ) -> RecordResult? {
        guard !isPaused else { return nil }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        if let index = items.firstIndex(where: { $0.kind == .text && $0.text == text }) {
            var existing = items.remove(at: index)
            existing.createdAt = date
            existing.sourceAppName = sourceAppName ?? existing.sourceAppName
            items.insert(existing, at: 0)
            return RecordResult(item: existing, removed: trimToLimit())
        }
        let item = HistoryItem(
            kind: .text, text: text, sourceAppName: sourceAppName, createdAt: date)
        items.insert(item, at: 0)
        return RecordResult(item: item, removed: trimToLimit())
    }

    @discardableResult
    public mutating func recordImage(
        hash: String, pixelWidth: Int, pixelHeight: Int,
        sourceAppName: String?, at date: Date = Date()
    ) -> RecordResult? {
        guard !isPaused else { return nil }
        if let index = items.firstIndex(where: { $0.kind == .image && $0.imageHash == hash }) {
            var existing = items.remove(at: index)
            existing.createdAt = date
            existing.sourceAppName = sourceAppName ?? existing.sourceAppName
            items.insert(existing, at: 0)
            return RecordResult(item: existing, removed: trimToLimit())
        }
        let item = HistoryItem(
            kind: .image, imageHash: hash,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            sourceAppName: sourceAppName, createdAt: date)
        items.insert(item, at: 0)
        return RecordResult(item: item, removed: trimToLimit())
    }

    // MARK: - 删除与上限

    @discardableResult
    public mutating func remove(id: UUID) -> HistoryItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    @discardableResult
    public mutating func clear() -> [HistoryItem] {
        let removed = items
        items = []
        return removed
    }

    /// 调整上限并立即淘汰，返回被淘汰条目。
    @discardableResult
    public mutating func setLimit(_ newLimit: Int) -> [HistoryItem] {
        limit = max(1, newLimit)
        return trimToLimit()
    }

    private mutating func trimToLimit() -> [HistoryItem] {
        guard items.count > limit else { return [] }
        let removed = Array(items[limit...])
        items.removeSubrange(limit...)
        return removed
    }

    // MARK: - 搜索

    /// 无索引子串扫描：数百条量级直接扫内存文字与元数据，不读图片原图。
    public func search(_ query: String) -> [HistoryItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter { item in
            if let text = item.text,
               text.range(of: trimmed, options: .caseInsensitive) != nil {
                return true
            }
            return item.searchableMetadata
                .range(of: trimmed, options: .caseInsensitive) != nil
        }
    }
}

/// 剪切板历史面板纯逻辑：键盘导航索引与右侧预览元数据文案。
public enum HistoryPanelLogic {
    /// 计算上下键移动后的目标行索引；空列表返回 nil，首尾钳制不越界。
    public static func nextSelectionIndex(current: Int, count: Int, delta: Int) -> Int? {
        guard count > 0 else { return nil }
        if current < 0 { return 0 }
        return min(max(0, current + delta), count - 1)
    }

    /// 右侧预览区元数据摘要（图片显示像素尺寸，文字显示字符数）。
    public static func previewMeta(for item: HistoryItem, relativeTime: String) -> String {
        switch item.kind {
        case .image:
            if let w = item.pixelWidth, let h = item.pixelHeight {
                return "图片 · \(w)×\(h) · \(relativeTime)"
            }
            return "图片 · \(relativeTime)"
        case .text:
            let count = item.text?.count ?? 0
            return "文字 · \(count) 字符 · \(relativeTime)"
        }
    }
}
