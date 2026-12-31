import Foundation

/// 极轻量本地滚动日志文件：默认单文件上限 256 KB，超限自动轮转保留 1 份 `.1` 备份
///（总占用 ≤ 512 KB）；不常驻文件句柄，不记录用户剪切板内容或个人路径。
public final class RollingLogFile: @unchecked Sendable {
    public static let defaultMaxBytes = 256 * 1024

    public let directory: URL
    public let logURL: URL
    public let backupURL: URL
    public let maxBytes: Int

    public init(directory: URL, filename: String = "clipin.log", maxBytes: Int = defaultMaxBytes) {
        self.directory = directory
        self.logURL = directory.appendingPathComponent(filename)
        self.backupURL = directory.appendingPathComponent("\(filename).1")
        self.maxBytes = max(1, maxBytes)
    }

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("Logs/Clipin", isDirectory: true)
    }

    public func append(line: String) {
        let payload = Data((line + "\n").utf8)
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)

        if let attrs = try? fm.attributesOfItem(atPath: logURL.path),
           let size = attrs[.size] as? Int,
           size + payload.count > maxBytes {
            try? fm.removeItem(at: backupURL)
            try? fm.moveItem(at: logURL, to: backupURL)
        }

        if fm.fileExists(atPath: logURL.path),
           let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: payload)
        } else {
            try? payload.write(to: logURL, options: .atomic)
        }
    }
}
