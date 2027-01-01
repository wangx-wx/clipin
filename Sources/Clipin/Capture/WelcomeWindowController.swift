import AppKit
import ClipinCore

/// 屏幕录制权限：按需索取。首次启动欢迎窗引导一次；
/// 之后点截图时温和提醒，不反复打扰。
enum ScreenCapturePermission {
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func openSettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        else { return }
        NSWorkspace.shared.open(url)
    }

    private static let requestedDefaultsKey = "clipin.screenCapture.requested.v1"

    /// 点截图时未授权：只弹一个提示。首次用系统弹窗（同时把应用
    /// 注册进系统设置的权限列表），之后用统一非模态引导卡片，不叠加且不阻塞快捷键。
    @MainActor
    static func requestAndGuide() {
        if isGranted { return }
        if !UserDefaults.standard.bool(forKey: requestedDefaultsKey) {
            UserDefaults.standard.set(true, forKey: requestedDefaultsKey)
            _ = CGRequestScreenCaptureAccess()
            return
        }
        ClipinDialogPanel.present(
            tag: "perm.screenCapture",
            width: 400,
            tone: .accent,
            symbolName: "rectangle.dashed.badge.record",
            title: "截图需要屏幕录制权限",
            message: "macOS 要求授予「屏幕录制」权限后才能捕获屏幕画面。所有截图仅保留在本机，不会上传。",
            steps: [
                "打开「系统设置 → 隐私与安全性 → 屏幕录制」",
                "开启 Clipin 开关后重新触发截图",
            ],
            actions: [
                .init(title: "取消", style: .secondary),
                .init(title: "打开系统设置", style: .primary) {
                    openSettings()
                },
            ])
    }
}

/// 首次启动欢迎与权限引导窗（460×456 蓝白卡片式）：
/// 展示三项核心能力与快捷键、屏幕录制权限实时状态卡；授权通过后自动切绿并关闭。
@MainActor
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    static let shownDefaultsKey = "clipin.welcome.shown.v1"

    private var pollTimer: Timer?
    private var didClose = false
    private let onClose: () -> Void

    private let permCard = PermissionStatusCardView()
    private var primaryButton: ClipinActionButton?

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        let window = WelcomeWindow(
            contentRect: CGRect(x: 0, y: 0, width: 460, height: 456),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()
        super.init(window: window)
        window.delegate = self
        window.onEscape = { [weak self] in self?.close() }
        window.contentView = makeContentView()
        if let content = window.contentView {
            content.layoutSubtreeIfNeeded()
            window.setContentSize(content.fittingSize)
            window.center()
            window.invalidateShadow()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 首次启动且未授权时才显示；已授权或已显示过则不打扰。
    static func shouldShow(defaults: UserDefaults = .standard) -> Bool {
        !ScreenCapturePermission.isGranted
            && !defaults.bool(forKey: shownDefaultsKey)
    }

    func show() {
        UserDefaults.standard.set(true, forKey: Self.shownDefaultsKey)
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        // 授权后实时切绿提示并自动关闭。
        let timer = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if ScreenCapturePermission.isGranted {
                    self.handlePermissionGranted()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func handlePermissionGranted() {
        pollTimer?.invalidate()
        pollTimer = nil
        permCard.setGranted(true)
        primaryButton?.updateTitle("开始使用")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            self?.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        pollTimer?.invalidate()
        pollTimer = nil
        guard !didClose else { return }
        didClose = true
        window?.contentView = nil
        onClose()
    }

    private func makeContentView() -> NSView {
        let width: CGFloat = 460
        let contentWidth: CGFloat = width - 56
        let surface = DialogSurfaceView(frame: NSRect(x: 0, y: 0, width: width, height: 456))

        let topBar = buildTopBar(width: width - 32)
        let header = buildBrandHeader()
        let features = buildFeatureList(width: contentWidth)
        permCard.translatesAutoresizingMaskIntoConstraints = false
        permCard.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
        let footer = buildFooter(width: contentWidth)

        let bodyStack = NSStackView(views: [header, features, permCard, footer])
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 16
        bodyStack.edgeInsets = NSEdgeInsets(top: 6, left: 28, bottom: 24, right: 28)

        let root = NSStackView(views: [topBar, bodyStack])
        root.orientation = .vertical
        root.alignment = .centerX
        root.spacing = 6
        root.edgeInsets = NSEdgeInsets(top: 14, left: 0, bottom: 0, right: 0)
        root.translatesAutoresizingMaskIntoConstraints = false

        surface.addSubview(root)
        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: width),
            root.topAnchor.constraint(equalTo: surface.topAnchor),
            root.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
        ])
        return surface
    }

    private func buildTopBar(width: CGFloat) -> NSView {
        let closeDot = NSButton(title: "", target: self, action: #selector(closeWindow(_:)))
        closeDot.isBordered = false
        closeDot.wantsLayer = true
        closeDot.layer?.cornerRadius = 6
        closeDot.layer?.backgroundColor = NSColor(srgbRed: 1, green: 95 / 255, blue: 87 / 255, alpha: 1).cgColor
        closeDot.setAccessibilityLabel("关闭欢迎窗口")
        closeDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            closeDot.widthAnchor.constraint(equalToConstant: 12),
            closeDot.heightAnchor.constraint(equalToConstant: 12),
        ])

        let dots = NSStackView(views: [closeDot, makeDisabledDot(), makeDisabledDot()])
        dots.orientation = .horizontal
        dots.alignment = .centerY
        dots.spacing = 8

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let privacyPill = DialogBadgePill(text: "纯本机 · 不联网", tone: .accent)

        let bar = NSStackView(views: [dots, spacer, privacyPill])
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.widthAnchor.constraint(equalToConstant: width).isActive = true
        return bar
    }

    private func makeDisabledDot() -> NSView {
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 6
        dot.layer?.backgroundColor = NSColor.tertiaryLabelColor.withAlphaComponent(0.30).cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 12),
            dot.heightAnchor.constraint(equalToConstant: 12),
        ])
        return dot
    }

    private func buildBrandHeader() -> NSView {
        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48),
        ])

        let title = NSTextField(labelWithString: "欢迎使用 Clipin")
        title.font = .systemFont(ofSize: 19, weight: .semibold)
        title.textColor = .labelColor

        let subtitle = NSTextField(labelWithString: "轻量、零打扰的 macOS 截图、贴图与剪切板工具")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor

        let textStack = NSStackView(views: [title, subtitle])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 3

        let row = NSStackView(views: [iconView, textStack])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 14
        return row
    }

    private func buildFeatureList(width: CGFloat) -> NSView {
        let defaults = HotkeyBindings.defaults
        let quickKey = defaults.quickCapture?.displayString ?? "⌥1"
        let customKey = defaults.customCapture?.displayString ?? "⌥2"
        let pinKey = defaults.pin?.displayString ?? "⌥3"
        let historyKey = defaults.clipboardHistory?.displayString ?? "⇧⌘V"

        let rows = [
            makeFeatureCard(
                width: width,
                symbol: "crop",
                title: "快速截图与自定义标注",
                detail: "智能识别窗口边界，矢量标注导出无损画质",
                shortcuts: [quickKey, customKey]),
            makeFeatureCard(
                width: width,
                symbol: "pin",
                title: "桌面悬浮贴图",
                detail: "始终置顶对照，支持滚轮缩放、透明与鼠标穿透",
                shortcuts: [pinKey]),
            makeFeatureCard(
                width: width,
                symbol: "doc.on.clipboard",
                title: "剪切板历史",
                detail: "文字与图片实时预览、瞬时搜索、纯键盘流",
                shortcuts: [historyKey]),
        ]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        return stack
    }

    private func makeFeatureCard(
        width: CGFloat,
        symbol: String,
        title: String,
        detail: String,
        shortcuts: [String]
    ) -> NSView {
        let card = DialogCardView()
        let icon = DialogIconBadge(symbolName: symbol, tone: .accent, size: 32)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor

        let detailLabel = NSTextField(labelWithString: detail)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [titleLabel, detailLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let kbdStack = NSStackView(views: shortcuts.map(makeKeycap))
        kbdStack.orientation = .horizontal
        kbdStack.spacing = 4
        kbdStack.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [icon, textStack, spacer, kbdStack])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)

        NSLayoutConstraint.activate([
            card.widthAnchor.constraint(equalToConstant: width),
            row.topAnchor.constraint(equalTo: card.topAnchor),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return card
    }

    private func makeKeycap(_ text: String) -> NSView {
        let container = KeycapBadgeView(text: text)
        return container
    }

    private func buildFooter(width: CGFloat) -> NSView {
        let hint = NSTextField(labelWithString: "可在菜单栏随时使用")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .tertiaryLabelColor

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let later = ClipinActionButton(title: "稍后再说", style: .secondary) { [weak self] in
            self?.close()
        }
        let open = ClipinActionButton(title: "前往系统设置授权 →", style: .primary) { [weak self] in
            if ScreenCapturePermission.isGranted {
                self?.close()
            } else {
                ScreenCapturePermission.openSettings()
            }
        }
        primaryButton = open

        let row = NSStackView(views: [hint, spacer, later, open])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: width).isActive = true
        return row
    }

    @objc private func closeWindow(_ sender: NSButton) {
        close()
    }
}

private final class WelcomeWindow: NSWindow {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

@MainActor
private final class KeycapBadgeView: NSView {
    override var wantsUpdateLayer: Bool { true }

    init(text: String) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.cornerRadius = 5
        layer?.backgroundColor = (isDark
            ? NSColor(srgbRed: 58 / 255, green: 58 / 255, blue: 62 / 255, alpha: 1)
            : NSColor.white).cgColor
        layer?.borderWidth = Theme.hairlineWidth(for: self)
        layer?.borderColor = Theme.cardBorderColor(for: effectiveAppearance)
    }
}

@MainActor
private final class PermissionStatusCardView: NSView {
    private let dot = NSView()
    private let titleLabel = NSTextField(labelWithString: "需要「屏幕录制」权限才能截图")
    private let badgeLabel = NSTextField(labelWithString: "待授权")
    private let badgeContainer = NSView()
    private let descLabel = NSTextField(wrappingLabelWithString:
        "请在系统设置中开启 Clipin 开关。授权完成后本窗口会自动关闭，所有截图与历史仅保存在本机。")
    private var granted = false

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setGranted(_ granted: Bool) {
        self.granted = granted
        titleLabel.stringValue = granted ? "已获得「屏幕录制」权限" : "需要「屏幕录制」权限才能截图"
        badgeLabel.stringValue = granted ? "已授权" : "待授权"
        let defaults = HotkeyBindings.defaults
        let quickKey = defaults.quickCapture?.displayString ?? "⌥1"
        let customKey = defaults.customCapture?.displayString ?? "⌥2"
        descLabel.stringValue = granted
            ? "权限检测已通过，窗口即将自动关闭，现在即可按 \(quickKey) / \(customKey) 开始截图。"
            : "请在系统设置中开启 Clipin 开关。授权完成后本窗口会自动关闭，所有截图与历史仅保存在本机。"
        needsDisplay = true
        updateLayer()
    }

    override func updateLayer() {
        layer?.cornerRadius = 10
        layer?.borderWidth = Theme.hairlineWidth(for: self)
        let accentColor = granted ? NSColor.systemGreen : Theme.accent
        let statusColor = granted ? NSColor.systemGreen : NSColor.systemOrange
        layer?.backgroundColor = accentColor.withAlphaComponent(0.10).cgColor
        layer?.borderColor = accentColor.withAlphaComponent(0.28).cgColor
        dot.layer?.backgroundColor = statusColor.cgColor
        badgeContainer.layer?.backgroundColor = statusColor.withAlphaComponent(0.14).cgColor
        badgeLabel.textColor = statusColor
    }

    private func build() {
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
        ])

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor

        badgeContainer.wantsLayer = true
        badgeContainer.layer?.cornerRadius = 8
        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: 11, weight: .medium)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(badgeLabel)
        NSLayoutConstraint.activate([
            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 8),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -8),
        ])

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let topRow = NSStackView(views: [dot, titleLabel, spacer, badgeContainer])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8

        descLabel.font = .systemFont(ofSize: 12)
        descLabel.textColor = .secondaryLabelColor
        descLabel.preferredMaxLayoutWidth = 372

        let stack = NSStackView(views: [topRow, descLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 11, left: 14, bottom: 11, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28),
        ])
    }
}
