import AppKit
import ClipinCore

/// 设置窗口：分组表单（浅灰底 + 白色卡片）。
/// 通用（开机启动）/ 快捷键（录制）/ 截图（自动保存）/ 剪切板 / 权限状态。
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    private var settings: Settings
    private let onChange: (Settings) -> Void
    private let onClearHistory: () -> Void
    private let onRecordingChange: (Bool) -> Void
    private let onClose: () -> Void

    private var launchAtLoginSwitch: NSSwitch!
    private var autoSaveSwitch: NSSwitch!
    private var autoSavePathLabel: NSTextField!
    private var historyLimitField: NSTextField!
    private var historyLimitStepper: NSStepper!
    private var autoPasteSwitch: NSSwitch!
    private var pauseRecordingSwitch: NSSwitch!
    private var recorders: [AppAction: HotkeyRecorderView] = [:]
    private var hotkeyHintLabel: NSTextField!
    private var screenRecordingStatusLabel: NSTextField!
    private var accessibilityStatusLabel: NSTextField!
    private var didClearInitialFocus = false
    private var isHotkeySuspended = false
    /// 用户尝试打开自动粘贴并跳转系统设置授权中：切回窗口时若已授权则自动打开开关。
    private var pendingAutoPasteAuthorization = false

    init(
        settings: Settings,
        onChange: @escaping (Settings) -> Void,
        onClearHistory: @escaping () -> Void,
        onRecordingChange: @escaping (Bool) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.settings = settings
        self.onChange = onChange
        self.onClearHistory = onClearHistory
        self.onRecordingChange = onRecordingChange
        self.onClose = onClose
        let window = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 610),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Clipin 设置"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        window.onMouseDownOutsideInteractive = { [weak self] targetView in
            self?.handleMouseDown(on: targetView)
        }
        buildContent()
        refreshControls()
        window.makeFirstResponder(nil)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        // 打开设置页时不自动聚焦到“历史保留条数”输入框。
        window?.makeFirstResponder(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        commitHistoryLimitField()
        endAllHotkeyRecordings()
        onClose()
    }

    /// 切到其他应用时自动结束快捷键录制并恢复全局热键，避免热键一直被挂起失效。
    func windowDidResignKey(_ notification: Notification) {
        commitHistoryLimitField()
        endAllHotkeyRecordings()
    }

    /// 点击空白处或非当前录制/输入控件时，退出快捷键录制并提交数字输入。
    private func handleMouseDown(on hitView: NSView?) {
        let clickedRecorder = recorders.values.first { recorder in
            guard let hitView else { return false }
            return hitView === recorder || hitView.isDescendant(of: recorder)
        }
        if clickedRecorder == nil {
            endAllHotkeyRecordings()
        }
        let clickedLimitControl: Bool = {
            guard let hitView else { return false }
            return hitView === historyLimitField
                || hitView.isDescendant(of: historyLimitField)
                || hitView === historyLimitStepper
                || hitView.isDescendant(of: historyLimitStepper)
        }()
        if !clickedLimitControl,
           let editor = window?.firstResponder as? NSTextView,
           editor.delegate as? NSTextField === historyLimitField {
            window?.makeFirstResponder(nil)
        }
    }

    private func endAllHotkeyRecordings(except excluded: HotkeyRecorderView? = nil) {
        for recorder in recorders.values where recorder !== excluded && recorder.isRecording {
            recorder.endRecording()
        }
        syncRecordingState()
    }

    private func syncRecordingState() {
        let anyRecording = recorders.values.contains(where: \.isRecording)
        guard anyRecording != isHotkeySuspended else { return }
        isHotkeySuspended = anyRecording
        onRecordingChange(anyRecording)
    }

    /// 从系统设置回来时刷新权限与开机启动的实际状态。
    func windowDidBecomeKey(_ notification: Notification) {
        if !didClearInitialFocus {
            didClearInitialFocus = true
            window?.makeFirstResponder(nil)
        }
        if pendingAutoPasteAuthorization && AutoPaste.isTrusted {
            pendingAutoPasteAuthorization = false
            settings.autoPaste = true
            autoPasteSwitch.state = .on
            applyChange()
        }
        refreshPermissionStatus()
        launchAtLoginSwitch.state = LaunchAtLogin.isEnabled ? .on : .off
    }

    // MARK: - 界面搭建

    private func buildContent() {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor =
            NSColor.windowBackgroundColor.cgColor

        launchAtLoginSwitch = makeSwitch(
            #selector(launchAtLoginChanged(_:)), label: "开机启动")
        autoSaveSwitch = makeSwitch(
            #selector(autoSaveChanged(_:)), label: "自动保存 PNG")
        autoPasteSwitch = makeSwitch(
            #selector(autoPasteChanged(_:)), label: "选中后自动粘贴")
        pauseRecordingSwitch = makeSwitch(
            #selector(pauseRecordingChanged(_:)), label: "暂停记录")

        autoSavePathLabel = makeValueLabel("未选择")
        let chooseDirectoryButton = NSButton(
            title: "选择…", target: self, action: #selector(chooseDirectory(_:)))
        chooseDirectoryButton.setAccessibilityLabel("选择自动保存目录")

        historyLimitField = NSTextField()
        historyLimitField.isEditable = true
        historyLimitField.isSelectable = true
        historyLimitField.isBezeled = true
        historyLimitField.bezelStyle = .roundedBezel
        historyLimitField.alignment = .right
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.allowsFloats = false
        formatter.minimum = NSNumber(value: Settings.historyLimitRange.lowerBound)
        formatter.maximum = NSNumber(value: Settings.historyLimitRange.upperBound)
        historyLimitField.formatter = formatter
        historyLimitField.delegate = self
        historyLimitField.target = self
        historyLimitField.action = #selector(historyLimitChanged(_:))
        historyLimitField.widthAnchor.constraint(equalToConstant: 64).isActive = true
        historyLimitField.setAccessibilityLabel("历史保留条数")

        historyLimitStepper = NSStepper()
        historyLimitStepper.minValue = Double(Settings.historyLimitRange.lowerBound)
        historyLimitStepper.maxValue = Double(Settings.historyLimitRange.upperBound)
        historyLimitStepper.increment = 10
        historyLimitStepper.valueWraps = false
        historyLimitStepper.target = self
        historyLimitStepper.action = #selector(historyLimitStepperChanged(_:))
        historyLimitStepper.setAccessibilityLabel("调整历史保留条数")

        hotkeyHintLabel = NSTextField(
            labelWithString: "点击组合录制新快捷键（F1–F12 可单按），Esc 取消，Delete 清空。")
        hotkeyHintLabel.font = .systemFont(ofSize: 11)
        hotkeyHintLabel.textColor = .secondaryLabelColor

        let clearHistoryButton = NSButton(
            title: "清空历史…", target: self, action: #selector(clearHistory(_:)))
        clearHistoryButton.setAccessibilityLabel("清空剪切板历史")

        screenRecordingStatusLabel = makeValueLabel("")
        accessibilityStatusLabel = makeValueLabel("")
        let screenSettingsButton = NSButton(
            title: "打开系统设置", target: self,
            action: #selector(openScreenRecordingSettings(_:)))
        let accessibilitySettingsButton = NSButton(
            title: "打开系统设置", target: self,
            action: #selector(openAccessibilitySettings(_:)))

        let checkUpdatesButton = NSButton(
            title: "检查更新…", target: self,
            action: #selector(checkUpdates(_:)))
        let versionLabel = makeValueLabel("v\(UpdateCheckService.currentVersion)")
        let openLogsButton = NSButton(
            title: "打开日志目录", target: self,
            action: #selector(openLogDirectory(_:)))

        let stack = NSStackView(views: [
            makeGroup(title: "通用", rows: [
                makeRow(title: "开机启动", accessory: launchAtLoginSwitch),
                makeRow(
                    title: "版本与更新",
                    accessory: makeHStack([versionLabel, checkUpdatesButton])),
                makeRow(title: "诊断日志", accessory: openLogsButton),
            ]),
            makeGroup(title: "快捷键", rows:
                AppAction.allCases.map { makeHotkeyRow(action: $0) }
                + [hotkeyHintLabel]),
            makeGroup(title: "截图", rows: [
                makeRow(title: "自动保存 PNG", accessory: autoSaveSwitch),
                makeRow(
                    title: "保存目录",
                    accessory: makeHStack([autoSavePathLabel, chooseDirectoryButton])),
            ]),
            makeGroup(title: "剪切板", rows: [
                makeRow(
                    title: "历史保留条数",
                    accessory: makeHStack([historyLimitField, historyLimitStepper])),
                makeRow(title: "选中后自动粘贴", accessory: autoPasteSwitch),
                makeRow(title: "暂停记录", accessory: pauseRecordingSwitch),
                makeRow(title: "清空全部历史", accessory: clearHistoryButton),
            ]),
            makeGroup(title: "权限", rows: [
                makeRow(
                    title: "屏幕录制（截图必需）",
                    accessory: makeHStack(
                        [screenRecordingStatusLabel, screenSettingsButton])),
                makeRow(
                    title: "辅助功能（自动粘贴）",
                    accessory: makeHStack(
                        [accessibilityStatusLabel, accessibilitySettingsButton])),
            ]),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let documentView = FlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)
        scrollView.documentView = documentView
        contentView.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: contentView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(
                equalTo: documentView.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(
                equalTo: documentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(
                equalTo: documentView.trailingAnchor, constant: -20),
        ])
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func makeHotkeyRow(action: AppAction) -> NSView {
        let recorder = HotkeyRecorderView(
            action: action, hotkey: settings.hotkeys[action])
        recorder.onRecordingChange = { [weak self, weak recorder] recording in
            guard let self else { return }
            if recording {
                self.endAllHotkeyRecordings(except: recorder)
            }
            self.syncRecordingState()
        }
        recorder.onKey = { [weak self] keyCode, modifiers, label in
            self?.handleRecordedKey(
                action: action, keyCode: keyCode,
                modifiers: modifiers, label: label) ?? true
        }
        recorders[action] = recorder

        let restoreButton = NSButton(
            title: "恢复默认", target: self,
            action: #selector(restoreDefaultHotkey(_:)))
        restoreButton.bezelStyle = .inline
        restoreButton.font = .systemFont(ofSize: 11)
        restoreButton.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
        restoreButton.setAccessibilityLabel("恢复\(action.displayName)默认快捷键")

        return makeRow(
            title: action.displayName,
            accessory: makeHStack([recorder, restoreButton]))
    }

    private func makeGroup(title: String, rows: [NSView]) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 11)
        titleLabel.textColor = .secondaryLabelColor

        let cardStack = NSStackView(views: rows)
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 0
        cardStack.translatesAutoresizingMaskIntoConstraints = false

        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        card.layer?.cornerRadius = 10
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor.separatorColor.cgColor
        card.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
            cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -4),
            cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
        ])
        for row in rows {
            row.widthAnchor.constraint(equalTo: cardStack.widthAnchor).isActive = true
        }

        let group = NSStackView(views: [titleLabel, card])
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 6
        card.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        return group
    }

    private func makeRow(title: String, accessory: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [label, spacer, accessory])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 7, left: 0, bottom: 7, right: 0)
        return row
    }

    private func makeHStack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func makeSwitch(_ action: Selector, label: String) -> NSSwitch {
        let toggle = NSSwitch()
        toggle.target = self
        toggle.action = action
        toggle.setAccessibilityLabel(label)
        return toggle
    }

    private func makeValueLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        return label
    }

    // MARK: - 状态同步

    private func refreshControls() {
        launchAtLoginSwitch.state = LaunchAtLogin.isEnabled ? .on : .off
        autoSaveSwitch.state = settings.autoSavePNG ? .on : .off
        autoSavePathLabel.stringValue = settings.autoSaveDirectoryPath ?? "未选择"
        historyLimitField.integerValue = settings.historyLimit
        historyLimitStepper.integerValue = settings.historyLimit
        autoPasteSwitch.state = settings.autoPaste ? .on : .off
        pauseRecordingSwitch.state = settings.pauseRecording ? .on : .off
        for (action, recorder) in recorders {
            recorder.update(hotkey: settings.hotkeys[action])
        }
        refreshPermissionStatus()
    }

    private func refreshPermissionStatus() {
        screenRecordingStatusLabel.stringValue =
            ScreenCapturePermission.isGranted ? "已授权" : "未授权"
        accessibilityStatusLabel.stringValue =
            AutoPaste.isTrusted ? "已授权" : "未授权"
    }

    private func applyChange() {
        settings = settings.normalized()
        onChange(settings)
    }

    // MARK: - 快捷键录制

    /// 返回 true 结束录制；冲突/无修饰键时提示并继续等待重试。
    private func handleRecordedKey(
        action: AppAction, keyCode: UInt32,
        modifiers: HotkeyModifiers, label: String
    ) -> Bool {
        let outcome = HotkeyRecording.evaluate(
            keyCode: keyCode, modifiers: modifiers, keyLabel: label,
            for: action, in: settings.hotkeys)
        switch outcome {
        case .cancelled:
            setHotkeyHint("已取消录制。")
            return true
        case .cleared:
            settings.hotkeys[action] = nil
            recorders[action]?.update(hotkey: nil)
            setHotkeyHint("\(action.displayName)快捷键已清空。")
            applyChange()
            return true
        case .ignored:
            return false
        case .rejectedNoModifier:
            setHotkeyHint("需要至少一个 ⌘ / ⌥ / ⌃ 修饰键，请重试，Esc 取消。")
            return false
        case .conflict(let owner):
            setHotkeyHint(
                "该组合已被「\(owner.displayName)」占用，未保存，请重试，Esc 取消。")
            return false
        case .accepted(let hotkey):
            settings.hotkeys[action] = hotkey
            recorders[action]?.update(hotkey: hotkey)
            setHotkeyHint("\(action.displayName)快捷键已设为 \(hotkey.displayString)。")
            applyChange()
            return true
        }
    }

    private func setHotkeyHint(_ text: String) {
        hotkeyHintLabel.stringValue = text
    }

    @objc private func restoreDefaultHotkey(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let action = AppAction(rawValue: raw) else { return }
        var bindings = settings.hotkeys
        bindings.restoreDefault(for: action)
        if let restored = bindings[action],
           let owner = settings.hotkeys.conflictingAction(
               for: restored, excluding: action) {
            setHotkeyHint(
                "默认组合已被「\(owner.displayName)」占用，未恢复。")
            return
        }
        settings.hotkeys = bindings
        recorders[action]?.update(hotkey: settings.hotkeys[action])
        setHotkeyHint("\(action.displayName)已恢复默认快捷键。")
        applyChange()
    }

    // MARK: - 控件动作

    @objc private func launchAtLoginChanged(_ sender: NSSwitch) {
        let enabled = sender.state == .on
        if let failure = LaunchAtLogin.setEnabled(enabled) {
            sender.state = LaunchAtLogin.isEnabled ? .on : .off
            ClipinDialogPanel.present(
                width: 360,
                tone: .warning,
                symbolName: "exclamationmark.triangle",
                title: enabled ? "开启开机启动失败" : "关闭开机启动失败",
                message: "\(failure)\n若 Clipin 不在「应用程序」文件夹中，请先移入后再试。",
                actions: [
                    .init(title: "知道了", style: .primary),
                ])
            return
        }
        settings.launchAtLogin = enabled
        applyChange()
    }

    @objc private func autoSaveChanged(_ sender: NSSwitch) {
        settings.autoSavePNG = sender.state == .on
        applyChange()
    }

    @objc private func chooseDirectory(_ sender: NSButton) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                self.settings.autoSaveDirectoryPath = url.path
                self.autoSavePathLabel.stringValue = url.path
                self.applyChange()
            }
        }
    }

    @objc private func historyLimitChanged(_ sender: NSTextField) {
        commitHistoryLimitField()
    }

    @objc private func historyLimitStepperChanged(_ sender: NSStepper) {
        settings.historyLimit = sender.integerValue
        applyChange()
        historyLimitField.integerValue = settings.historyLimit
        historyLimitStepper.integerValue = settings.historyLimit
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard obj.object as? NSTextField === historyLimitField else { return }
        commitHistoryLimitField()
    }

    private func commitHistoryLimitField() {
        let raw = historyLimitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Int(raw) {
            settings.historyLimit = value
            applyChange()
        }
        historyLimitField.integerValue = settings.historyLimit
        historyLimitStepper.integerValue = settings.historyLimit
    }

    /// 打开自动粘贴时检查辅助功能授权：未授权弹窗说明并引导系统设置，
    /// 授权成功开关才生效，未授权保持关闭；切回窗口后若已完成授权自动开启。
    @objc private func autoPasteChanged(_ sender: NSSwitch) {
        if sender.state == .on, !AutoPaste.requestAuthorizationIfNeeded() {
            pendingAutoPasteAuthorization = true
            sender.state = .off
            settings.autoPaste = false
            applyChange()
            refreshPermissionStatus()
            return
        }
        pendingAutoPasteAuthorization = false
        settings.autoPaste = sender.state == .on
        applyChange()
        refreshPermissionStatus()
    }

    @objc private func checkUpdates(_ sender: NSButton) {
        UpdateCheckService.checkForUpdates()
    }

    @objc private func openLogDirectory(_ sender: NSButton) {
        ClipinLog.openLogDirectory()
    }

    @objc private func pauseRecordingChanged(_ sender: NSSwitch) {
        settings.pauseRecording = sender.state == .on
        applyChange()
    }

    @objc private func clearHistory(_ sender: NSButton) {
        ClipinDialogPanel.present(
            tag: "history.clear",
            width: 360,
            tone: .danger,
            symbolName: "trash",
            title: "清空全部剪切板历史？",
            message: "所有文字与图片记录将被永久删除，此操作不可撤销。",
            actions: [
                .init(title: "取消", style: .secondary),
                .init(title: "清空历史", style: .danger) { [weak self] in
                    self?.onClearHistory()
                },
            ])
    }

    @objc private func openScreenRecordingSettings(_ sender: NSButton) {
        ScreenCapturePermission.openSettings()
    }

    @objc private func openAccessibilitySettings(_ sender: NSButton) {
        AutoPaste.openAccessibilitySettings()
    }
}

/// 顶对齐滚动容器：避免内容短于窗口高度时在顶部出现大片空白。
private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// 拦截左键点击空白区域，通知设置控制器退出快捷键录制或提交失焦输入。
private final class SettingsWindow: NSWindow {
    var onMouseDownOutsideInteractive: ((NSView?) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let hit = contentView?.hitTest(event.locationInWindow)
            onMouseDownOutsideInteractive?(hit)
        }
        super.sendEvent(event)
    }
}
