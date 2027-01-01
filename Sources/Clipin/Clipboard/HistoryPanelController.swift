import AppKit
import Darwin
import ClipinCore

/// 可成为 key window 且在窗口级统一接管键盘流的无边框面板：
/// 无论焦点在搜索框还是列表，↑/↓/Enter/Esc/⌘⌫ 均始终生效（中文 IME 组字期间除外）。
final class HistoryPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyEvent?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}

/// 剪切板历史面板（方案 B · 双栏实时预览）：默认 840×580（左侧 268pt + 右侧大预览区）、圆角 14、轻量底板。
/// 顶部通栏搜索 + 左列表右实时预览 + 底部键盘提示栏；按需创建、关闭彻底释放。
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
    var windowForTesting: NSPanel { panel }
    private var searchField: NSSearchField!
    private var countBadge: NSTextField!
    private var tableView: NSTableView!
    private var previewPane: HistoryPreviewPaneView!
    private var emptyLabel: NSTextField!
    private var pauseButton: NSButton!

    private var displayedItems: [HistoryItem] = []
    private var searchWorkItem: DispatchWorkItem?
    private let thumbnailCache = NSCache<NSString, NSImage>()
    private let previewCache = NSCache<NSString, NSImage>()
    private var isPresentingAlert = false
    private var didNotifyClose = false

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
        thumbnailCache.countLimit = 24
        thumbnailCache.totalCostLimit = 4 * 1024 * 1024
        previewCache.countLimit = 3
        previewCache.totalCostLimit = 8 * 1024 * 1024
        buildPanel()
    }

    func show() {
        let start = CFAbsoluteTimeGetCurrent()
        searchField.stringValue = ""
        reload(query: "")
        positionPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        selectRow(0)
        ClipinLog.info(
            "history",
            "panel shown in \(ClipinLog.elapsedMs(since: start))ms (items=\(displayedItems.count))")
    }

    func close() {
        searchWorkItem?.cancel()
        searchWorkItem = nil
        panel.onKeyEvent = nil
        panel.delegate = nil
        panel.orderOut(nil)
        tableView?.dataSource = nil
        tableView?.delegate = nil
        searchField?.delegate = nil
        previewPane?.onPrimaryAction = nil
        previewPane?.onPin = nil
        previewPane?.onDelete = nil
        previewPane?.clearPreview()
        displayedItems.removeAll()
        thumbnailCache.removeAllObjects()
        previewCache.removeAllObjects()
        panel.contentView = nil
        guard !didNotifyClose else { return }
        didNotifyClose = true
        DispatchQueue.main.async {
            malloc_zone_pressure_relief(nil, 0)
        }
        onClose()
    }

    // MARK: - 面板搭建

    private func buildPanel() {
        panel = HistoryPanel(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 580),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onKeyEvent = { [weak self] event in
            self?.handleKeyEvent(event) ?? false
        }

        panel.minSize = NSSize(width: 840, height: 580)
        panel.maxSize = NSSize(width: 840, height: 580)
        let surface = HistoryPanelSurfaceView(frame: panel.contentRect(forFrameRect: panel.frame))
        panel.contentView = surface

        let searchBar = buildSearchBar()
        let topSep = makeSeparator(horizontal: true)
        let splitBody = buildSplitBody()
        let bottomSep = makeSeparator(horizontal: true)
        let footer = buildFooter()

        surface.addSubview(searchBar)
        surface.addSubview(topSep)
        surface.addSubview(splitBody)
        surface.addSubview(bottomSep)
        surface.addSubview(footer)

        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: surface.topAnchor),
            searchBar.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            searchBar.trailingAnchor.constraint(equalTo: surface.trailingAnchor),

            topSep.topAnchor.constraint(equalTo: searchBar.bottomAnchor),
            topSep.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: surface.trailingAnchor),

            footer.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: surface.trailingAnchor),

            bottomSep.bottomAnchor.constraint(equalTo: footer.topAnchor),
            bottomSep.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            bottomSep.trailingAnchor.constraint(equalTo: surface.trailingAnchor),

            splitBody.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            splitBody.bottomAnchor.constraint(equalTo: bottomSep.topAnchor),
            splitBody.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            splitBody.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
        ])
    }

    private func buildSearchBar() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.heightAnchor.constraint(equalToConstant: 46).isActive = true

        let icon = NSImageView(image: NSImage(
            systemSymbolName: "magnifyingglass", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        // 使用 NSSearchField 语义避免系统将其识别为表单输入而拉起 AutoFill (Clipin) XPC 进程。
        searchField = NSSearchField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 15)
        searchField.placeholderString = "搜索剪切板历史…"
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.allowsEditingTextAttributes = false
        if let cell = searchField.cell as? NSSearchFieldCell {
            cell.searchButtonCell = nil
            cell.cancelButtonCell = nil
        }
        searchField.delegate = self
        searchField.setAccessibilityLabel("搜索剪切板历史")
        searchField.translatesAutoresizingMaskIntoConstraints = false

        countBadge = NSTextField(labelWithString: "")
        countBadge.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        countBadge.textColor = .secondaryLabelColor
        countBadge.alignment = .right
        countBadge.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(icon)
        container.addSubview(searchField)
        container.addSubview(countBadge)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            searchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: countBadge.leadingAnchor, constant: -10),
            searchField.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            countBadge.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            countBadge.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }

    private func buildSplitBody() -> NSView {
        let body = NSView()
        body.translatesAutoresizingMaskIntoConstraints = false

        tableView = NSTableView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.width = 268
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 48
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
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel = NSTextField(labelWithString: "暂无剪切板历史")
        emptyLabel.font = .systemFont(ofSize: 12.5)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let divider = makeSeparator(horizontal: false)

        previewPane = HistoryPreviewPaneView(frame: .zero)
        previewPane.translatesAutoresizingMaskIntoConstraints = false
        previewPane.onPrimaryAction = { [weak self] in
            if let item = self?.selectedItem { self?.onChoose(item) }
        }
        previewPane.onPin = { [weak self] in
            if let item = self?.selectedItem { self?.onPin(item) }
        }
        previewPane.onDelete = { [weak self] in
            self?.deleteSelected()
        }

        body.addSubview(scrollView)
        body.addSubview(emptyLabel)
        body.addSubview(divider)
        body.addSubview(previewPane)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: body.topAnchor, constant: 6),
            scrollView.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -6),
            scrollView.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            scrollView.widthAnchor.constraint(equalToConstant: 268),
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            divider.leadingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            divider.topAnchor.constraint(equalTo: body.topAnchor),
            divider.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            previewPane.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            previewPane.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            previewPane.topAnchor.constraint(equalTo: body.topAnchor),
            previewPane.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
        return body
    }

    private func buildFooter() -> NSView {
        let hints = NSTextField(labelWithString: "↑↓ 切换   ↵ 确认   ⌘⌫ 删除   Esc 关闭")
        hints.font = .systemFont(ofSize: 11.5)
        hints.textColor = .tertiaryLabelColor

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        pauseButton = makeFooterButton(
            settings.pauseRecording ? "已暂停" : "暂停记录",
            #selector(pauseToggled))
        if settings.pauseRecording {
            pauseButton.contentTintColor = Theme.accent
        }
        let clearButton = makeFooterButton("清空", #selector(clearClicked))
        let settingsButton = makeFooterButton("设置", #selector(settingsClicked))

        let footer = NSStackView(views: [
            hints, spacer, pauseButton, clearButton, settingsButton,
        ])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 10
        footer.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return footer
    }

    private func makeFooterButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.isBordered = false
        button.font = .systemFont(ofSize: 11.5, weight: .medium)
        button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityLabel(title)
        return button
    }

    private func makeSeparator(horizontal: Bool) -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        if horizontal {
            box.heightAnchor.constraint(equalToConstant: 1).isActive = true
        } else {
            box.widthAnchor.constraint(equalToConstant: 1).isActive = true
        }
        return box
    }

    /// 屏幕居中偏上（Spotlight 式）：按屏幕可见区计算 840×580（小屏自动收缩），水平居中且不越界。
    private func positionPanel() {
        guard let screen = NSScreen.main else { panel.center(); return }
        let visible = screen.visibleFrame
        let target = HistoryPanelLogic.panelSize(
            visibleWidth: Double(visible.width),
            visibleHeight: Double(visible.height))
        let size = NSSize(width: target.width, height: target.height)
        panel.minSize = size
        panel.maxSize = size
        let idealX = visible.midX - size.width / 2
        let idealY = visible.midY - size.height / 2 + visible.height * 0.06
        let clampedX = min(max(idealX, visible.minX + 12), visible.maxX - size.width - 12)
        let clampedY = min(max(idealY, visible.minY + 12), visible.maxY - size.height - 12)
        panel.setFrame(NSRect(origin: NSPoint(x: clampedX, y: clampedY), size: size), display: false)
        panel.invalidateShadow()
    }

    // MARK: - 键盘流（窗口级统一拦截，永不因焦点切换失灵）

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        // 中文等输入法正在组字/选词时，不抢走回车和方向键。
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() {
            return false
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 126: // Up
            moveSelection(by: -1)
            return true
        case 125: // Down
            moveSelection(by: 1)
            return true
        case 36, 76: // Return / Keypad Enter
            if let item = selectedItem {
                onChoose(item)
            }
            return true
        case 53: // Escape
            close()
            return true
        case 51 where modifiers.contains(.command): // ⌘⌫
            deleteSelected()
            return true
        default:
            // 若焦点在列表或按钮上、用户直接输入普通字符，自动把焦点交回搜索框。
            if modifiers.isDisjoint(with: [.command, .control, .option]),
               !(panel.firstResponder is NSTextView),
               let chars = event.characters,
               chars.unicodeScalars.contains(where: { !CharacterSet.controlCharacters.contains($0) }) {
                panel.makeFirstResponder(searchField)
            }
            return false
        }
    }

    // MARK: - 数据与预览

    private func reload(query: String) {
        displayedItems = service.search(query)
        tableView.reloadData()
        emptyLabel.isHidden = !displayedItems.isEmpty
        emptyLabel.stringValue = query.isEmpty ? "暂无剪切板历史" : "没有匹配的历史"
        countBadge.stringValue = settings.pauseRecording
            ? "已暂停"
            : "\(displayedItems.count) 条"
        if displayedItems.isEmpty {
            previewPane.show(item: nil, previewImage: nil, autoPaste: settings.autoPaste)
        }
    }

    private var selectedItem: HistoryItem? {
        let row = tableView.selectedRow
        guard displayedItems.indices.contains(row) else { return nil }
        return displayedItems[row]
    }

    private func selectRow(_ row: Int) {
        guard displayedItems.indices.contains(row) else {
            previewPane.show(item: nil, previewImage: nil, autoPaste: settings.autoPaste)
            return
        }
        tableView.selectRowIndexes([row], byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        refreshPreview()
    }

    private func moveSelection(by delta: Int) {
        guard let next = HistoryPanelLogic.nextSelectionIndex(
            current: tableView.selectedRow,
            count: displayedItems.count,
            delta: delta
        ) else { return }
        selectRow(next)
    }

    /// 供内置压测模式驱动列表翻页。
    func driveNavigation(delta: Int) {
        moveSelection(by: delta)
    }

    /// 供内置压测模式驱动同步搜索过滤。
    func driveSearch(_ query: String) {
        searchField.stringValue = query
        reload(query: query)
        if !displayedItems.isEmpty {
            selectRow(0)
        }
    }

    private func refreshPreview() {
        guard let item = selectedItem else {
            previewPane.show(item: nil, previewImage: nil, autoPaste: settings.autoPaste)
            return
        }
        let previewImage = item.kind == .image ? cachedPreviewImage(for: item) : nil
        previewPane.show(
            item: item, previewImage: previewImage, autoPaste: settings.autoPaste)
    }

    private func cachedThumbnail(for item: HistoryItem) -> NSImage? {
        guard let hash = item.imageHash else { return nil }
        let key = hash as NSString
        if let cached = thumbnailCache.object(forKey: key) {
            return cached
        }
        guard let url = service.thumbnailURL(for: item),
              let image = NSImage(contentsOf: url)
        else { return nil }
        thumbnailCache.setObject(image, forKey: key, cost: Self.estimatedImageCost(image, scale: 2))
        return image
    }

    private func cachedPreviewImage(for item: HistoryItem) -> NSImage? {
        guard let hash = item.imageHash else { return nil }
        let key = hash as NSString
        if let cached = previewCache.object(forKey: key) {
            return cached
        }
        let scale = panel.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let maxPixel = HistoryPanelLogic.previewPixelLimit(
            displayMaxSide: 560, backingScale: Double(scale))
        guard let url = service.imageURL(for: item),
              let image = HistoryImageDecoder.makePreviewImage(
                  at: url, maxPixelSize: maxPixel, backingScale: scale)
        else { return cachedThumbnail(for: item) }
        previewCache.setObject(image, forKey: key, cost: Self.estimatedImageCost(image, scale: scale))
        return image
    }

    private static func estimatedImageCost(_ image: NSImage, scale: CGFloat) -> Int {
        let w = max(1, Int((image.size.width * scale).rounded()))
        let h = max(1, Int((image.size.height * scale).rounded()))
        return w * h * 4
    }

    private func deleteSelected() {
        guard let item = selectedItem else { return }
        let row = tableView.selectedRow
        service.remove(id: item.id)
        reload(query: searchField.stringValue)
        if !displayedItems.isEmpty {
            selectRow(min(row, displayedItems.count - 1))
        }
    }

    // MARK: - 动作

    @objc private func tableDoubleClicked() {
        guard let item = selectedItem else { return }
        onChoose(item)
    }

    @objc private func pauseToggled() {
        settings.pauseRecording.toggle()
        pauseButton.title = settings.pauseRecording ? "已暂停" : "暂停记录"
        pauseButton.contentTintColor = settings.pauseRecording
            ? Theme.accent : .secondaryLabelColor
        countBadge.stringValue = settings.pauseRecording
            ? "已暂停" : "\(displayedItems.count) 条"
        onSettingsChange(settings)
    }

    @objc func clearClicked() {
        guard !isPresentingAlert else { return }
        isPresentingAlert = true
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
                    guard let self else { return }
                    self.service.clearAll()
                    self.thumbnailCache.removeAllObjects()
                    self.previewCache.removeAllObjects()
                    self.reload(query: self.searchField.stringValue)
                },
            ],
            onDismiss: { [weak self] in
                guard let self, !self.didNotifyClose else { return }
                self.isPresentingAlert = false
                self.panel.makeKeyAndOrderFront(nil)
            })
    }

    @objc private func settingsClicked() {
        close()
        openSettings()
    }

    // MARK: - NSWindowDelegate & 搜索

    func windowDidResignKey(_ notification: Notification) {
        guard !isPresentingAlert else { return }
        close()
    }

    func windowWillClose(_ notification: Notification) {
        close()
    }

    func controlTextDidChange(_ notification: Notification) {
        searchWorkItem?.cancel()
        let query = searchField.stringValue
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reload(query: query)
                if !self.displayedItems.isEmpty {
                    self.selectRow(0)
                }
            }
        }
        searchWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: workItem)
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

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshPreview()
    }

    func tableView(
        _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
    ) -> NSView? {
        let cell = tableView.makeView(
            withIdentifier: HistoryCellView.reuseIdentifier, owner: self
        ) as? HistoryCellView ?? HistoryCellView()
        cell.identifier = HistoryCellView.reuseIdentifier
        let item = displayedItems[row]
        cell.configure(item: item, thumbnail: cachedThumbnail(for: item))
        return cell
    }
}
