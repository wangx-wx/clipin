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
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
    }
}

/// 方案 B 左侧紧凑列表行：品牌蓝柔和底 + 左侧 3pt 品牌蓝圆角竖条指示。
final class HistoryRowView: NSTableRowView {
    override var isSelected: Bool {
        didSet { needsDisplay = true }
    }

    override func drawSelection(in dirtyRect: NSRect) {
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
    private let primaryButton = NSButton(title: "复制 ↵", target: nil, action: nil)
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
        previewCard.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
    }

    func show(item: HistoryItem?, previewImage: NSImage?, autoPaste: Bool) {
        primaryButton.title = autoPaste ? "粘贴 ↵" : "复制 ↵"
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
            textView.string = item.text ?? ""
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
        previewCard.layer?.borderWidth = 0.5
        previewCard.layer?.masksToBounds = true
        previewCard.translatesAutoresizingMaskIntoConstraints = false

        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.translatesAutoresizingMaskIntoConstraints = false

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
        textScrollView.drawsBackground = false
        textScrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyHint.font = .systemFont(ofSize: 12.5)
        emptyHint.textColor = .tertiaryLabelColor
        emptyHint.alignment = .center
        emptyHint.translatesAutoresizingMaskIntoConstraints = false

        previewCard.addSubview(imageView)
        previewCard.addSubview(textScrollView)
        previewCard.addSubview(emptyHint)

        metaLabel.font = .systemFont(ofSize: 11.5)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail
        sourceLabel.font = .systemFont(ofSize: 11.5)
        sourceLabel.textColor = .tertiaryLabelColor
        sourceLabel.alignment = .right
        sourceLabel.lineBreakMode = .byTruncatingTail

        let metaRow = NSStackView(views: [metaLabel, sourceLabel])
        metaRow.orientation = .horizontal
        metaRow.distribution = .fill
        metaRow.spacing = 8

        primaryButton.bezelStyle = .rounded
        primaryButton.keyEquivalent = ""
        primaryButton.contentTintColor = .white
        primaryButton.wantsLayer = true
        primaryButton.layer?.backgroundColor = Theme.accent.cgColor
        primaryButton.layer?.cornerRadius = 8
        primaryButton.isBordered = false
        primaryButton.font = .systemFont(ofSize: 12.5, weight: .semibold)
        primaryButton.target = self
        primaryButton.action = #selector(primaryClicked)
        primaryButton.heightAnchor.constraint(equalToConstant: 30).isActive = true

        pinButton.bezelStyle = .rounded
        pinButton.font = .systemFont(ofSize: 12.5, weight: .medium)
        pinButton.target = self
        pinButton.action = #selector(pinClicked)
        pinButton.widthAnchor.constraint(equalToConstant: 76).isActive = true
        pinButton.heightAnchor.constraint(equalToConstant: 30).isActive = true

        deleteButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "删除")
        deleteButton.bezelStyle = .rounded
        deleteButton.toolTip = "删除 (⌘⌫)"
        deleteButton.target = self
        deleteButton.action = #selector(deleteClicked)
        deleteButton.widthAnchor.constraint(equalToConstant: 34).isActive = true
        deleteButton.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let actionRow = NSStackView(views: [primaryButton, pinButton, deleteButton])
        actionRow.orientation = .horizontal
        actionRow.spacing = 8

        let stack = NSStackView(views: [previewCard, metaRow, actionRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            previewCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28),
            metaRow.widthAnchor.constraint(equalTo: previewCard.widthAnchor),
            actionRow.widthAnchor.constraint(equalTo: previewCard.widthAnchor),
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

/// 降采样解码预览图：限制最长边 640px，避免把 4K 原图全尺寸解入内存拉高面板峰值。
enum HistoryImageDecoder {
    static func makePreviewImage(from data: Data, maxPixelSize: Int = 640) -> NSImage? {
        let cfData = data as CFData
        guard let source = CGImageSourceCreateWithData(cfData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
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
