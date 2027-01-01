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
        // 方案 2：苹果原生居中呼吸感卡片（圆角 18、居中图标/标题/徽章/正文 + 通栏或等宽双按钮）。
        let effectiveWidth = steps.isEmpty ? min(width, 320) : max(width, 380)
        let horizontalInset: CGFloat = 24
        let contentWidth = effectiveWidth - horizontalInset * 2
        let surface = DialogSurfaceView(frame: NSRect(x: 0, y: 0, width: effectiveWidth, height: 220))

        let iconBadge = DialogIconBadge(symbolName: symbolName, tone: tone, size: 48)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.maximumNumberOfLines = 2
        titleLabel.preferredMaxLayoutWidth = contentWidth

        var rootViews: [NSView] = [iconBadge, titleLabel]

        if let badge, !badge.isEmpty {
            let pill = DialogBadgePill(text: badge, tone: tone)
            rootViews.append(pill)
        }

        let bodyLabel = NSTextField(wrappingLabelWithString: message)
        bodyLabel.font = .systemFont(ofSize: 13)
        bodyLabel.textColor = .secondaryLabelColor
        bodyLabel.alignment = .center
        bodyLabel.preferredMaxLayoutWidth = contentWidth
        rootViews.append(bodyLabel)

        if !steps.isEmpty {
            let card = buildStepsCard(steps: steps, width: contentWidth)
            rootViews.append(card)
        }

        // 底部按钮行：单按钮通栏，双按钮等宽并排。
        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.distribution = .fillEqually
        buttonRow.spacing = 10
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        for action in actions {
            let button = ClipinActionButton(
                title: action.title, style: action.style,
                height: 32, cornerRadius: 10
            ) { [weak self] in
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

        if let linkTitle = leadingLinkTitle, let linkHandler = leadingLinkHandler {
            let linkButton = DialogLinkButton(title: linkTitle) { [weak self] in
                self?.dismiss()
                linkHandler()
            }
            rootViews.append(linkButton)
        }

        let root = NSStackView(views: rootViews)
        root.orientation = .vertical
        root.alignment = .centerX
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 24, left: horizontalInset, bottom: 20, right: horizontalInset)
        root.setCustomSpacing(14, after: iconBadge)
        if !steps.isEmpty, let card = rootViews.first(where: { $0 is DialogCardView }) {
            root.setCustomSpacing(14, after: bodyLabel)
            root.setCustomSpacing(18, after: card)
        } else {
            root.setCustomSpacing(18, after: bodyLabel)
        }
        root.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(root)

        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: effectiveWidth),
            root.topAnchor.constraint(equalTo: surface.topAnchor),
            root.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            buttonRow.widthAnchor.constraint(equalToConstant: contentWidth),
        ])

        contentView = surface
        surface.layoutSubtreeIfNeeded()
        setContentSize(surface.fittingSize)
        invalidateShadow()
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
        invalidateShadow()
    }

    func dismiss() {
        orderOut(nil)
        close()
        contentView = nil
    }
}
