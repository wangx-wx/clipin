import AppKit
import ClipinCore
import ImageIO
import UniformTypeIdentifiers

/// 剪切板历史服务：监听 + 历史集合 + 本地存储 + 回拷。
/// 常驻内存只保留元数据列表，图片原图在磁盘，缩略图按需读。
@MainActor
final class ClipboardHistoryService {
    private(set) var history: ClipboardHistory
    private let storage: HistoryStorage
    private var monitor: ClipboardMonitor?

    init(settings: Settings, storage: HistoryStorage = HistoryStorage(
        rootDirectory: HistoryStorage.defaultRootDirectory())) {
        self.storage = storage
        history = ClipboardHistory(
            items: storage.load(),
            limit: settings.historyLimit,
            isPaused: settings.pauseRecording)
    }

    func start() {
        let monitor = ClipboardMonitor { [weak self] content, sourceAppName in
            self?.record(content, sourceAppName: sourceAppName)
        }
        self.monitor = monitor
        monitor.start()
    }

    func stop() {
        monitor?.stop()
        monitor = nil
    }

    /// 设置变更同步：上限（立即淘汰并清理文件）与暂停状态。
    func applySettings(_ settings: Settings) {
        history.isPaused = settings.pauseRecording
        let removed = history.setLimit(settings.historyLimit)
        if !removed.isEmpty {
            storage.deleteFiles(for: removed, keeping: history.items)
            persist()
        }
    }

    // MARK: - 记录

    private func record(_ content: ClipboardContent, sourceAppName: String?) {
        let result: ClipboardHistory.RecordResult?
        switch content {
        case .text(let text):
            result = history.recordText(text, sourceAppName: sourceAppName)
        case .image(let data, let width, let height):
            let hash = ContentHash.sha256Hex(data)
            result = history.recordImage(
                hash: hash, pixelWidth: width, pixelHeight: height,
                sourceAppName: sourceAppName)
            if result != nil {
                _ = try? storage.storeImage(data: data, hash: hash)
                if let thumbnail = Self.makeThumbnailPNG(from: data) {
                    _ = try? storage.storeThumbnail(data: thumbnail, hash: hash)
                }
            }
        }
        guard let result else { return }
        if !result.removed.isEmpty {
            storage.deleteFiles(for: result.removed, keeping: history.items)
        }
        persist()
    }

    // MARK: - 面板操作

    func search(_ query: String) -> [HistoryItem] {
        history.search(query)
    }

    func remove(id: UUID) {
        guard let removed = history.remove(id: id) else { return }
        storage.deleteFiles(for: [removed], keeping: history.items)
        persist()
    }

    func clearAll() {
        let removed = history.clear()
        storage.deleteFiles(for: removed, keeping: [])
        persist()
    }

    /// 历史图片原图数据（贴图来源）。
    func imageData(for item: HistoryItem) -> Data? {
        guard let hash = item.imageHash else { return nil }
        return storage.imageData(hash: hash)
    }

    /// 历史图片原图磁盘路径（用于 ImageIO 流式降采样预览，避免把整张原图读入内存）。
    func imageURL(for item: HistoryItem) -> URL? {
        guard let hash = item.imageHash else { return nil }
        let url = storage.imageURL(hash: hash)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func thumbnailURL(for item: HistoryItem) -> URL? {
        guard let hash = item.imageHash else { return nil }
        return storage.thumbnailURL(hash: hash)
    }

    /// 把条目写回剪切板。返回是否成功；成功后抑制监听重复记录。
    @discardableResult
    func copyToPasteboard(_ item: HistoryItem) -> Bool {
        let pasteboard = NSPasteboard.general
        switch item.kind {
        case .text:
            guard let text = item.text else { return false }
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        case .image:
            guard let hash = item.imageHash,
                  let data = storage.imageData(hash: hash) else { return false }
            pasteboard.clearContents()
            pasteboard.setData(data, forType: .png)
        }
        monitor?.noteSelfWrite()
        return true
    }

    private func persist() {
        try? storage.save(items: history.items)
    }

    // MARK: - 缩略图

    /// 使用 ImageIO 流式生成最长边 72px 的 PNG 缩略图，避免为生成缩略图完整解码 4K 原图。
    private static func makeThumbnailPNG(from data: Data) -> Data? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 72,
            ]
            guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let mutableData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(
                mutableData, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(dest, cgThumb, nil)
            guard CGImageDestinationFinalize(dest) else { return nil }
            return mutableData as Data
        }
    }
}
