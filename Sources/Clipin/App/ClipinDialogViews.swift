import AppKit

// MARK: - 共享基础绘制控件（供 ClipinDialogPanel 与 WelcomeWindowController 复用）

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
        layer?.cornerRadius = 18
        layer?.masksToBounds = true
        layer?.borderWidth = Theme.hairlineWidth(for: self)
        layer?.borderColor = Theme.windowBorderColor(for: effectiveAppearance)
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
        layer?.borderColor = Theme.cardBorderColor(for: effectiveAppearance)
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
        layer?.cornerRadius = 14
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

/// 统一自绘圆角按钮：采用微立体纵向渐变与柔和次级底色，支持 hover/pressed 质感反馈。
@MainActor
final class ClipinActionButton: NSControl {
    private let style: ClipinDialogButtonStyle
    private let onClick: @MainActor () -> Void
    private let titleLabel = NSTextField(labelWithString: "")
    private let gradientLayer = CAGradientLayer()
    private var isHovered = false { didSet { updateLayer() } }
    private var isPressed = false { didSet { updateLayer() } }

    override var wantsUpdateLayer: Bool { true }

    init(
        title: String,
        style: ClipinDialogButtonStyle,
        height: CGFloat = 32,
        cornerRadius: CGFloat = 10,
        onClick: @escaping @MainActor () -> Void
    ) {
        self.style = style
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        gradientLayer.cornerRadius = cornerRadius
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        layer?.addSublayer(gradientLayer)
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = (style == .secondary) ? .labelColor : .white
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        setAccessibilityLabel(title)
        setAccessibilityRole(.button)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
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

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch style {
        case .primary:
            let base = Theme.accent
            let top = isPressed
                ? (base.blended(withFraction: 0.14, of: .black) ?? base)
                : (base.blended(withFraction: isHovered ? 0.18 : 0.11, of: .white) ?? base)
            let bottom = isPressed
                ? (base.blended(withFraction: 0.22, of: .black) ?? base)
                : (isHovered ? (base.blended(withFraction: 0.06, of: .white) ?? base) : base)
            gradientLayer.isHidden = false
            gradientLayer.colors = [top.cgColor, bottom.cgColor]
            layer?.backgroundColor = nil
            layer?.borderWidth = Theme.hairlineWidth(for: self)
            layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        case .danger:
            let base = NSColor.systemRed
            let top = isPressed
                ? (base.blended(withFraction: 0.14, of: .black) ?? base)
                : (base.blended(withFraction: isHovered ? 0.16 : 0.10, of: .white) ?? base)
            let bottom = isPressed
                ? (base.blended(withFraction: 0.22, of: .black) ?? base)
                : (isHovered ? (base.blended(withFraction: 0.05, of: .white) ?? base) : base)
            gradientLayer.isHidden = false
            gradientLayer.colors = [top.cgColor, bottom.cgColor]
            layer?.backgroundColor = nil
            layer?.borderWidth = Theme.hairlineWidth(for: self)
            layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        case .secondary:
            gradientLayer.isHidden = true
            let alpha: CGFloat = isPressed ? 0.14 : (isHovered ? 0.10 : 0.06)
            layer?.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(alpha + 0.03)
                : NSColor.black.withAlphaComponent(alpha)).cgColor
            layer?.borderWidth = 0
        }
        CATransaction.commit()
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
final class StepIndexBadgeView: NSView {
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
final class DialogLinkButton: NSButton {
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
