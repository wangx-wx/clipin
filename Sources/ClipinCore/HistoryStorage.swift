import Foundation

/// 历史本地存储：
/// ```
/// <root>/
/// ├── history.json     元数据（文字、时间、图片哈希与尺寸）
/// ├── images/<hash>.png       图片原图，按哈希去重
/// └── thumbnails/<hash>.png   列表缩略图，可删可重建
/// ```
/// root 可注入以便测试；生产为 Application Support/Clipin。
public final class HistoryStorage: @unchecked Sendable {
    public let rootDirectory: URL
    private let fileManager: FileManager

    public init(rootDirectory: URL, fileManager: FileManager = .default) {
        self.rootDirectory = rootDirectory
        self.fileManager = fileManager
    }

    /// 生产默认目录：~/Library/Application Support/Clipin
    public static func defaultRootDirectory() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent("Clipin", isDirectory: true)
    }

    private var metadataURL: URL {
        rootDirectory.appendingPathComponent("history.json")
    }

    private var imagesDirectory: URL {
        rootDirectory.appendingPathComponent("images", isDirectory: true)
    }

    private var thumbnailsDirectory: URL {
        rootDirectory.appendingPathComponent("thumbnails", isDirectory: true)
    }

    public func imageURL(hash: String) -> URL {
        imagesDirectory.appendingPathComponent("\(hash).png")
    }

    public func thumbnailURL(hash: String) -> URL {
        thumbnailsDirectory.appendingPathComponent("\(hash).png")
    }

    // MARK: - 目录与权限

    /// 建目录并收紧权限为仅当前用户（0700）。
    public func prepareDirectories() throws {
        for directory in [rootDirectory, imagesDirectory, thumbnailsDirectory] {
            try fileManager.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try? fileManager.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
    }

    // MARK: - 元数据

    /// 无存档或存档损坏时返回空历史，绝不因历史问题阻止启动。
    public func load() -> [HistoryItem] {
        guard let data = try? Data(contentsOf: metadataURL),
              let items = try? JSONDecoder().decode([HistoryItem].self, from: data)
        else {
            return []
        }
        return items
    }

    public func save(items: [HistoryItem]) throws {
        try prepareDirectories()
        let data = try JSONEncoder().encode(items)
        try data.write(to: metadataURL, options: .atomic)
        try? fileManager.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: metadataURL.path)
    }

    // MARK: - 图片文件

    @discardableResult
    public func storeImage(data: Data, hash: String) throws -> URL {
        try prepareDirectories()
        let url = imageURL(hash: hash)
        if !fileManager.fileExists(atPath: url.path) {
            try data.write(to: url, options: .atomic)
            try? fileManager.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        return url
    }

    @discardableResult
    public func storeThumbnail(data: Data, hash: String) throws -> URL {
        try prepareDirectories()
        let url = thumbnailURL(hash: hash)
        if !fileManager.fileExists(atPath: url.path) {
            try data.write(to: url, options: .atomic)
        }
        return url
    }

    public func imageData(hash: String) -> Data? {
        try? Data(contentsOf: imageURL(hash: hash))
    }

    /// 删除被移除条目的图片文件；哈希仍被剩余条目引用时保留。
    public func deleteFiles(for removed: [HistoryItem], keeping remaining: [HistoryItem]) {
        let referenced = Set(remaining.compactMap(\.imageHash))
        for item in removed {
            guard let hash = item.imageHash, !referenced.contains(hash) else { continue }
            try? fileManager.removeItem(at: imageURL(hash: hash))
            try? fileManager.removeItem(at: thumbnailURL(hash: hash))
        }
    }
}
