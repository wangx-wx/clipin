import AppKit
import ClipinCore

/// 菜单栏“贴图”子菜单动作。
enum PinMenuAction {
    case close(UUID)
    case closeAll
}

/// 贴图管理器：多张独立面板的集合与三处来源接入。
/// 原图 PNG 数据只在内存保留供保存，退出不落盘、不恢复。
@MainActor
final class PinManager {
    private(set) var collection = PinCollection()
    private var controllers: [UUID: PinPanelController] = [:]
    private var originalData: [UUID: Data] = [:]
    private var originalText: [UUID: String] = [:]
    var onChange: (() -> Void)?
    /// 右键编辑请求：贴图 id、原图 PNG、当前 frame。由 AppDelegate 打开编辑器。
    var onEditRequest: ((UUID, Data, CGRect) -> Void)?

    /// 最近 10 次截图的原选区位置（按内容哈希索引，约 800B，退出清空）：
    /// 连按 ⌥3 顺延贴出或从剪切板历史贴图时，均可精准贴回各自当初截图的原位置。
    private var recentCaptureFrames: [String: CGRect] = [:]
    private var recentCaptureOrder: [String] = []
    private static let maxCaptureFrameHistory = 10
    private var lastCapture: (frame: CGRect, pixelWidth: Int, pixelHeight: Int)?

    func noteCapture(frame: CGRect, pixelWidth: Int, pixelHeight: Int) {
        lastCapture = (frame, pixelWidth, pixelHeight)
    }

    /// 直接以导出 PNG 的内容哈希与真实像素尺寸记录截图原位，保留最近 10 条。
    func noteCapture(frame: CGRect, pngData: Data) {
        let key = "img:\(ContentHash.sha256Hex(pngData))"
        recentCaptureFrames[key] = frame
        recentCaptureOrder.removeAll { $0 == key }
        recentCaptureOrder.append(key)
        if recentCaptureOrder.count > Self.maxCaptureFrameHistory {
            let removed = recentCaptureOrder.removeFirst()
            recentCaptureFrames.removeValue(forKey: removed)
        }
        guard let rep = NSBitmapImageRep(data: pngData),
              rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return }
        lastCapture = (frame, rep.pixelsWide, rep.pixelsHigh)
    }

    var pins: [PinState] { collection.pins }

    // MARK: - 来源

    /// 贴出剪切板当前图片或纯文本；无可用内容返回 false 由调用方温和提示。
    /// 若最新内容已在屏幕上贴出：优先通过 `fallbackImageProvider` 顺延贴出剪切板历史中
    /// 最近一张尚未贴出的图片；若历史图片已全部贴出，再置顶已有贴图，不重复新建。
    @discardableResult
    func pinFromPasteboard(
        fallbackImageProvider: ((Set<String>) -> (data: Data, contentKey: String)?)? = nil
    ) -> Bool {
        let pasteboard = NSPasteboard.general
        if let png = pasteboard.data(forType: .png) {
            let key = "img:\(ContentHash.sha256Hex(png))"
            if collection.pin(forContentKey: key) != nil {
                if pinNextFallbackImage(using: fallbackImageProvider) { return true }
                return focusExistingPin(forContentKey: key)
            }
            return pin(
                pngData: png,
                preferredFrame: matchingCaptureFrame(for: png),
                contentKey: key)
        }
        if let tiff = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let key = "img:\(ContentHash.sha256Hex(png))"
            if collection.pin(forContentKey: key) != nil {
                if pinNextFallbackImage(using: fallbackImageProvider) { return true }
                return focusExistingPin(forContentKey: key)
            }
            return pin(pngData: png, contentKey: key)
        }
        if let text = pasteboard.string(forType: .string) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let key = "txt:\(ContentHash.sha256Hex(Data(trimmed.utf8)))"
                if collection.pin(forContentKey: key) != nil {
                    if pinNextFallbackImage(using: fallbackImageProvider) { return true }
                    return focusExistingPin(forContentKey: key)
                }
                return pin(text: text, contentKey: key)
            }
        }
        return false
    }

    private func pinNextFallbackImage(
        using provider: ((Set<String>) -> (data: Data, contentKey: String)?)?
    ) -> Bool {
        guard let provider else { return false }
        let pinnedKeys = Set(collection.pins.compactMap(\.contentKey))
        guard let next = provider(pinnedKeys) else { return false }
        return pin(pngData: next.data, contentKey: next.contentKey)
    }

    private func focusExistingPin(forContentKey key: String) -> Bool {
        guard let existing = collection.pin(forContentKey: key),
              let controller = controllers[existing.id]
        else { return false }
        controller.show()
        return true
    }

    /// 贴出纯文本内容（只渲染文本本身，不附带多余标题或提示）。
    @discardableResult
    func pin(text: String, contentKey: String? = nil) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let pngData = Self.renderTextPNG(trimmed)
        else { return false }
        let beforeIDs = Set(collection.pins.map(\.id))
        guard pin(pngData: pngData, contentKey: contentKey) else { return false }
        if let newPin = collection.pins.first(where: { !beforeIDs.contains($0.id) }) {
            originalText[newPin.id] = text
        }
        return true
    }

    private static func renderTextPNG(_ text: String) -> Data? {
        let scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2
        let padding: CGFloat = 14
        let maxTextWidth: CGFloat = 480
        let maxTextHeight: CGFloat = 600
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bgColor = isDark
            ? NSColor(srgbRed: 34 / 255, green: 34 / 255, blue: 38 / 255, alpha: 1)
            : NSColor.white
        let fgColor = isDark
            ? NSColor(srgbRed: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
            : NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
        let borderColor = isDark
            ? NSColor.white.withAlphaComponent(0.14)
            : NSColor.black.withAlphaComponent(0.10)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 3
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: fgColor,
            .paragraphStyle: paragraph,
        ]
        let nsText = text as NSString
        let measured = nsText.boundingRect(
            with: CGSize(width: maxTextWidth, height: maxTextHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes)
        let textWidth = ceil(max(24, min(maxTextWidth, measured.width)))
        let textHeight = ceil(max(20, min(maxTextHeight, measured.height)))
        let cardSize = CGSize(width: textWidth + padding * 2, height: textHeight + padding * 2)
        let pixelWidth = max(1, Int((cardSize.width * scale).rounded()))
        let pixelHeight = max(1, Int((cardSize.height * scale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let transform = NSAffineTransform()
        transform.scale(by: scale)
        transform.concat()

        let cardRect = CGRect(origin: .zero, size: cardSize)
        bgColor.setFill()
        NSBezierPath(rect: cardRect).fill()
        borderColor.setStroke()
        let border = NSBezierPath(rect: cardRect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        let textRect = CGRect(x: padding, y: padding, width: textWidth, height: textHeight)
        nsText.draw(
            with: textRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
            attributes: attributes)

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// 剪切板图片与最近一次快速截图像素吻合时，返回原选区 frame。
    private func matchingCaptureFrame(for pngData: Data) -> CGRect? {
        guard let lastCapture,
              let rep = NSBitmapImageRep(data: pngData),
              rep.pixelsWide == lastCapture.pixelWidth,
              rep.pixelsHigh == lastCapture.pixelHeight
        else { return nil }
        return lastCapture.frame
    }

    /// 贴一张 PNG（编辑器完成、历史图片共用）。
    /// preferredFrame 非空时贴在该位置；否则若 contentKey 命中最近 10 次截图记录，同样贴回原位；其余居中。
    @discardableResult
    func pin(
        pngData: Data,
        preferredFrame: CGRect? = nil,
        contentKey: String? = nil
    ) -> Bool {
        guard let rep = NSBitmapImageRep(data: pngData),
              rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return false }
        let resolvedPreferredFrame = preferredFrame
            ?? contentKey.flatMap { recentCaptureFrames[$0] }
        let screen = resolvedPreferredFrame.flatMap { frame in
            NSScreen.screens.first {
                $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
            }
        } ?? Self.screenUnderMouse() ?? NSScreen.main
        guard let screen else { return false }
        let frame: CGRect
        if let resolvedPreferredFrame {
            frame = PinGeometry.frame(
                preferred: resolvedPreferredFrame, visibleFrame: screen.visibleFrame)
        } else {
            var centered = PinGeometry.initialFrame(
                pixelSize: CGSize(width: rep.pixelsWide, height: rep.pixelsHigh),
                backingScale: screen.backingScaleFactor,
                visibleFrame: screen.visibleFrame)
            // 多张时阶梯错开，避免完全重叠。
            let offset = CGFloat(collection.pins.count % 5) * 24
            centered.origin.x += offset
            centered.origin.y -= offset
            frame = PinGeometry.clampedOrigin(
                frame: centered, visibleFrame: screen.visibleFrame)
        }

        let state = collection.add(
            frame: frame,
            pixelWidth: rep.pixelsWide, pixelHeight: rep.pixelsHigh,
            contentKey: contentKey)
        originalData[state.id] = pngData
        let id = state.id
        let controller = PinPanelController(
            state: state, pngData: pngData,
            callbacks: .init(
                onFrameChange: { [weak self] frame in
                    self?.collection.updateFrame(frame, id: id)
                },
                onOpacityChange: { [weak self] opacity in
                    self?.collection.setOpacity(opacity, id: id)
                },
                onEdit: { [weak self] in self?.requestEdit(id: id) },
                onToggleShadow: { [weak self] in
                    self?.toggleShadow(id: id)
                },
                onClose: { [weak self] in self?.close(id: id) },
                onCloseAll: { [weak self] in self?.closeAll() },
                onCopy: { [weak self] in self?.copy(id: id) },
                onSave: { [weak self] in self?.save(id: id) }))
        controllers[id] = controller
        controller.show()
        // 超出最大贴图数量时自动关闭最早贴图，防止多张大图无界累积内存。
        for evictedID in collection.trimToMaxCount() {
            close(id: evictedID)
        }
        ClipinLog.info(
            "pin",
            "pinned \(rep.pixelsWide)x\(rep.pixelsHigh) (active=\(collection.pins.count)/\(collection.maxCount))")
        onChange?()
        return true
    }

    // MARK: - 操作

    func handleMenuAction(_ action: PinMenuAction) {
        switch action {
        case .close(let id): close(id: id)
        case .closeAll: closeAll()
        }
    }

    func toggleShadow(id: UUID) {
        let next = !(collection[id]?.hasShadow ?? true)
        collection.setShadow(next, id: id)
        syncController(id: id)
        onChange?()
    }

    /// 右键编辑：收起贴图，把原图与 frame 交给编辑器。
    func requestEdit(id: UUID) {
        guard let data = originalData[id],
              let state = collection[id] else { return }
        controllers[id]?.setEditing(true)
        onEditRequest?(id, data, state.frame)
    }

    /// 编辑结束：回贴新图（或取消时按原图重新解码恢复）并恢复显示。
    func finishEdit(id: UUID, pngData: Data?) {
        if let pngData, let rep = NSBitmapImageRep(data: pngData) {
            originalData[id] = pngData
            collection.updatePixels(
                width: rep.pixelsWide, height: rep.pixelsHigh, id: id)
            controllers[id]?.replaceImage(pngData: pngData)
            controllers[id]?.endEditing(restoringPNGData: nil)
            onChange?()
        } else {
            controllers[id]?.endEditing(restoringPNGData: originalData[id])
        }
    }

    func close(id: UUID) {
        controllers[id]?.closePanel()
        controllers[id] = nil
        originalData[id] = nil
        originalText[id] = nil
        collection.close(id: id)
        onChange?()
    }

    func closeAll() {
        for controller in controllers.values {
            controller.closePanel()
        }
        controllers.removeAll()
        originalData.removeAll()
        originalText.removeAll()
        collection.closeAll()
        onChange?()
    }

    /// 复制内容到剪切板（文本贴图复制回纯文本，图片贴图复制原图 PNG）。
    func copy(id: UUID) {
        if let text = originalText[id] {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return
        }
        guard let data = originalData[id] else { return }
        PNGExport.copyToPasteboard(data)
    }

    /// 保存为 PNG：系统保存面板自选目录、记住上次、原图实际像素。
    func save(id: UUID) {
        guard let data = originalData[id] else { return }
        PNGExport.presentSavePanel(pngData: data, source: "pin")
    }

    private func syncController(id: UUID) {
        guard let state = collection[id] else { return }
        controllers[id]?.apply(state)
    }

    private static func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }
}
