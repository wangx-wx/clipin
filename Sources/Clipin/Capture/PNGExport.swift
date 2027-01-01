import AppKit
import ClipinCore
import UniformTypeIdentifiers

/// 截图 PNG 出口：复制到剪切板（M1 历史自动记录）、手动保存与自动保存。
/// 快速截图、自定义编辑器与贴图共用。
@MainActor
enum PNGExport {
    static let lastSaveDirectoryKey = "clipin.pin.lastSaveDirectory"

    static func copyToPasteboard(_ pngData: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
    }

    /// 统一系统保存面板：记住上次保存目录、使用正常窗口层级避免被全屏层或子弹窗层级错乱遮挡，
    /// 并记录诊断日志。返回 true 表示写入成功，false 表示用户取消或失败。
    @discardableResult
    static func presentSavePanel(pngData: Data, source: String) -> Bool {
        let start = CFAbsoluteTimeGetCurrent()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = AutoSaveFilename.fileName(for: Date())
        if let path = UserDefaults.standard.string(forKey: lastSaveDirectoryKey) {
            panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        guard response == .OK, let url = panel.url else {
            ClipinLog.info(
                "save",
                "[\(source)] cancelled after \(ClipinLog.elapsedMs(since: start))ms (bytes=\(pngData.count))")
            return false
        }
        do {
            try pngData.write(to: url)
            UserDefaults.standard.set(
                url.deletingLastPathComponent().path,
                forKey: lastSaveDirectoryKey)
            ClipinLog.info(
                "save",
                "[\(source)] saved \(pngData.count)B in \(ClipinLog.elapsedMs(since: start))ms")
            return true
        } catch {
            ClipinLog.error("save", "[\(source)] write failed: \(error.localizedDescription)")
            presentAlert(
                title: "保存失败",
                message: "未能写入所选位置，请换个目录重试。")
            return false
        }
    }

    /// 自动保存一份 PNG；未开启返回 nil，开启但失败返回提示文案。
    /// 目录失效不影响已完成的复制。
    static func autoSave(_ pngData: Data, settings: Settings) -> String? {
        guard settings.autoSavePNG else { return nil }
        guard let path = settings.autoSaveDirectoryPath, !path.isEmpty else {
            return "自动保存已开启但未选择保存目录，请在设置中选择目录。"
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        let existing = Set(
            (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
        let fileName = AutoSaveFilename.uniqueFileName(for: Date(), existing: existing)
        do {
            try pngData.write(to: directory.appendingPathComponent(fileName))
            return nil
        } catch {
            return "保存目录不可用，请在设置中重新选择目录。"
        }
    }

    static func presentAlert(title: String, message: String) {
        ClipinDialogPanel.present(
            width: 360,
            tone: .warning,
            symbolName: "exclamationmark.circle",
            title: title,
            message: message,
            actions: [
                .init(title: "知道了", style: .primary),
            ])
    }
}
