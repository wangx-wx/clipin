import Foundation
import Testing
import ClipinCore

@Suite("HistoryStorage")
final class HistoryStorageTests {
    private let root: URL
    private let storage: HistoryStorage

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipin-tests-\(UUID().uuidString)", isDirectory: true)
        storage = HistoryStorage(rootDirectory: root)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeItem(text: String) -> HistoryItem {
        HistoryItem(kind: .text, text: text, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test("元数据保存读取往返")
    func saveLoadRoundTrip() throws {
        let items = [makeItem(text: "一"), makeItem(text: "二")]
        try storage.save(items: items)
        #expect(storage.load() == items)
    }

    @Test("无存档返回空历史")
    func loadEmptyWhenNothingStored() {
        #expect(storage.load().isEmpty)
    }

    @Test("history.json 损坏回落空历史不崩溃")
    func corruptedJSONFallsBackToEmpty() throws {
        try storage.prepareDirectories()
        try Data("not json".utf8).write(to: root.appendingPathComponent("history.json"))
        #expect(storage.load().isEmpty)
    }

    @Test("图片按哈希存文件，重复存不覆盖报错")
    func storeImageByHash() throws {
        let data = Data([0x89, 0x50, 0x4E, 0x47])
        let url = try storage.storeImage(data: data, hash: "abc123")
        #expect(url.lastPathComponent == "abc123.png")
        #expect(try Data(contentsOf: url) == data)
        _ = try storage.storeImage(data: data, hash: "abc123")
        #expect(storage.imageData(hash: "abc123") == data)
        #expect(storage.imageData(hash: "missing") == nil)
    }

    @Test("删除条目清理无引用图片与缩略图，仍被引用则保留")
    func deleteFilesOnlyWhenUnreferenced() throws {
        let imageItem = HistoryItem(
            kind: .image, imageHash: "hash1", pixelWidth: 10, pixelHeight: 10,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        _ = try storage.storeImage(data: Data([1]), hash: "hash1")
        _ = try storage.storeThumbnail(data: Data([2]), hash: "hash1")

        // 仍有条目引用同一哈希：不删。
        storage.deleteFiles(for: [imageItem], keeping: [imageItem])
        #expect(storage.imageData(hash: "hash1") != nil)

        // 无引用：原图与缩略图都删。
        storage.deleteFiles(for: [imageItem], keeping: [])
        #expect(storage.imageData(hash: "hash1") == nil)
        #expect(!FileManager.default.fileExists(
            atPath: storage.thumbnailURL(hash: "hash1").path))
    }

    @Test("目录权限收紧为 0700")
    func directoryPermissions() throws {
        try storage.prepareDirectories()
        let attrs = try FileManager.default.attributesOfItem(atPath: root.path)
        let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(permissions == 0o700)
    }
}
