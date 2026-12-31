import Foundation
import Testing
@testable import ClipinCore

@Suite("RollingLogFile")
struct DiagnosticLogTests {
    @Test("默认单文件上限为 256 KB，超限自动轮转保留 1 份备份")
    func rotatesWhenExceedingMaxBytes() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipin-log-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        #expect(RollingLogFile.defaultMaxBytes == 256 * 1024)

        let writer = RollingLogFile(directory: tempDir, maxBytes: 120)
        writer.append(line: String(repeating: "A", count: 80))
        #expect(FileManager.default.fileExists(atPath: writer.logURL.path))
        #expect(!FileManager.default.fileExists(atPath: writer.backupURL.path))

        // 第二条写入使总大小超过 120 字节，触发轮转
        writer.append(line: String(repeating: "B", count: 80))
        #expect(FileManager.default.fileExists(atPath: writer.backupURL.path))
        let backupText = try String(contentsOf: writer.backupURL, encoding: .utf8)
        let currentText = try String(contentsOf: writer.logURL, encoding: .utf8)
        #expect(backupText.contains("AAAA"))
        #expect(currentText.contains("BBBB"))
        #expect(!currentText.contains("AAAA"))
    }
}
