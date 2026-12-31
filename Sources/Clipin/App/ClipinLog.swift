import AppKit
import ClipinCore
import OSLog

/// 极轻量诊断日志：系统 os.Logger + 本地 256 KB 滚动文件（~/Library/Logs/Clipin/clipin.log）。
/// 空闲零开销；后台串行队列异步追加写；绝不记录剪切板内容或个人目录路径。
enum ClipinLog {
    private static let logger = Logger(subsystem: "com.wangx.clipin", category: "app")
    private static let queue = DispatchQueue(label: "com.wangx.clipin.log", qos: .utility)
    private static let file = RollingLogFile(directory: RollingLogFile.defaultDirectory())

    static func info(_ tag: String, _ message: String) {
        logger.info("[\(tag, privacy: .public)] \(message, privacy: .public)")
        write(level: "INFO", tag: tag, message: message)
    }

    static func error(_ tag: String, _ message: String) {
        logger.error("[\(tag, privacy: .public)] \(message, privacy: .public)")
        write(level: "ERROR", tag: tag, message: message)
    }

    static func elapsedMs(since start: CFAbsoluteTime) -> Int {
        Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
    }

    @MainActor
    static func openLogDirectory() {
        let dir = file.directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    private static func write(level: String, tag: String, message: String) {
        let ts = Date().formatted(
            .iso8601.year().month().day().time(includingFractionalSeconds: true))
        let line = "\(ts) [\(level)] [\(tag)] \(message)"
        queue.async {
            file.append(line: line)
        }
    }
}
