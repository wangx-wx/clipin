import AppKit
import ClipinCore

/// 截图 PNG 出口：复制到剪切板（M1 历史自动记录）与自动保存。
/// 快速截图与自定义编辑器共用。
@MainActor
enum PNGExport {
    static func copyToPasteboard(_ pngData: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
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
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
