import AppKit
import ClipinCore

/// 编辑器紧凑工具栏：两行主次分明（416 × 62pt：第一行 36pt、第二行 26pt / 单行 36pt）。
/// 第一行：选择 + 形状（矩形/圆角矩形/聚光灯）+ 箭头/直线/波浪线 + 画笔 + 文字 + 编号 + 矩形马赛克
///         | 撤销/重做 | 复制/贴图/保存（无“完成”与“取消”按钮，回车完成、Esc 取消）。
/// 第二行：子样式（形状/线条/马赛克）+ 紧凑色点 + 自定义色 + 迷你参数滑杆。
@MainActor
final class EditorToolbarPanel: NSPanel {
    var onTool: ((EditorTool) -> Void)?
    var onColor: ((AnnotationColor) -> Void)?
    var onCustomColor: (() -> Void)?
    var onParameter: ((CGFloat) -> Void)?
    var onShapeKind: ((ShapeKind) -> Void)?
    var onArrowStyle: ((ArrowStyle) -> Void)?
    var onMosaicStyle: ((MosaicStyle) -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onCopy: (() -> Void)?
    var onPin: (() -> Void)?
    var onSave: (() -> Void)?

    private let surfaceView = ToolbarSurfaceView()
    private var toolButtons: [EditorTool: NSButton] = [:]
    private var shapeToolButton: NSButton?
    private var arrowToolButton: NSButton?
    private var mosaicToolButton: NSButton?
    private var shapeStyleButtons: [ShapeKind: NSButton] = [:]
    private var arrowStyleButtons: [ArrowStyle: NSButton] = [:]
    private var mosaicStyleButtons: [MosaicStyle: NSButton] = [:]
    private var styleSeparator: NSBox?
    private var colorDots: [ColorDotView] = []
    private var customColorButton: NSButton?
    private var paramSeparator: NSBox?
    private var undoButton: NSButton?
    private var redoButton: NSButton?
    private var parameterSlider: NSSlider?
    private var parameterLabel: NSTextField?
    private var secondRowViews: [NSView] = []
    private(set) var showsSecondRow = true

    static let rowOneHeight: CGFloat = 36
    static let rowTwoHeight: CGFloat = 26
    static let width: CGFloat = 416

    var toolbarSize: CGSize {
        CGSize(width: Self.width,
               height: Self.rowOneHeight + (showsSecondRow ? Self.rowTwoHeight : 0))
    }

    init() {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: Self.width,
                                height: Self.rowOneHeight + Self.rowTwoHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        animationBehavior = .none
        isReleasedWhenClosed = false
        buildContent()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // MARK: - 构建

    private func buildContent() {
        contentView = surfaceView
        buildFirstRow()
        buildSecondRow()
        layoutRows()
    }

    private func buildFirstRow() {
        let tools: [(EditorTool, String, String)] = [
            (.select, "cursorarrow", "选择/移动 (V)"),
            (.rectangle, "rectangle", "形状 / 聚光灯 (R/O)"),
            (.arrow, "arrow.up.right", "箭头 / 直线 / 波浪线 (A)"),
            (.brush, "pencil.tip", "画笔 (P)"),
            (.text, "textformat", "文字 (T)"),
            (.badge, "1.circle", "编号 (N)"),
            (.mosaic, "square.grid.3x3.fill", "矩形马赛克 (M)"),
        ]
        var x: CGFloat = 10
        let y = Self.rowTwoHeight + 4
        for (tool, symbol, tip) in tools {
            let button = iconButton(symbol: symbol, tooltip: tip, pointSize: 14.5)
            button.frame = CGRect(x: x, y: y, width: 28, height: 28)
            button.target = self
            button.action = #selector(toolClicked(_:))
            button.tag = EditorTool.allCases.firstIndex(of: tool) ?? 0
            surfaceView.addSubview(button)
            toolButtons[tool] = button
            if tool == .rectangle { shapeToolButton = button }
            if tool == .arrow { arrowToolButton = button }
            if tool == .mosaic { mosaicToolButton = button }
            x += 31
        }
        x += 3
        addSeparator(x: x, y: y + 5, height: 18)
        x += 7
        let undo = iconButton(symbol: "arrow.uturn.backward", tooltip: "撤销 (⌘Z)", pointSize: 14.5)
        undo.frame = CGRect(x: x, y: y, width: 28, height: 28)
        undo.target = self
        undo.action = #selector(undoClicked)
        surfaceView.addSubview(undo)
        undoButton = undo
        x += 31
        let redo = iconButton(symbol: "arrow.uturn.forward", tooltip: "重做 (⇧⌘Z)", pointSize: 14.5)
        redo.frame = CGRect(x: x, y: y, width: 28, height: 28)
        redo.target = self
        redo.action = #selector(redoClicked)
        surfaceView.addSubview(redo)
        redoButton = redo
        x += 34
        addSeparator(x: x, y: y + 5, height: 18)
        x += 7
        let actions: [(String, String, Selector)] = [
            ("pin", "贴图", #selector(pinClicked)),
            ("square.and.arrow.down", "保存 PNG", #selector(saveClicked)),
            ("doc.on.doc", "复制 (Enter)", #selector(copyClicked)),
        ]
        for (symbol, tip, action) in actions {
            let button = iconButton(symbol: symbol, tooltip: tip, pointSize: 14.5)
            button.frame = CGRect(x: x, y: y, width: 28, height: 28)
            button.target = self
            button.action = action
            surfaceView.addSubview(button)
            x += 31
        }
    }

    private func buildSecondRow() {
        let shapeItems: [(ShapeKind, String)] = [
            (.rectangle, "矩形"),
            (.roundedRectangle, "圆角矩形"),
            (.spotlight, "聚光灯（高亮框外压暗）"),
        ]
        for (index, item) in shapeItems.enumerated() {
            let button = iconButton(image: Self.shapeIcon(for: item.0), tooltip: item.1)
            button.target = self
            button.action = #selector(shapeKindClicked(_:))
            button.tag = index
            surfaceView.addSubview(button)
            shapeStyleButtons[item.0] = button
            secondRowViews.append(button)
        }

        let arrowItems: [(ArrowStyle, String)] = [
            (.tapered, "锥形实心箭头"),
            (.filled, "直杆实心箭头"),
            (.line, "简洁折线箭头"),
            (.straight, "直线"),
            (.wavy, "波浪线"),
        ]
        for (index, item) in arrowItems.enumerated() {
            let button = iconButton(image: Self.arrowIcon(for: item.0), tooltip: item.1)
            button.target = self
            button.action = #selector(arrowStyleClicked(_:))
            button.tag = index
            surfaceView.addSubview(button)
            arrowStyleButtons[item.0] = button
            secondRowViews.append(button)
        }

        let mosaicItems: [(MosaicStyle, String)] = [
            (.pixel, "像素方块"),
            (.blur, "高斯模糊"),
            (.solid, "纯色遮挡"),
        ]
        for (index, item) in mosaicItems.enumerated() {
            let button = iconButton(image: Self.mosaicIcon(for: item.0), tooltip: item.1)
            button.target = self
            button.action = #selector(mosaicStyleClicked(_:))
            button.tag = index
            surfaceView.addSubview(button)
            mosaicStyleButtons[item.0] = button
            secondRowViews.append(button)
        }

        let styleSep = makeSeparator(height: 14)
        surfaceView.addSubview(styleSep)
        styleSeparator = styleSep
        secondRowViews.append(styleSep)

        let colorNames = ["红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "黑色", "白色"]
        for (index, color) in AnnotationColor.palette.enumerated() {
            let dot = ColorDotView(
                color: color,
                name: index < colorNames.count ? colorNames[index] : "颜色")
            dot.onClick = { [weak self] in self?.onColor?(color) }
            surfaceView.addSubview(dot)
            colorDots.append(dot)
            secondRowViews.append(dot)
        }

        let custom = iconButton(symbol: "eyedropper", tooltip: "自定义颜色", pointSize: 11.5)
        custom.target = self
        custom.action = #selector(customColorClicked)
        surfaceView.addSubview(custom)
        customColorButton = custom
        secondRowViews.append(custom)

        let paramSep = makeSeparator(height: 12)
        surfaceView.addSubview(paramSep)
        paramSeparator = paramSep
        secondRowViews.append(paramSep)

        let label = NSTextField(labelWithString: "线宽")
        label.font = NSFont.systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        surfaceView.addSubview(label)
        parameterLabel = label
        secondRowViews.append(label)

        let slider = NSSlider(value: 3, minValue: 1, maxValue: 12,
                              target: self, action: #selector(parameterChanged(_:)))
        slider.controlSize = .mini
        slider.setAccessibilityLabel("工具参数")
        surfaceView.addSubview(slider)
        parameterSlider = slider
        secondRowViews.append(slider)
    }

    private func layoutRows() {
        surfaceView.frame = CGRect(origin: .zero, size: toolbarSize)
        if !showsSecondRow {
            for view in secondRowViews { view.isHidden = true }
        }
        let rowOneY: CGFloat = (showsSecondRow ? Self.rowTwoHeight : 0) + 4
        for subview in surfaceView.subviews where !secondRowViews.contains(subview) {
            subview.frame.origin.y = subview is NSBox ? rowOneY + 5 : rowOneY
        }
    }

    private func layoutSecondRow(for tool: EditorTool, preferences: EditorPreferences) {
        guard showsSecondRow else { return }
        let isShape = tool == .rectangle || tool == .ellipse
        let isArrow = tool == .arrow
        let isMosaic = tool == .mosaic
        let showStyles = isShape || isArrow || isMosaic
        let showColor = !(isShape && preferences.shapeKind == .spotlight)
            && !(isMosaic && preferences.mosaicStyle != .solid)

        var x: CGFloat = 10
        for kind in ShapeKind.allCases {
            if let button = shapeStyleButtons[kind] {
                button.isHidden = !isShape
                if isShape {
                    button.frame = CGRect(x: x, y: 3, width: 20, height: 20)
                    x += 22
                }
            }
        }
        for style in ArrowStyle.allCases {
            if let button = arrowStyleButtons[style] {
                button.isHidden = !isArrow
                if isArrow {
                    button.frame = CGRect(x: x, y: 3, width: 20, height: 20)
                    x += 21
                }
            }
        }
        for style in MosaicStyle.allCases {
            if let button = mosaicStyleButtons[style] {
                button.isHidden = !isMosaic
                if isMosaic {
                    button.frame = CGRect(x: x, y: 3, width: 20, height: 20)
                    x += 22
                }
            }
        }
        styleSeparator?.isHidden = !showStyles
        if showStyles {
            x += 2
            styleSeparator?.frame = CGRect(x: x, y: 7, width: 1, height: 12)
            x += 6
        }

        for dot in colorDots {
            dot.isHidden = !showColor
            if showColor {
                dot.frame = CGRect(x: x, y: 6.5, width: 13, height: 13)
                x += 16
            }
        }
        customColorButton?.isHidden = !showColor
        if showColor {
            customColorButton?.frame = CGRect(x: x, y: 3, width: 18, height: 20)
            x += 21
        }

        let showSlider = !(isMosaic && preferences.mosaicStyle == .solid)
        paramSeparator?.isHidden = !(showColor && showSlider)
        if showColor && showSlider {
            paramSeparator?.frame = CGRect(x: x, y: 7, width: 1, height: 12)
            x += 6
        }

        parameterLabel?.isHidden = !showSlider
        parameterSlider?.isHidden = !showSlider
        if showSlider {
            parameterLabel?.frame = CGRect(x: x, y: 6, width: 24, height: 14)
            x += 26
            let sliderWidth = max(62, Self.width - x - 10)
            parameterSlider?.frame = CGRect(x: x, y: 5, width: sliderWidth, height: 16)
        }
    }

    private func makeSeparator(height: CGFloat) -> NSBox {
        let separator = NSBox()
        separator.boxType = .separator
        separator.frame = CGRect(x: 0, y: 0, width: 1, height: height)
        return separator
    }

    private func addSeparator(x: CGFloat, y: CGFloat, height: CGFloat) {
        let separator = makeSeparator(height: height)
        separator.frame.origin = CGPoint(x: x, y: y)
        surfaceView.addSubview(separator)
    }

    private func iconButton(symbol: String, tooltip: String, pointSize: CGFloat = 12.5) -> NSButton {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(config)
        return iconButton(image: image, tooltip: tooltip)
    }

    private func iconButton(image: NSImage?, tooltip: String) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.image = image
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = .labelColor
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        return button
    }

    // MARK: - 状态刷新

    func refresh(state: EditorState, preferences: EditorPreferences) {
        let isShapeTool = state.currentTool == .rectangle || state.currentTool == .ellipse
        for (tool, button) in toolButtons {
            let selected = tool == .rectangle ? isShapeTool : tool == state.currentTool
            applyHighlight(button, selected: selected)
        }
        shapeToolButton?.image = Self.shapeIcon(for: preferences.shapeKind)
        arrowToolButton?.image = Self.arrowIcon(for: preferences.arrowStyle)
        mosaicToolButton?.image = Self.mosaicIcon(for: preferences.mosaicStyle)

        for (kind, button) in shapeStyleButtons {
            applyHighlight(button, selected: kind == preferences.shapeKind)
        }
        for (style, button) in arrowStyleButtons {
            applyHighlight(button, selected: style == preferences.arrowStyle)
        }
        for (style, button) in mosaicStyleButtons {
            applyHighlight(button, selected: style == preferences.mosaicStyle)
        }

        undoButton?.isEnabled = state.canUndo
        redoButton?.isEnabled = state.canRedo
        for dot in colorDots {
            dot.isSelected = dot.color == state.currentColor
            dot.needsDisplay = true
        }
        let showRow = state.currentTool != .select
        if showRow != showsSecondRow {
            showsSecondRow = showRow
            layoutRows()
        }
        layoutSecondRow(for: state.currentTool, preferences: preferences)
        configureParameter(for: state.currentTool, preferences: preferences)
    }

    private func applyHighlight(_ button: NSButton, selected: Bool) {
        if selected {
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.16).cgColor
        } else if button.wantsLayer {
            button.layer?.backgroundColor = nil
            button.wantsLayer = false
        }
        button.contentTintColor = selected ? Theme.accent : .labelColor
    }

    private func configureParameter(for tool: EditorTool, preferences: EditorPreferences) {
        guard let slider = parameterSlider, let label = parameterLabel else { return }
        switch tool {
        case .rectangle, .ellipse:
            if preferences.shapeKind == .spotlight {
                label.stringValue = "暗度"
                slider.minValue = 0.25; slider.maxValue = 0.80
                slider.doubleValue = Double(preferences.spotlightDimAlpha)
            } else {
                label.stringValue = "线宽"
                slider.minValue = 1; slider.maxValue = 12
                slider.doubleValue = Double(preferences.lineWidth)
            }
        case .arrow, .brush:
            label.stringValue = "线宽"
            slider.minValue = 1; slider.maxValue = 12
            slider.doubleValue = Double(preferences.lineWidth)
        case .text:
            label.stringValue = "字号"
            slider.minValue = 12; slider.maxValue = 48
            slider.doubleValue = Double(preferences.fontSize)
        case .badge:
            label.stringValue = "编号"
            slider.minValue = 20; slider.maxValue = 48
            slider.doubleValue = Double(preferences.badgeSize)
        case .mosaic:
            label.stringValue = "强度"
            slider.minValue = 6; slider.maxValue = 32
            slider.doubleValue = Double(preferences.mosaicStrength)
        case .select:
            break
        }
    }

    // MARK: - 自绘模板图标（静态缓存，避免每次打开编辑器与刷新工具栏重复重绘）

    private static let cachedShapeIcons: [ShapeKind: NSImage] = Dictionary(
        uniqueKeysWithValues: ShapeKind.allCases.map { ($0, buildShapeIcon(for: $0)) })
    private static let cachedArrowIcons: [ArrowStyle: NSImage] = Dictionary(
        uniqueKeysWithValues: ArrowStyle.allCases.map { ($0, buildArrowIcon(for: $0)) })
    private static let cachedMosaicIcons: [MosaicStyle: NSImage] = Dictionary(
        uniqueKeysWithValues: MosaicStyle.allCases.map { ($0, buildMosaicIcon(for: $0)) })

    private static func shapeIcon(for kind: ShapeKind) -> NSImage {
        cachedShapeIcons[kind] ?? buildShapeIcon(for: kind)
    }

    private static func arrowIcon(for style: ArrowStyle) -> NSImage {
        cachedArrowIcons[style] ?? buildArrowIcon(for: style)
    }

    private static func mosaicIcon(for style: MosaicStyle) -> NSImage {
        cachedMosaicIcons[style] ?? buildMosaicIcon(for: style)
    }

    private static func buildShapeIcon(for kind: ShapeKind) -> NSImage {
        let size = NSSize(width: 15, height: 15)
        let image = NSImage(size: size, flipped: false) { _ in
            let rect = CGRect(x: 2, y: 3, width: 11, height: 9)
            switch kind {
            case .rectangle:
                NSColor.labelColor.setStroke()
                let path = NSBezierPath(rect: rect)
                path.lineWidth = 1.4
                path.stroke()
            case .roundedRectangle:
                NSColor.labelColor.setStroke()
                let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
                path.lineWidth = 1.4
                path.stroke()
            case .spotlight:
                let outer = NSBezierPath(
                    roundedRect: CGRect(x: 1.5, y: 1.5, width: 12, height: 12),
                    xRadius: 2.5, yRadius: 2.5)
                let inner = NSBezierPath(
                    roundedRect: CGRect(x: 4.5, y: 4.5, width: 6, height: 6),
                    xRadius: 1.5, yRadius: 1.5)
                outer.append(inner)
                outer.windingRule = .evenOdd
                NSColor.labelColor.setFill()
                outer.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func buildArrowIcon(for style: ArrowStyle) -> NSImage {
        let size = NSSize(width: 15, height: 15)
        let image = NSImage(size: size, flipped: false) { _ in
            let start = CGPoint(x: 2.5, y: 2.5)
            let end = CGPoint(x: 12.5, y: 12.5)
            switch style {
            case .tapered:
                let path = NSBezierPath()
                path.move(to: start)
                path.line(to: CGPoint(x: 8.6, y: 10.1))
                path.line(to: CGPoint(x: 6.4, y: 11.4))
                path.line(to: end)
                path.line(to: CGPoint(x: 11.4, y: 6.4))
                path.line(to: CGPoint(x: 10.1, y: 8.6))
                path.close()
                NSColor.labelColor.setFill()
                path.fill()
            case .filled:
                NSColor.labelColor.setStroke()
                let shaft = NSBezierPath()
                shaft.move(to: start)
                shaft.line(to: CGPoint(x: 9.2, y: 9.2))
                shaft.lineWidth = 1.6
                shaft.lineCapStyle = .round
                shaft.stroke()
                let head = NSBezierPath()
                head.move(to: end)
                head.line(to: CGPoint(x: 7.2, y: 11.2))
                head.line(to: CGPoint(x: 11.2, y: 7.2))
                head.close()
                NSColor.labelColor.setFill()
                head.fill()
            case .line:
                NSColor.labelColor.setStroke()
                let path = NSBezierPath()
                path.move(to: start)
                path.line(to: end)
                path.move(to: CGPoint(x: 7.2, y: 12.5))
                path.line(to: end)
                path.line(to: CGPoint(x: 12.5, y: 7.2))
                path.lineWidth = 1.4
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            case .straight:
                NSColor.labelColor.setStroke()
                let path = NSBezierPath()
                path.move(to: start)
                path.line(to: end)
                path.lineWidth = 1.6
                path.lineCapStyle = .round
                path.stroke()
            case .wavy:
                NSColor.labelColor.setStroke()
                let path = NSBezierPath()
                path.move(to: CGPoint(x: 1.5, y: 7.5))
                for step in 1...12 {
                    let x = 1.5 + CGFloat(step)
                    let y = 7.5 + sin(CGFloat(step) * .pi / 3) * 2.4
                    path.line(to: CGPoint(x: x, y: y))
                }
                path.lineWidth = 1.4
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func buildMosaicIcon(for style: MosaicStyle) -> NSImage {
        let size = NSSize(width: 15, height: 15)
        let image = NSImage(size: size, flipped: false) { _ in
            switch style {
            case .pixel:
                for row in 0..<3 {
                    for col in 0..<3 {
                        let alpha: CGFloat = (row + col).isMultiple(of: 2) ? 1.0 : 0.35
                        NSColor.labelColor.withAlphaComponent(alpha).setFill()
                        NSBezierPath(rect: CGRect(
                            x: 2 + CGFloat(col) * 3.7,
                            y: 2 + CGFloat(row) * 3.7,
                            width: 3.3, height: 3.3)).fill()
                    }
                }
            case .blur:
                NSColor.labelColor.setStroke()
                let outer = NSBezierPath(ovalIn: CGRect(x: 2.5, y: 2.5, width: 10, height: 10))
                outer.lineWidth = 1.2
                outer.setLineDash([2, 1.5], count: 2, phase: 0)
                outer.stroke()
                NSColor.labelColor.withAlphaComponent(0.45).setFill()
                NSBezierPath(ovalIn: CGRect(x: 5.2, y: 5.2, width: 4.6, height: 4.6)).fill()
            case .solid:
                NSColor.labelColor.setFill()
                NSBezierPath(
                    roundedRect: CGRect(x: 2, y: 3, width: 11, height: 9),
                    xRadius: 2, yRadius: 2).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - 动作

    @objc private func toolClicked(_ sender: NSButton) {
        guard EditorTool.allCases.indices.contains(sender.tag) else { return }
        onTool?(EditorTool.allCases[sender.tag])
    }
    @objc private func shapeKindClicked(_ sender: NSButton) {
        guard ShapeKind.allCases.indices.contains(sender.tag) else { return }
        onShapeKind?(ShapeKind.allCases[sender.tag])
    }
    @objc private func arrowStyleClicked(_ sender: NSButton) {
        guard ArrowStyle.allCases.indices.contains(sender.tag) else { return }
        onArrowStyle?(ArrowStyle.allCases[sender.tag])
    }
    @objc private func mosaicStyleClicked(_ sender: NSButton) {
        guard MosaicStyle.allCases.indices.contains(sender.tag) else { return }
        onMosaicStyle?(MosaicStyle.allCases[sender.tag])
    }
    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
    @objc private func copyClicked() { onCopy?() }
    @objc private func pinClicked() { onPin?() }
    @objc private func saveClicked() { onSave?() }
    @objc private func customColorClicked() { onCustomColor?() }
    @objc private func parameterChanged(_ sender: NSSlider) {
        onParameter?(CGFloat(sender.doubleValue))
    }
}

/// 紧凑常用色圆点（14×14）。
@MainActor
final class ColorDotView: NSView {
    let color: AnnotationColor
    var isSelected = false
    var onClick: (() -> Void)?

    init(color: AnnotationColor, name: String) {
        self.color = color
        super.init(frame: .zero)
        toolTip = name
        setAccessibilityLabel(name)
        setAccessibilityRole(.button)
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 36 {
            onClick?()
        } else {
            super.keyDown(with: event)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 2)
        color.nsColor.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor.black.withAlphaComponent(0.18).setStroke()
        let outline = NSBezierPath(ovalIn: rect)
        outline.lineWidth = 0.75
        outline.stroke()
        if isSelected {
            Theme.accent.setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

/// 轻量工具栏底板：自适应深浅色半透明圆角底 + 细描边，
/// 替代 NSVisualEffectView 实时 behindWindow 毛玻璃以消除 GPU Backdrop 峰值。
@MainActor
private final class ToolbarSurfaceView: NSView {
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
            ? NSColor(srgbRed: 38 / 255, green: 38 / 255, blue: 42 / 255, alpha: 0.96)
            : NSColor(srgbRed: 252 / 255, green: 252 / 255, blue: 254 / 255, alpha: 0.97)).cgColor
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
    }
}
