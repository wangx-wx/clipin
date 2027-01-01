import AppKit
import ClipinCore
import ImageIO

/// 面板主底板：自适应深浅色半透明圆角底 + 细描边，
/// 替代 NSVisualEffectView(.behindWindow) 实时毛玻璃以消除开关卡顿与 GPU 峰值。
@MainActor
final class HistoryPanelSurfaceView: NSView {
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
            ? NSColor(srgbRed: 30 / 255, green: 32 / 255, blue: 38 / 255, alpha: 0.97)
            : NSColor(srgbRed: 252 / 255, green: 252 / 255, blue: 254 / 255, alpha: 0.98)).cgColor
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.borderWidth = Theme.hairlineWidth(for: self)
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
    }
}

/// 方案 B 左侧紧凑列表行：品牌蓝柔和底 + 左侧 3pt 品牌蓝圆角竖条指示。
/// 配合 tableView.selectionHighlightStyle = .none，在 drawBackground 中自绘选中态，
/// 既避免系统默认蓝条闪现，又确保选中态稳定绘制。
final class HistoryRowView: NSTableRowView {
    override var isSelected: Bool {
        didSet { needsDisplay = true }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isSelected else { return }
        let rect = bounds.insetBy(dx: 6, dy: 2)
        Theme.accent.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()

        let bar = CGRect(x: rect.minX + 3, y: rect.minY + 7, width: 3, height: rect.height - 14)
        Theme.accent.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

/// 方案 B 左侧紧凑单元格：32×32 缩略图/文字徽章 + 单行摘要 + 相对时间。
@MainActor
final class HistoryCellView: NSTableCellView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("HistoryCell")

    private let thumbContainer = NSView()
    private let thumbView = NSImageView()
    private let textBadge = NSTextField(labelWithString: "Aa")
    private let titleLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(item: HistoryItem, thumbnail: NSImage?) {
        titleLabel.stringValue = item.summary
        timeLabel.stringValue = RelativeTime.string(from: item.createdAt)
        if item.kind == .image {
            textBadge.isHidden = true
            thumbView.isHidden = false
            thumbView.image = thumbnail
                ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
            thumbView.contentTintColor = thumbnail == nil ? .secondaryLabelColor : nil
        } else {
            thumbView.isHidden = true
            thumbView.image = nil
            textBadge.isHidden = false
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbView.image = nil
    }

    private func buildLayout() {
        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = 7
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.10).cgColor
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            thumbContainer.widthAnchor.constraint(equalToConstant: 32),
            thumbContainer.heightAnchor.constraint(equalToConstant: 32),
        ])

        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(thumbView)

        textBadge.font = .systemFont(ofSize: 11, weight: .semibold)
        textBadge.textColor = Theme.accent
        textBadge.alignment = .center
        textBadge.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(textBadge)

        NSLayoutConstraint.activate([
            thumbView.topAnchor.constraint(equalTo: thumbContainer.topAnchor),
            thumbView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor),
            thumbView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor),
            thumbView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor),
            textBadge.centerXAnchor.constraint(equalTo: thumbContainer.centerXAnchor),
            textBadge.centerYAnchor.constraint(equalTo: thumbContainer.centerYAnchor),
        ])

        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        timeLabel.font = .systemFont(ofSize: 11)
        timeLabel.textColor = .secondaryLabelColor
        timeLabel.lineBreakMode = .byTruncatingTail
        timeLabel.maximumNumberOfLines = 1

        let textStack = NSStackView(views: [titleLabel, timeLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [thumbContainer, textStack])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
}

/// 方案 B 右侧实时预览区：大图降采样预览 / 完整可滚动长文本 + 元数据 + 操作按钮。
@MainActor
final class HistoryPreviewPaneView: NSView {
    var onPrimaryAction: (() -> Void)?
    var onPin: (() -> Void)?
    var onDelete: (() -> Void)?

    private let previewCard = NSView()
    private let imageView = NSImageView()
    private let textScrollView = NSScrollView()
    private let textView = NSTextView()
    private let emptyHint = NSTextField(labelWithString: "选择左侧条目查看预览")
    private let metaLabel = NSTextField(labelWithString: "")
    private let sourceLabel = NSTextField(labelWithString: "")
    private let primaryButton = HistoryPrimaryActionButton()
    private let pinButton = NSButton(title: "贴图", target: nil, action: nil)
    private let deleteButton = NSButton()

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        buildLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = (isDark
            ? NSColor(srgbRed: 23 / 255, green: 25 / 255, blue: 31 / 255, alpha: 0.96)
            : NSColor(srgbRed: 244 / 255, green: 246 / 255, blue: 250 / 255, alpha: 0.98)).cgColor
        previewCard.layer?.backgroundColor = (isDark
            ? NSColor(srgbRed: 32 / 255, green: 34 / 255, blue: 41 / 255, alpha: 1)
            : NSColor.white).cgColor
        previewCard.layer?.borderWidth = Theme.hairlineWidth(for: previewCard)
        previewCard.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
    }

    func show(item: HistoryItem?, previewImage: NSImage?, autoPaste: Bool) {
        primaryButton.setTitle(autoPaste ? "粘贴" : "复制")
        guard let item else {
            imageView.image = nil
            imageView.isHidden = true
            textScrollView.isHidden = true
            emptyHint.isHidden = false
            metaLabel.stringValue = ""
            sourceLabel.stringValue = ""
            primaryButton.isEnabled = false
            pinButton.isEnabled = false
            deleteButton.isEnabled = false
            return
        }

        emptyHint.isHidden = true
        primaryButton.isEnabled = true
        pinButton.isEnabled = true
        deleteButton.isEnabled = true

        let relative = RelativeTime.string(from: item.createdAt)
        metaLabel.stringValue = HistoryPanelLogic.previewMeta(for: item, relativeTime: relative)
        sourceLabel.stringValue = item.sourceAppName.map { "来源：\($0)" } ?? ""

        switch item.kind {
        case .image:
            textScrollView.isHidden = true
            textView.string = ""
            imageView.isHidden = false
            imageView.image = previewImage
        case .text:
            imageView.image = nil
            imageView.isHidden = true
            textScrollView.isHidden = false
            textView.string = HistoryPanelLogic.previewText(for: item.text ?? "")
            textView.scrollToBeginningOfDocument(nil)
        }
    }

    func clearPreview() {
        imageView.image = nil
        textView.string = ""
    }

    private func buildLayout() {
        previewCard.wantsLayer = true
        previewCard.layer?.cornerRadius = 11
        previewCard.layer?.borderWidth = Theme.hairlineWidth(for: previewCard)
        previewCard.layer?.masksToBounds = true
        previewCard.translatesAutoresizingMaskIntoConstraints = false
        previewCard.setContentHuggingPriority(.defaultLow, for: .vertical)
        previewCard.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.translatesAutoresizingMaskIntoConstraints = false
        // 降低图像固有尺寸优先级，彻底避免大图预览把 620×450 面板撑大变形。
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        textScrollView.documentView = textView
        textScrollView.hasVerticalScroller = true
        textScrollView.autohidesScrollers = true
        textScrollView.scrollerStyle = .overlay
        textScrollView.drawsBackground = false
        textScrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyHint.font = .systemFont(ofSize: 13)
        emptyHint.textColor = .tertiaryLabelColor
        emptyHint.alignment = .center
        emptyHint.translatesAutoresizingMaskIntoConstraints = false

        previewCard.addSubview(imageView)
        previewCard.addSubview(textScrollView)
        previewCard.addSubview(emptyHint)

        metaLabel.font = .systemFont(ofSize: 12)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        sourceLabel.font = .systemFont(ofSize: 12)
        sourceLabel.textColor = .tertiaryLabelColor
        sourceLabel.alignment = .right
        sourceLabel.lineBreakMode = .byTruncatingTail
        sourceLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sourceLabel.translatesAutoresizingMaskIntoConstraints = false

        let metaRow = NSView()
        metaRow.translatesAutoresizingMaskIntoConstraints = false
        metaRow.addSubview(metaLabel)
        metaRow.addSubview(sourceLabel)

        primaryButton.onClick = { [weak self] in self?.primaryClicked() }
        primaryButton.translatesAutoresizingMaskIntoConstraints = false
        primaryButton.setTitle("复制")

        pinButton.bezelStyle = .rounded
        pinButton.font = .systemFont(ofSize: 13, weight: .medium)
        pinButton.target = self
        pinButton.action = #selector(pinClicked)
        pinButton.translatesAutoresizingMaskIntoConstraints = false

        deleteButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "删除")
        deleteButton.bezelStyle = .rounded
        deleteButton.toolTip = "删除 (⌘⌫)"
        deleteButton.target = self
        deleteButton.action = #selector(deleteClicked)
        deleteButton.translatesAutoresizingMaskIntoConstraints = false

        let actionRow = NSView()
        actionRow.translatesAutoresizingMaskIntoConstraints = false
        actionRow.addSubview(primaryButton)
        actionRow.addSubview(pinButton)
        actionRow.addSubview(deleteButton)

        addSubview(previewCard)
        addSubview(metaRow)
        addSubview(actionRow)

        NSLayoutConstraint.activate([
            // 底部操作栏：主按钮固定紧凑宽度（116pt），贴图与删除按钮居右，比例精致平衡。
            actionRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            actionRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            actionRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            actionRow.heightAnchor.constraint(equalToConstant: 30),

            deleteButton.trailingAnchor.constraint(equalTo: actionRow.trailingAnchor),
            deleteButton.topAnchor.constraint(equalTo: actionRow.topAnchor),
            deleteButton.bottomAnchor.constraint(equalTo: actionRow.bottomAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: 34),

            pinButton.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -8),
            pinButton.topAnchor.constraint(equalTo: actionRow.topAnchor),
            pinButton.bottomAnchor.constraint(equalTo: actionRow.bottomAnchor),
            pinButton.widthAnchor.constraint(equalToConstant: 76),

            primaryButton.leadingAnchor.constraint(equalTo: actionRow.leadingAnchor),
            primaryButton.topAnchor.constraint(equalTo: actionRow.topAnchor),
            primaryButton.bottomAnchor.constraint(equalTo: actionRow.bottomAnchor),
            primaryButton.widthAnchor.constraint(equalToConstant: 116),

            // 元数据行：紧贴操作栏上方。
            metaRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            metaRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            metaRow.bottomAnchor.constraint(equalTo: actionRow.topAnchor, constant: -10),
            metaRow.heightAnchor.constraint(equalToConstant: 16),

            metaLabel.leadingAnchor.constraint(equalTo: metaRow.leadingAnchor),
            metaLabel.centerYAnchor.constraint(equalTo: metaRow.centerYAnchor),
            sourceLabel.trailingAnchor.constraint(equalTo: metaRow.trailingAnchor),
            sourceLabel.centerYAnchor.constraint(equalTo: metaRow.centerYAnchor),
            sourceLabel.leadingAnchor.constraint(greaterThanOrEqualTo: metaLabel.trailingAnchor, constant: 8),

            // 预览主卡片：稳定撑满顶部至元数据行之间的全部区域，绝不塌陷或撑爆。
            previewCard.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            previewCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            previewCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            previewCard.bottomAnchor.constraint(equalTo: metaRow.topAnchor, constant: -10),

            imageView.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 10),
            imageView.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -10),
            imageView.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 10),
            imageView.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -10),
            textScrollView.topAnchor.constraint(equalTo: previewCard.topAnchor),
            textScrollView.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor),
            textScrollView.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor),
            textScrollView.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor),
            emptyHint.centerXAnchor.constraint(equalTo: previewCard.centerXAnchor),
            emptyHint.centerYAnchor.constraint(equalTo: previewCard.centerYAnchor),
        ])
    }

    @objc private func primaryClicked() { onPrimaryAction?() }
    @objc private func pinClicked() { onPin?() }
    @objc private func deleteClicked() { onDelete?() }
}

/// 方案 1 品牌蓝主按钮：白色文字 + 半透明白底圆角键帽胶囊内嵌原生 SF Symbol `return` 矢量图标。
@MainActor
private final class HistoryPrimaryActionButton: NSControl {
    var onClick: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "复制")
    private let keycapView = NSView()
    private let iconView = NSImageView()
    private var isPressed = false {
        didSet { updateBackground() }
    }

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1.0 : 0.45
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        updateBackground()

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        keycapView.wantsLayer = true
        keycapView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
        keycapView.layer?.cornerRadius = 5
        keycapView.translatesAutoresizingMaskIntoConstraints = false

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let returnImage = NSImage(systemSymbolName: "return", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
        iconView.image = returnImage
        iconView.contentTintColor = .white
        iconView.translatesAutoresizingMaskIntoConstraints = false
        keycapView.addSubview(iconView)

        let stack = NSStackView(views: [titleLabel, keycapView])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            keycapView.widthAnchor.constraint(equalToConstant: 20),
            keycapView.heightAnchor.constraint(equalToConstant: 18),
            iconView.centerXAnchor.constraint(equalTo: keycapView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: keycapView.centerYAnchor),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTitle(_ title: String) {
        titleLabel.stringValue = title
        setAccessibilityLabel(title)
    }

    private func updateBackground() {
        layer?.backgroundColor = (isPressed
            ? Theme.accent.blended(withFraction: 0.18, of: .black) ?? Theme.accent
            : Theme.accent).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        if inside {
            onClick?()
        }
    }
}

/// 降采样解码预览图：直接从磁盘 URL 流式降采样，不把原图 PNG 读入内存，
/// 并按屏幕倍率计算逻辑点尺寸，避免 4K 原图拉高面板峰值或撑爆布局。
enum HistoryImageDecoder {
    static func makePreviewImage(
        at url: URL,
        maxPixelSize: Int,
        backingScale: CGFloat
    ) -> NSImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: false,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let scale = max(1, backingScale)
            let logicalSize = NSSize(
                width: CGFloat(cgImage.width) / scale,
                height: CGFloat(cgImage.height) / scale)
            return NSImage(cgImage: cgImage, size: logicalSize)
        }
    }
}

enum RelativeTime {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func string(from date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        switch seconds {
        case ..<60: return "刚刚"
        case ..<3600: return "\(Int(seconds / 60)) 分钟前"
        case ..<86_400: return "\(Int(seconds / 3600)) 小时前"
        case ..<604_800: return "\(Int(seconds / 86_400)) 天前"
        default:
            return dateFormatter.string(from: date)
        }
    }
}
