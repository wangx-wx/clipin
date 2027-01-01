import CoreGraphics
import Foundation

/// 单张贴图状态：位置/尺寸、透明度、窗口阴影，全部逐张独立。
/// 仅本次运行内有效，不落盘、不做重启恢复。
public struct PinState: Equatable, Identifiable, Sendable {
    public let id: UUID
    /// 菜单里区分多张贴图的序号（本次运行内递增）。
    public let sequence: Int
    /// 原图实际像素尺寸（保存时按此导出，不受显示缩放影响）。
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var frame: CGRect
    /// 窗口阴影开关（右键菜单逐张切换，默认开）。
    public var hasShadow: Bool
    /// 可选内容去重键（如剪切板图片/文本哈希），用于避免连按贴图快捷键重复贴出同一内容。
    public let contentKey: String?
    private var storedOpacity: Double

    public static let opacityRange: ClosedRange<Double> = 0.1...1.0

    public var opacity: Double {
        get { storedOpacity }
        set {
            storedOpacity = min(
                Self.opacityRange.upperBound,
                max(Self.opacityRange.lowerBound, newValue))
        }
    }

    public var title: String {
        "贴图 \(sequence) · \(pixelWidth)×\(pixelHeight)"
    }

    public init(
        id: UUID = UUID(),
        sequence: Int = 1,
        frame: CGRect,
        pixelWidth: Int,
        pixelHeight: Int,
        opacity: Double = 1.0,
        hasShadow: Bool = true,
        contentKey: String? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.frame = frame
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.hasShadow = hasShadow
        self.contentKey = contentKey
        self.storedOpacity = min(
            Self.opacityRange.upperBound,
            max(Self.opacityRange.lowerBound, opacity))
    }
}

/// 贴图集合：多张独立管理，关闭即释放；超过最大数量时由调用方淘汰最早贴图。
public struct PinCollection: Equatable, Sendable {
    public private(set) var pins: [PinState] = []
    public let maxCount: Int
    private var nextSequence = 1

    public init(maxCount: Int = 10) {
        self.maxCount = max(1, maxCount)
    }

    public subscript(id: UUID) -> PinState? {
        pins.first { $0.id == id }
    }

    public func pin(forContentKey key: String) -> PinState? {
        pins.first { $0.contentKey == key }
    }

    @discardableResult
    public mutating func add(
        frame: CGRect, pixelWidth: Int, pixelHeight: Int,
        contentKey: String? = nil
    ) -> PinState {
        let pin = PinState(
            sequence: nextSequence, frame: frame,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            contentKey: contentKey)
        nextSequence += 1
        pins.append(pin)
        return pin
    }

    /// 超出最大贴图数量时淘汰最早贴图，返回被淘汰的 id 列表供管理器释放窗口与数据。
    @discardableResult
    public mutating func trimToMaxCount() -> [UUID] {
        guard pins.count > maxCount else { return [] }
        let overflow = pins.count - maxCount
        let evicted = pins.prefix(overflow).map(\.id)
        pins.removeFirst(overflow)
        return evicted
    }

    public mutating func close(id: UUID) {
        pins.removeAll { $0.id == id }
    }

    public mutating func closeAll() {
        pins.removeAll()
    }

    public mutating func setShadow(_ hasShadow: Bool, id: UUID) {
        update(id: id) { $0.hasShadow = hasShadow }
    }

    /// 右键编辑回贴后更新原图像素尺寸。
    public mutating func updatePixels(
        width: Int, height: Int, id: UUID
    ) {
        update(id: id) {
            $0.pixelWidth = width
            $0.pixelHeight = height
        }
    }

    public mutating func setOpacity(_ opacity: Double, id: UUID) {
        update(id: id) { $0.opacity = opacity }
    }

    public mutating func updateFrame(_ frame: CGRect, id: UUID) {
        update(id: id) { $0.frame = frame }
    }

    private mutating func update(id: UUID, _ mutate: (inout PinState) -> Void) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        mutate(&pins[index])
    }
}

/// 贴图几何纯逻辑（AppKit 全局坐标，左下原点，逻辑点）。
public enum PinGeometry {
    /// 初始尺寸占屏幕可见区域的最大比例。
    public static let maxScreenFraction: CGFloat = 0.8
    /// 滚轮缩放比例范围（相对初始逻辑尺寸）。
    public static let scaleRange: ClosedRange<CGFloat> = 0.1...4.0
    /// 拖动时至少保留在屏幕内的边长。
    public static let minimumVisibleMargin: CGFloat = 48

    /// 原图实际像素 → 初始逻辑尺寸：除以 backingScale，
    /// 超屏等比缩小到可见区域 80% 内，小图不放大，居中放置。
    public static func initialFrame(
        pixelSize: CGSize, backingScale: CGFloat, visibleFrame: CGRect
    ) -> CGRect {
        let scale = max(backingScale, 0.01)
        var size = CGSize(
            width: pixelSize.width / scale, height: pixelSize.height / scale)
        let maxSize = CGSize(
            width: visibleFrame.width * maxScreenFraction,
            height: visibleFrame.height * maxScreenFraction)
        let fit = min(1, min(maxSize.width / max(size.width, 1),
                             maxSize.height / max(size.height, 1)))
        size = CGSize(width: size.width * fit, height: size.height * fit)
        return CGRect(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2,
            width: size.width, height: size.height)
    }

    public static func clampedScale(_ scale: CGFloat) -> CGFloat {
        min(scaleRange.upperBound, max(scaleRange.lowerBound, scale))
    }

    /// 当前缩放比例（当前宽 / 初始逻辑宽）。
    public static func scale(frame: CGRect, baseSize: CGSize) -> CGFloat {
        guard baseSize.width > 0 else { return 1 }
        return frame.width / baseSize.width
    }

    public static func percentText(scale: CGFloat) -> String {
        "\(Int((scale * 100).rounded()))%"
    }

    /// 缩放到目标比例：尺寸 = 初始尺寸 × 钳制后比例，
    /// 锚点在贴图内的相对位置保持不变，宽高比不变。
    public static func frame(
        zooming frame: CGRect, baseSize: CGSize,
        toScale targetScale: CGFloat, anchor: CGPoint
    ) -> CGRect {
        let scale = clampedScale(targetScale)
        let size = CGSize(
            width: baseSize.width * scale, height: baseSize.height * scale)
        let ratioX = frame.width > 0 ? (anchor.x - frame.minX) / frame.width : 0.5
        let ratioY = frame.height > 0 ? (anchor.y - frame.minY) / frame.height : 0.5
        return CGRect(
            x: anchor.x - size.width * ratioX,
            y: anchor.y - size.height * ratioY,
            width: size.width, height: size.height)
    }

    /// 截图原位贴图：直接用选区 frame（位置与逻辑尺寸都不变，
    /// 不居中、不受 80% 上限影响），仅做防拖丢钳制。
    public static func frame(
        preferred: CGRect, visibleFrame: CGRect
    ) -> CGRect {
        clampedOrigin(frame: preferred, visibleFrame: visibleFrame)
    }

    /// 拖动钳制：至少保留 minimumVisibleMargin 在屏幕内，避免拖丢。
    public static func clampedOrigin(
        frame: CGRect, visibleFrame: CGRect
    ) -> CGRect {
        let margin = minimumVisibleMargin
        var result = frame
        result.origin.x = min(
            max(frame.minX, visibleFrame.minX - frame.width + margin),
            visibleFrame.maxX - margin)
        result.origin.y = min(
            max(frame.minY, visibleFrame.minY - frame.height + margin),
            visibleFrame.maxY - margin)
        return result
    }

}
