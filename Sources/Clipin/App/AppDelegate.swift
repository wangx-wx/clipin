import AppKit
import ClipinCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = SettingsStore()
    private var settings = Settings()
    private var statusItemController: StatusItemController?
    private var hotkeyManager: HotkeyManager?
    private var settingsWindowController: SettingsWindowController?
    private var historyService: ClipboardHistoryService?
    private var historyPanelController: HistoryPanelController?
    private var quickCaptureService: QuickCaptureService?
    private var customCaptureService: CustomCaptureService?
    private var welcomeWindowController: WelcomeWindowController?
    private let pinManager = PinManager()
    /// 贴图右键编辑的编辑器（按需创建、关闭释放）。
    private var pinEditor: EditorController?
    /// 打开面板前的应用，自动粘贴时切回。
    private var previousApp: NSRunningApplication?
    private var stressTestRunner: StressTestRunner?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let stressConfig = StressTestConfig.parse(arguments: CommandLine.arguments) {
            let auditMode = CommandLine.arguments.contains("--audit")
            let runner = StressTestRunner(config: stressConfig, auditMode: auditMode)
            stressTestRunner = runner
            runner.run()
            return
        }
        settings = settingsStore.load()
        let screensDesc = NSScreen.screens.map {
            "\(Int($0.frame.width))x\(Int($0.frame.height))@\(Int($0.backingScaleFactor))x"
        }.joined(separator: ",")
        ClipinLog.info(
            "app",
            "launch v\(UpdateCheckService.currentVersion), "
                + "os=\(ProcessInfo.processInfo.operatingSystemVersionString), "
                + "screens=[\(screensDesc)]")

        let statusItemController = StatusItemController { [weak self] action in
            self?.handle(action)
        } openSettings: { [weak self] in
            self?.openSettings()
        } onPinMenuAction: { [weak self] action in
            self?.pinManager.handleMenuAction(action)
        }
        pinManager.onChange = { [weak self] in
            guard let self else { return }
            statusItemController.rebuildMenu(
                settings: settings, pins: pinManager.pins)
        }
        pinManager.onEditRequest = { [weak self] id, data, frame in
            self?.openPinEditor(id: id, pngData: data, frame: frame)
        }
        statusItemController.rebuildMenu(settings: settings)
        self.statusItemController = statusItemController

        let hotkeyManager = HotkeyManager { [weak self] action in
            self?.handle(action)
        }
        self.hotkeyManager = hotkeyManager
        registerHotkeys()

        let historyService = ClipboardHistoryService(settings: settings)
        self.historyService = historyService
        historyService.start()

        quickCaptureService = QuickCaptureService(
            settingsProvider: { [weak self] in
                self?.settings ?? Settings()
            },
            onCapture: { [weak self] frame, pngData in
                self?.pinManager.noteCapture(frame: frame, pngData: pngData)
            })
        customCaptureService = CustomCaptureService(
            settingsProvider: { [weak self] in
                self?.settings ?? Settings()
            },
            onCopyCapture: { [weak self] frame, pngData in
                self?.pinManager.noteCapture(frame: frame, pngData: pngData)
            },
            onPin: { [weak self] data, selection in
                self?.pinManager.pin(pngData: data, preferredFrame: selection)
            },
            onPreferencesChange: { [weak self] preferences in
                guard let self else { return }
                settings.editor = preferences
                settingsStore.save(settings)
            })

        if WelcomeWindowController.shouldShow() {
            let welcome = WelcomeWindowController { [weak self] in
                self?.welcomeWindowController = nil
            }
            welcomeWindowController = welcome
            welcome.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 贴图不做重启恢复：退出即释放，不落盘。
        pinManager.closeAll()
        hotkeyManager?.shutdown()
        historyService?.stop()
    }

    // MARK: - 动作分发

    private func handle(_ action: AppAction) {
        switch action {
        case .clipboardHistory:
            toggleHistoryPanel()
        case .quickCapture:
            quickCaptureService?.start()
        case .customCapture:
            customCaptureService?.start()
        case .pin:
            let pinned = pinManager.pinFromPasteboard { [weak self] pinnedKeys in
                guard let historyService = self?.historyService else { return nil }
                for item in historyService.history.items where item.kind == .image {
                    guard let hash = item.imageHash else { continue }
                    let key = "img:\(hash)"
                    guard !pinnedKeys.contains(key),
                          let data = historyService.imageData(for: item) else { continue }
                    return (data, key)
                }
                return nil
            }
            if !pinned {
                PNGExport.presentAlert(
                    title: "剪切板里没有可贴出的内容",
                    message: "先复制图片或文本，再按贴图快捷键把它钉到屏幕上。")
            }
        }
    }

    // MARK: - 剪切板历史面板（按需创建、关闭释放）

    private func toggleHistoryPanel() {
        if historyPanelController != nil {
            historyPanelController?.close()
            return
        }
        guard let historyService else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        let controller = HistoryPanelController(
            service: historyService,
            settings: settings,
            onChoose: { [weak self] item in
                self?.chooseHistoryItem(item)
            },
            onPin: { [weak self] item in
                self?.pinHistoryItem(item)
            },
            onSettingsChange: { [weak self] updated in
                self?.applySettings(updated)
            },
            openSettings: { [weak self] in
                self?.openSettings()
            },
            onClose: { [weak self] in
                self?.historyPanelController = nil
            }
        )
        historyPanelController = controller
        controller.show()
    }

    private func pinHistoryItem(_ item: HistoryItem) {
        guard let historyService else { return }
        historyPanelController?.close()
        if let hash = item.imageHash, let data = historyService.imageData(for: item) {
            pinManager.pin(pngData: data, contentKey: "img:\(hash)")
        } else if let text = item.text, !text.isEmpty {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "txt:\(ContentHash.sha256Hex(Data(trimmed.utf8)))"
            pinManager.pin(text: text, contentKey: key)
        }
        previousApp?.activate()
    }

    private var didPromptAutoPastePermission = false

    private func chooseHistoryItem(_ item: HistoryItem) {
        guard let historyService, historyService.copyToPasteboard(item) else { return }
        historyPanelController?.close()
        guard settings.autoPaste else {
            previousApp?.activate()
            return
        }
        if !AutoPaste.isTrusted {
            if !didPromptAutoPastePermission {
                didPromptAutoPastePermission = true
                if !AutoPaste.requestAuthorizationIfNeeded() {
                    previousApp?.activate()
                    return
                }
            } else {
                previousApp?.activate()
                return
            }
        }
        previousApp?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            AutoPaste.simulatePaste()
        }
    }

    // MARK: - 贴图右键编辑（标注）

    /// 在贴图原位打开标注编辑器：底图为贴图原图，选区锁定为贴图 frame。
    /// 完成/贴图按钮回贴原贴图，复制只复制，取消不改原图。
    private func openPinEditor(id: UUID, pngData: Data, frame: CGRect) {
        guard pinEditor == nil,
              let rep = NSBitmapImageRep(data: pngData),
              let cgImage = rep.cgImage else {
            pinManager.finishEdit(id: id, pngData: nil)
            return
        }
        let screen = NSScreen.screens.first {
            $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
        } ?? NSScreen.main
        guard let screen else {
            pinManager.finishEdit(id: id, pngData: nil)
            return
        }
        let editor = EditorController(
            screen: screen,
            selection: frame,
            frozenCGImage: cgImage,
            preferences: settings.editor,
            onCopy: { [weak self] data, _ in
                self?.pinEditor = nil
                PNGExport.copyToPasteboard(data)
                self?.pinManager.finishEdit(id: id, pngData: nil)
            },
            onPin: { [weak self] data, _ in
                self?.pinEditor = nil
                self?.pinManager.finishEdit(id: id, pngData: data)
            },
            onSave: { [weak self] data in
                self?.pinEditor = nil
                PNGExport.presentSavePanel(pngData: data, source: "pin-edit")
                self?.pinManager.finishEdit(id: id, pngData: nil)
            },
            onCancel: { [weak self] in
                self?.pinEditor = nil
                self?.pinManager.finishEdit(id: id, pngData: nil)
            },
            onPreferencesChange: { [weak self] preferences in
                guard let self else { return }
                settings.editor = preferences
                settingsStore.save(settings)
            },
            baseFrame: frame,
            lockSelection: true,
            exportScale: CGFloat(cgImage.width) / max(frame.width, 1))
        pinEditor = editor
        editor.show()
    }

    /// 设置统一入口：持久化 + 菜单/快捷键/历史服务同步。
    private func applySettings(_ updated: Settings) {
        settings = updated
        settingsStore.save(updated)
        statusItemController?.rebuildMenu(settings: updated, pins: pinManager.pins)
        registerHotkeys()
        historyService?.applySettings(updated)
    }

    // MARK: - 快捷键

    private func registerHotkeys() {
        guard let hotkeyManager else { return }
        let failures = hotkeyManager.register(bindings: settings.hotkeys)
        for (action, status) in failures {
            ClipinLog.error("hotkey", "register failed action=\(action.rawValue) status=\(status)")
            NSLog("[Clipin] hotkey registration failed for %@: OSStatus %d",
                  action.rawValue, status)
        }
    }

    // MARK: - 设置窗口（按需创建、关闭释放）

    private func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                settings: settings,
                onChange: { [weak self] updated in
                    self?.applySettings(updated)
                },
                onClearHistory: { [weak self] in
                    self?.historyService?.clearAll()
                },
                onRecordingChange: { [weak self] recording in
                    guard let self else { return }
                    if recording {
                        hotkeyManager?.suspend()
                    } else {
                        registerHotkeys()
                    }
                },
                onClose: { [weak self] in
                    self?.settingsWindowController = nil
                }
            )
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
    }
}
