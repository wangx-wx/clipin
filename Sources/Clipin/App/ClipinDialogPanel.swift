import AppKit

/// 统一弹窗视觉语义色：品牌蓝 / 成功绿 / 警告橙 / 危险红。
enum ClipinDialogTone {
    case accent
    case success
    case warning
    case danger

    var foreground: NSColor {
        switch self {
        case .accent: return Theme.accent
        case .success: return .systemGreen
        case .warning: return .systemOrange
        case .danger: return .systemRed
        }
    }

    var tintBackground: NSColor {
        foreground.withAlphaComponent(0.12)
    }
}

/// 统一弹窗按钮样式。
enum ClipinDialogButtonStyle {
    case primary
    case danger
    case secondary
}

struct ClipinDialogAction {
    let title: String
    let style: ClipinDialogButtonStyle
    let handler: @MainActor () -> Void

    init(
        title: String,
        style: ClipinDialogButtonStyle = .secondary,
        handler: @escaping @MainActor () -> Void = {}
    ) {
        self.title = title
        self.style = style
        self.handler = handler
    }
}

/// 统一非模态圆角弹窗面板：
/// 遵循蓝白极简与固定品牌蓝规范，替代全部 `NSAlert.runModal()`，显示期间不阻塞全局快捷键，关闭即释放。
@MainActor
final class ClipinDialogPanel: NSPanel, NSWindowDelegate {
    private static var activeDialogs: [ObjectIdentifier: ClipinDialogPanel] = [:]
    private static var taggedDialogs: [String: ClipinDialogPanel] = [:]

    static var activeCount: Int { activeDialogs.count }

    private let tagKey: String?
    private var onDismiss: (@MainActor () -> Void)?
    private var primaryAction: (@MainActor () -> Void)?
    private var didDismiss = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    @discardableResult
    static func present(
        tag: String? = nil,
        width: CGFloat = 380,
        tone: ClipinDialogTone = .accent,
        symbolName: String,
        title: String,
        badge: String? = nil,
        message: String,
        steps: [String] = [],
        leadingLinkTitle: String? = nil,
        leadingLinkHandler: (@MainActor () -> Void)? = nil,
        actions: [ClipinDialogAction],
        onDismiss: (@MainActor () -> Void)? = nil
    ) -> ClipinDialogPanel {
        if let tag, let existing = taggedDialogs[tag] {
            existing.dismiss()
        }
        let panel = ClipinDialogPanel(
            tag: tag,
            width: width,
            tone: tone,
            symbolName: symbolName,
            title: title,
            badge: badge,
            message: message,
            steps: steps,
            leadingLinkTitle: leadingLinkTitle,
            leadingLinkHandler: leadingLinkHandler,
            actions: actions,
            onDismiss: onDismiss)
        activeDialogs[ObjectIdentifier(panel)] = panel
        if let tag {
            taggedDialogs[tag] = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        return panel
    }

    private init(
        tag: String?,
        width: CGFloat,
        tone: ClipinDialogTone,
        symbolName: String,
        title: String,
        badge: String?,
        message: String,
        steps: [String],
        leadingLinkTitle: String?,
        leadingLinkHandler: (@MainActor () -> Void)?,
        actions: [ClipinDialogAction],
        onDismiss: (@MainActor () -> Void)?
    ) {
        self.tagKey = tag
        self.onDismiss = onDismiss
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 160),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isFloatingPanel = true
        level = .floating
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
        buildContent(
            width: width,
            tone: tone,
            symbolName: symbolName,
            title: title,
            badge: badge,
            message: message,
            steps: steps,
            leadingLinkTitle: leadingLinkTitle,
            leadingLinkHandler: leadingLinkHandler,
            actions: actions)
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            dismiss()
        case 36, 76: // Return / Enter
            if let action = primaryAction {
                dismiss()
                action()
            } else {
                super.keyDown(with: event)
            }
        default:
            super.keyDown(with: event)
        }
    }

    func dismiss() {
        guard !didDismiss else { return }
        didDismiss = true
        let finish = onDismiss
        onDismiss = nil
        primaryAction = nil
        delegate = nil
        Self.activeDialogs.removeValue(forKey: ObjectIdentifier(self))
        if let tagKey, Self.taggedDialogs[tagKey] === self {
            Self.taggedDialogs.removeValue(forKey: tagKey)
        }
        orderOut(nil)
        close()
        contentView = nil
        finish?()
    }

    func windowWillClose(_ notification: Notification) {
        dismiss()
    }

    private func buildContent(
        width: CGFloat,
        tone: ClipinDialogTone,
        symbolName: String,
        title: String,
        badge: String?,
        message: String,
        steps: [String],
        leadingLinkTitle: String?,
        leadingLinkHandler: (@MainActor () -> Void)?,
        actions: [ClipinDialogAction]
    ) {
        let surface = DialogSurfaceView(frame: NSRect(x: 0, y: 0, width: width, height: 160))
        let contentWidth = width - 40

        // 顶部：图标圆角块 + 标题（可选徽章）+ 正文
        let iconBadge = DialogIconBadge(symbolName: symbolName, tone: tone)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.maximumNumberOfLines = 2

        let titleRow: NSView
        if let badge, !badge.isEmpty {
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            let pill = DialogBadgePill(text: badge, tone: tone)
            pill.setContentHuggingPriority(.required, for: .horizontal)
            pill.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = NSStackView(views: [titleLabel, pill])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            titleRow = row
        } else {
            titleRow = titleLabel
        }

        let bodyLabel = NSTextField(wrappingLabelWithString: message)
        bodyLabel.font = .systemFont(ofSize: 13)
        bodyLabel.textColor = .secondaryLabelColor
        bodyLabel.preferredMaxLayoutWidth = contentWidth - 54

        let textStack = NSStackView(views: [titleRow, bodyLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 6

        let headerRow = NSStackView(views: [iconBadge, textStack])
        headerRow.orientation = .horizontal
        headerRow.alignment = .top
        headerRow.spacing = 14

        var rootViews: [NSView] = [headerRow]

        // 可选步骤引导卡
        if !steps.isEmpty {
            let card = buildStepsCard(steps: steps, width: contentWidth)
            rootViews.append(card)
        }

        // 底部按钮行
        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 8

        if let linkTitle = leadingLinkTitle, let linkHandler = leadingLinkHandler {
            let linkButton = DialogLinkButton(title: linkTitle) { [weak self] in
                self?.dismiss()
                linkHandler()
            }
            buttonRow.addArrangedSubview(linkButton)
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buttonRow.addArrangedSubview(spacer)

        for action in actions {
            let button = ClipinActionButton(title: action.title, style: action.style) { [weak self] in
                self?.dismiss()
                action.handler()
            }
            // 仅普通主按钮响应回车，危险操作（如清空历史）必须显式点击防止误触。
            if action.style == .primary {
                primaryAction = action.handler
            }
            buttonRow.addArrangedSubview(button)
        }
        rootViews.append(buttonRow)

        let root = NSStackView(views: rootViews)
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 16
        root.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(root)

        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: width),
            root.topAnchor.constraint(equalTo: surface.topAnchor),
            root.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            buttonRow.widthAnchor.constraint(equalToConstant: contentWidth),
        ])

        contentView = surface
        surface.layoutSubtreeIfNeeded()
        setContentSize(surface.fittingSize)
    }

    private func buildStepsCard(steps: [String], width: CGFloat) -> NSView {
        let card = DialogCardView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (index, step) in steps.enumerated() {
            let numCircle = StepIndexBadgeView(index: index + 1)

            let text = NSTextField(wrappingLabelWithString: step)
            text.font = .systemFont(ofSize: 12)
            text.textColor = .secondaryLabelColor
            text.preferredMaxLayoutWidth = width - 52

            let row = NSStackView(views: [numCircle, text])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            stack.addArrangedSubview(row)
        }

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            card.widthAnchor.constraint(equalToConstant: width),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return card
    }
}

/// 统一非模态进度提示面板（用于应用内更新下载与校验）。
@MainActor
final class ClipinProgressPanel: NSPanel {
    static func present(title: String, message: String) -> ClipinProgressPanel {
        let panel = ClipinProgressPanel(title: title, message: message)
        NSApp.activate(ignoringOtherApps: true)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        return panel
    }

    private init(title: String, message: String) {
        let width: CGFloat = 360
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 108),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isFloatingPanel = true
        level = .floating
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let surface = DialogSurfaceView(frame: NSRect(x: 0, y: 0, width: width, height: 108))
        let icon = DialogIconBadge(symbolName: "arrow.down.circle", tone: .accent, size: 36)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor

        let msgLabel = NSTextField(labelWithString: message)
        msgLabel.font = .systemFont(ofSize: 12)
        msgLabel.textColor = .secondaryLabelColor
        msgLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [titleLabel, msgLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let header = NSStackView(views: [icon, textStack])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12

        let bar = NSProgressIndicator()
        bar.style = .bar
        bar.isIndeterminate = true
        bar.controlSize = .small
        bar.startAnimation(nil)

        let root = NSStackView(views: [header, bar])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(root)

        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: width),
            root.topAnchor.constraint(equalTo: surface.topAnchor),
            root.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            bar.widthAnchor.constraint(equalToConstant: width - 40),
        ])

        contentView = surface
        surface.layoutSubtreeIfNeeded()
        setContentSize(surface.fittingSize)
    }

    func dismiss() {
        orderOut(nil)
        close()
        contentView = nil
    }
}

// MARK: - 共享基础绘制控件（供 Dialog 与 Welcome 复用）

@MainActor
final class DialogSurfaceView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = (isDark
            ? NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 32 / 255, alpha: 0.98)
            : NSColor.white).cgColor
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.borderWidth = Theme.hairlineWidth(for: self)
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
    }
}

@MainActor
final class DialogCardView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = (isDark
            ? NSColor(srgbRed: 42 / 255, green: 42 / 255, blue: 45 / 255, alpha: 1)
            : NSColor(srgbRed: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1)).cgColor
        layer?.cornerRadius = 10
        layer?.borderWidth = Theme.hairlineWidth(for: self)
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
    }
}

@MainActor
final class DialogIconBadge: NSView {
    private let tone: ClipinDialogTone
    private let iconView = NSImageView()

    override var wantsUpdateLayer: Bool { true }

    init(symbolName: String, tone: ClipinDialogTone, size: CGFloat = 40) {
        self.tone = tone
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        let cfg = NSImage.SymbolConfiguration(pointSize: size * 0.45, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        iconView.contentTintColor = tone.foreground
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        layer?.cornerRadius = 10
        layer?.backgroundColor = tone.tintBackground.cgColor
    }
}

@MainActor
final class DialogBadgePill: NSView {
    private let tone: ClipinDialogTone
    private let label = NSTextField(labelWithString: "")

    override var wantsUpdateLayer: Bool { true }

    init(text: String, tone: ClipinDialogTone) {
        self.tone = tone
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = text
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.textColor = tone.foreground
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        layer?.cornerRadius = 9
        layer?.backgroundColor = tone.tintBackground.cgColor
    }
}

/// 统一自绘圆角按钮：保证品牌蓝主按钮、红色危险按钮与次级按钮在深浅色下均与设计稿一致。
@MainActor
final class ClipinActionButton: NSControl {
    private let style: ClipinDialogButtonStyle
    private let onClick: @MainActor () -> Void
    private let titleLabel = NSTextField(labelWithString: "")
    private var isPressed = false { didSet { needsDisplay = true; updateLayer() } }

    override var wantsUpdateLayer: Bool { true }

    init(
        title: String,
        style: ClipinDialogButtonStyle,
        onClick: @escaping @MainActor () -> Void
    ) {
        self.style = style
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = (style == .secondary) ? .labelColor : .white
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        setAccessibilityLabel(title)
        setAccessibilityRole(.button)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateTitle(_ title: String) {
        titleLabel.stringValue = title
        setAccessibilityLabel(title)
    }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.cornerRadius = 8
        switch style {
        case .primary:
            let base = Theme.accent
            layer?.backgroundColor = (isPressed ? base.blended(withFraction: 0.16, of: .black) ?? base : base).cgColor
            layer?.borderWidth = 0
        case .danger:
            let base = NSColor.systemRed
            layer?.backgroundColor = (isPressed ? base.blended(withFraction: 0.16, of: .black) ?? base : base).cgColor
            layer?.borderWidth = 0
        case .secondary:
            let base = isDark
                ? NSColor(srgbRed: 52 / 255, green: 52 / 255, blue: 56 / 255, alpha: 1)
                : NSColor(srgbRed: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
            layer?.backgroundColor = (isPressed ? base.blended(withFraction: 0.10, of: .black) ?? base : base).cgColor
            layer?.borderWidth = Theme.hairlineWidth(for: self)
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        if inside { onClick() }
    }
}

@MainActor
private final class StepIndexBadgeView: NSView {
    override var wantsUpdateLayer: Bool { true }

    init(index: Int) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        let numLabel = NSTextField(labelWithString: "\(index)")
        numLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        numLabel.textColor = Theme.accent
        numLabel.alignment = .center
        numLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(numLabel)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 18),
            numLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            numLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        layer?.cornerRadius = 9
        layer?.backgroundColor = Theme.accent.withAlphaComponent(0.12).cgColor
    }
}

@MainActor
private final class DialogLinkButton: NSButton {
    private let onClick: @MainActor () -> Void

    init(title: String, onClick: @escaping @MainActor () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        font = .systemFont(ofSize: 12, weight: .medium)
        contentTintColor = Theme.accent
        target = self
        action = #selector(clicked)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func clicked() { onClick() }
}
