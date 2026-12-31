import AppKit
import UniformTypeIdentifiers
import ClipinCore

/// 自定义截图：框选松开进入编辑器（冻结帧底图），
/// 完成复制/保存，取消不产生文件；同一次编辑自动保存只存一份。
@MainActor
final class CustomCaptureService {
    private let settingsProvider: () -> Settings
    private let onCopyCapture: (CGRect, Data) -> Void
    private let onPin: (Data, CGRect) -> Void
    private let onPreferencesChange: (EditorPreferences) -> Void
    private var overlay: CaptureOverlayController?
    private var editor: EditorController?
    private var capturing = false
    /// 本次编辑是否已自动保存，保证只存一份。
    private var autoSavedThisSession = false

    init(
        settingsProvider: @escaping () -> Settings,
        onCopyCapture: @escaping (CGRect, Data) -> Void = { _, _ in },
        onPin: @escaping (Data, CGRect) -> Void,
        onPreferencesChange: @escaping (EditorPreferences) -> Void
    ) {
        self.settingsProvider = settingsProvider
        self.onCopyCapture = onCopyCapture
        self.onPin = onPin
        self.onPreferencesChange = onPreferencesChange
    }

    func start() {
        guard overlay == nil, editor == nil, !capturing else { return }
        guard ScreenCapturePermission.isGranted else {
            ScreenCapturePermission.requestAndGuide()
            return
        }
        // 直接框选：覆盖层立刻出现，不预截快照；松开才截整屏进编辑器。
        let overlay = CaptureOverlayController(
            keepOpenOnFinish: true,
            detectWindows: true,
            onFinish: { [weak self] selection, screen in
                self?.captureAndOpenEditor(selection: selection, screen: screen)
            },
            onCancel: { [weak self] in
                self?.overlay = nil
            })
        self.overlay = overlay
        overlay.show()
    }

    /// 松开后截整屏作编辑器底图（排除 Clipin 自身窗口，覆盖层不入图），
    /// 编辑器显示后再关覆盖层。
    private func captureAndOpenEditor(selection: CGRect, screen: NSScreen) {
        autoSavedThisSession = false
        capturing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { capturing = false }
            guard let frozen = try? await QuickCaptureService.captureImage(
                selection: screen.frame, screen: screen) else {
                overlay?.close()
                overlay = nil
                PNGExport.presentAlert(
                    title: "截图失败",
                    message: "未能完成截图，请确认屏幕录制权限后重试。")
                return
            }
            let reusedWindow = overlay?.detachWindow(for: screen)
            overlay = nil
            let editor = EditorController(
                screen: screen,
                selection: selection,
                frozenCGImage: frozen,
                preferences: settingsProvider().editor,
                onCopy: { [weak self] data, selection in
                    self?.editor = nil
                    self?.onCopyCapture(selection, data)
                    PNGExport.copyToPasteboard(data)
                    self?.autoSaveOnce(data)
                },
                onPin: { [weak self] data, selection in
                    self?.editor = nil
                    self?.onPin(data, selection)
                    self?.autoSaveOnce(data)
                },
                onSaveRequest: { [weak self] data, completion in
                    self?.presentSavePanel(data: data, completion: completion)
                },
                onCancel: { [weak self] in
                    self?.editor = nil
                },
                onPreferencesChange: { [weak self] preferences in
                    self?.onPreferencesChange(preferences)
                },
                reusedWindow: reusedWindow)
            self.editor = editor
            editor.show()
        }
    }

    /// 手动保存：系统保存面板自选目录；取消则留在编辑器。
    private func presentSavePanel(data: Data, completion: @escaping (Bool) -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = AutoSaveFilename.fileName(for: Date())
        panel.level = NSWindow.Level(
            rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else {
            completion(false)
            return
        }
        do {
            try data.write(to: url)
            completion(true)
            editor = nil
            autoSaveOnce(data)
        } catch {
            PNGExport.presentAlert(
                title: "保存失败",
                message: "未能写入所选位置，请换个目录重试。")
            completion(false)
        }
    }

    private func autoSaveOnce(_ data: Data) {
        guard !autoSavedThisSession else { return }
        autoSavedThisSession = true
        if let message = PNGExport.autoSave(data, settings: settingsProvider()) {
            PNGExport.presentAlert(title: "已完成，未自动保存", message: message)
        }
    }
}
