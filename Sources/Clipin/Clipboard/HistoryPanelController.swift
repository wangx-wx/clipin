import AppKit
import ClipinCore

/// 可成为 key window 的无边框面板（搜索框需要键盘焦点）。
final class HistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 剪切板历史面板：360×480、圆角 12、材质背景、屏幕居中偏上。
/// 按需创建、关闭释放；失焦或 Esc 关闭。
@MainActor
final class HistoryPanelController: NSObject, NSWindowDelegate,
    NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {

    private let service: ClipboardHistoryService
    private var settings: Settings
    private let onChoose: (HistoryItem) -> Void
    private let onPin: (HistoryItem) -> Void
    private let onSettingsChange: (Settings) -> Void
    private let openSettings: () -> Void
    private let onClose: () -> Void

    private var panel: HistoryPanel!
    private var searchField: NSSearchField!
    private var tableView: NSTableView!
    private var emptyLabel: NSTextField!
    private var pauseSwitch: NSSwitch!
    private var displayedItems: [HistoryItem] = []
    private var searchWorkItem: DispatchWorkItem?

    init(
        service: ClipboardHistoryService,
        settings: Settings,
        onChoose: @escaping (HistoryItem) -> Void,
        onPin: @escaping (HistoryItem) -> Void,
        onSettingsChange: @escaping (Settings) -> Void,
        openSettings: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.service = service
        self.settings = settings
        self.onChoose = onChoose
        self.onPin = onPin
        self.onSettingsChange = onSettingsChange
        self.openSettings = openSettings
        self.onClose = onClose
        super.init()
        buildPanel()
    }

    func show() {
        reload(query: "")
        searchField.stringValue = ""
        positionPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        if !displayedItems.isEmpty {
            tableView.selectRowIndexes([0], byExtendingSelection: false)
        }
    }

    private var didNotifyClose = false

    func close() {
        panel.orderOut(nil)
        // orderOut 不触发 windowWillClose，在此统一通知释放控制器（只通知一次）。
        guard !didNotifyClose else { return }
        didNotifyClose = true
        onClose()
    }

    // MARK: - 面板搭建

    private func buildPanel() {
        panel = HistoryPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 480),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let effectView = NSVisualEffectView()
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        panel.contentView = effectView

        searchField = NSSearchField()
        searchField.placeholderString = "搜索剪切板历史"
        searchField.delegate = self
        searchField.focusRingType = .none
        searchField.setAccessibilityLabel("搜索剪切板历史")

        tableView = NSTableView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.width = 360
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 52
        tableView.dataSource = self
        tableView.delegate = self
        tableView.selectionHighlightStyle = .none
        tableView.backgroundColor = .clear
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.target = self
        tableView.setAccessibilityLabel("剪切板历史列表")

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true

        emptyLabel = NSTextField(labelWithString: "暂无剪切板历史，复制文字或图片后会出现在这里")
        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center

        let footer = buildFooter()

        let stack = NSStackView(views: [searchField, scrollView, footer])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 10, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(stack)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: effectView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 30),
            emptyLabel.centerXAnchor.constraint(equalTo: effectView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: effectView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: effectView.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: effectView.trailingAnchor, constant: -24),
        ])
    }

    private func buildFooter() -> NSView {
        let pauseLabel = NSTextField(labelWithString: "暂停记录")
        pauseLabel.font = .systemFont(ofSize: 12)
        pauseLabel.textColor = .secondaryLabelColor

        pauseSwitch = NSSwitch()
        pauseSwitch.controlSize = .small
        pauseSwitch.state = settings.pauseRecording ? .on : .off
        pauseSwitch.target = self
        pauseSwitch.action = #selector(pauseToggled)
        pauseSwitch.setAccessibilityLabel("暂停记录")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let clearButton = makeFooterButton("清空", #selector(clearClicked))
        let settingsButton = makeFooterButton("设置", #selector(settingsClicked))

        let footer = NSStackView(views: [
            pauseLabel, pauseSwitch, spacer, clearButton, settingsButton,
        ])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        return footer
    }

    private func makeFooterButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.isBordered = false
        button.font = .systemFont(ofSize: 12)
        button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityLabel(title)
        return button
    }

    /// 屏幕居中偏上（Spotlight 式）：水平居中，中心略高于屏幕中心。
    private func positionPanel() {
        guard let screen = NSScreen.main else { panel.center(); return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + visible.height * 0.08)
        panel.setFrameOrigin(origin)
    }

    // MARK: - 数据

    private func reload(query: String) {
        displayedItems = service.search(query)
        tableView.reloadData()
        emptyLabel.isHidden = !displayedItems.isEmpty
        emptyLabel.stringValue = query.isEmpty
            ? "暂无剪切板历史，复制文字或图片后会出现在这里"
            : "没有匹配的历史"
    }

    private var selectedItem: HistoryItem? {
        let row = tableView.selectedRow
        guard displayedItems.indices.contains(row) else { return nil }
        return displayedItems[row]
    }

    private func moveSelection(by delta: Int) {
        guard !displayedItems.isEmpty else { return }
        let current = max(0, tableView.selectedRow)
        let next = min(max(0, current + delta), displayedItems.count - 1)
        tableView.selectRowIndexes([next], byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
    }

    private func deleteSelected() {
        guard let item = selectedItem else { return }
        let row = tableView.selectedRow
        service.remove(id: item.id)
        reload(query: searchField.stringValue)
        if !displayedItems.isEmpty {
            let next = min(row, displayedItems.count - 1)
            tableView.selectRowIndexes([next], byExtendingSelection: false)
        }
    }

    // MARK: - 动作

    @objc private func tableDoubleClicked() {
        guard let item = selectedItem else { return }
        onChoose(item)
    }

    @objc private func pauseToggled() {
        settings.pauseRecording = pauseSwitch.state == .on
        onSettingsChange(settings)
    }

    @objc private func clearClicked() {
        let alert = NSAlert()
        alert.messageText = "清空全部剪切板历史？"
        alert.informativeText = "所有文字与图片记录将被删除，此操作不可撤销。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        service.clearAll()
        reload(query: searchField.stringValue)
    }

    @objc private func settingsClicked() {
        close()
        openSettings()
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    func windowWillClose(_ notification: Notification) {
        close()
    }

    // MARK: - 搜索（防抖约 80ms）

    func controlTextDidChange(_ notification: Notification) {
        searchWorkItem?.cancel()
        let query = searchField.stringValue
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reload(query: query)
                if !self.displayedItems.isEmpty {
                    self.tableView.selectRowIndexes([0], byExtendingSelection: false)
                }
            }
        }
        searchWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: workItem)
    }

    /// 键盘流：上下选、回车复制、⌘⌫ 删除、Esc 关闭。
    func control(
        _ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector
    ) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if let item = selectedItem { onChoose(item) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                deleteSelected()
                return true
            }
            return false
        default:
            return false
        }
    }

    // MARK: - NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int {
        displayedItems.count
    }

    func tableView(
        _ tableView: NSTableView, rowViewForRow row: Int
    ) -> NSTableRowView? {
        HistoryRowView()
    }

    func tableView(
        _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
    ) -> NSView? {
        let cell = tableView.makeView(
            withIdentifier: HistoryCellView.reuseIdentifier, owner: self
        ) as? HistoryCellView ?? HistoryCellView()
        cell.identifier = HistoryCellView.reuseIdentifier
        let item = displayedItems[row]
        cell.configure(item: item, thumbnailURL: service.thumbnailURL(for: item))
        cell.onCopy = { [weak self] in self?.onChoose(item) }
        cell.onDelete = { [weak self] in
            guard let self else { return }
            self.service.remove(id: item.id)
            self.reload(query: self.searchField.stringValue)
        }
        cell.onPin = { [weak self] in
            self?.onPin(item)
        }
        return cell
    }
}
