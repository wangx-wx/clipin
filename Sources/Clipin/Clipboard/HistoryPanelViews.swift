import AppKit
import ClipinCore

/// 历史列表行：选中态 accentTint 浅蓝底，圆角内缩。
final class HistoryRowView: NSTableRowView {
    override var isSelected: Bool {
        didSet { needsDisplay = true }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        let rect = bounds.insetBy(dx: 6, dy: 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        Theme.accent.withAlphaComponent(0.14).setFill()
        path.fill()
    }
}

/// 历史列表单元格：36×36 缩略图/文字图标 + 两行文字 + 悬停操作按钮。
/// 配合 NSTableView 复用，只加载可见行缩略图。
final class HistoryCellView: NSTableCellView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("HistoryCell")

    var onCopy: (() -> Void)?
    var onDelete: (() -> Void)?
    var onPin: (() -> Void)?

    private let thumbView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let pinButton = NSButton()
    private let copyButton = NSButton()
    private let deleteButton = NSButton()
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(item: HistoryItem, thumbnailURL: URL?) {
        titleLabel.stringValue = item.summary
        subtitleLabel.stringValue = Self.subtitle(for: item)
        pinButton.isHidden = item.kind != .image
        setButtonsVisible(false)

        if item.kind == .image, let thumbnailURL,
           let image = NSImage(contentsOf: thumbnailURL) {
            thumbView.image = image
            thumbView.contentTintColor = nil
        } else {
            let symbol = item.kind == .image ? "photo" : "text.alignleft"
            thumbView.image = NSImage(
                systemSymbolName: symbol, accessibilityDescription: nil)
            thumbView.contentTintColor = .secondaryLabelColor
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onCopy = nil
        onDelete = nil
        onPin = nil
        thumbView.image = nil
    }

    // MARK: - 悬停按钮

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setButtonsVisible(true)
    }

    override func mouseExited(with event: NSEvent) {
        setButtonsVisible(false)
    }

    private func setButtonsVisible(_ visible: Bool) {
        copyButton.alphaValue = visible ? 1 : 0
        deleteButton.alphaValue = visible ? 1 : 0
        pinButton.alphaValue = visible ? 1 : 0
    }

    // MARK: - 布局

    private func buildLayout() {
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.wantsLayer = true
        thumbView.layer?.cornerRadius = 6
        thumbView.layer?.masksToBounds = true
        thumbView.widthAnchor.constraint(equalToConstant: 36).isActive = true
        thumbView.heightAnchor.constraint(equalToConstant: 36).isActive = true

        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.maximumNumberOfLines = 1

        let textStack = NSStackView(views: [titleLabel, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configureButton(pinButton, symbol: "pin", label: "贴图",
                        action: #selector(pinClicked))
        configureButton(copyButton, symbol: "doc.on.doc", label: "复制",
                        action: #selector(copyClicked))
        configureButton(deleteButton, symbol: "trash", label: "删除",
                        action: #selector(deleteClicked))

        let stack = NSStackView(views: [
            thumbView, textStack, pinButton, copyButton, deleteButton,
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    private func configureButton(
        _ button: NSButton, symbol: String, label: String, action: Selector
    ) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.target = self
        button.action = action
        button.setAccessibilityLabel(label)
        button.toolTip = label
        button.alphaValue = 0
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    @objc private func pinClicked() { onPin?() }
    @objc private func copyClicked() { onCopy?() }
    @objc private func deleteClicked() { onDelete?() }

    // MARK: - 次要文字

    private static func subtitle(for item: HistoryItem) -> String {
        let time = RelativeTime.string(from: item.createdAt)
        let kind = item.kind == .image ? "图片" : "文字"
        if let source = item.sourceAppName, !source.isEmpty {
            return "\(kind) · \(source) · \(time)"
        }
        return "\(kind) · \(time)"
    }
}

enum RelativeTime {
    static func string(from date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        switch seconds {
        case ..<60: return "刚刚"
        case ..<3600: return "\(Int(seconds / 60)) 分钟前"
        case ..<86_400: return "\(Int(seconds / 3600)) 小时前"
        case ..<604_800: return "\(Int(seconds / 86_400)) 天前"
        default:
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: date)
        }
    }
}
