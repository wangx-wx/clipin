import CoreGraphics
import Foundation

/// 选区拖动手柄：四边、四角、内部、外部。
public enum SelectionHandle: Equatable, Sendable {
    case top, bottom, left, right
    case topLeft, topRight, bottomLeft, bottomRight
    case inside, outside
}

/// 选区几何纯逻辑（AppKit 全局坐标，左下原点，逻辑点）。
/// 快速截图拖拽与 M3 编辑器四边调整共用。
public enum SelectionGeometry {
    /// 选区最小边长（逻辑点），避免误触产生极小截图。
    public static let minimumSize: CGFloat = 4
    /// 边/角命中容差（逻辑点）。
    public static let hitTolerance: CGFloat = 6

    /// 两拖拽点归一化为矩形并钳制在屏幕内，保证最小尺寸。
    public static func normalized(from start: CGPoint, to end: CGPoint, in bounds: CGRect) -> CGRect {
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y))
        return enforcingMinimumSize(clamped(rect, in: bounds), in: bounds)
    }

    public static func clamped(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        let minX = max(bounds.minX, min(rect.minX, bounds.maxX))
        let minY = max(bounds.minY, min(rect.minY, bounds.maxY))
        let maxX = max(bounds.minX, min(rect.maxX, bounds.maxX))
        let maxY = max(bounds.minY, min(rect.maxY, bounds.maxY))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 拖动边/角调整选区：对边（锚点）固定；拖过对边时翻转；
    /// 结果钳制在屏幕内并保证最小尺寸。
    public static func resized(
        _ rect: CGRect, edge: SelectionHandle, to point: CGPoint, in bounds: CGRect
    ) -> CGRect {
        let p = CGPoint(
            x: max(bounds.minX, min(point.x, bounds.maxX)),
            y: max(bounds.minY, min(point.y, bounds.maxY)))
        var minX = rect.minX, maxX = rect.maxX
        var minY = rect.minY, maxY = rect.maxY
        switch edge {
        case .left, .topLeft, .bottomLeft:
            minX = min(p.x, rect.maxX)
            maxX = max(p.x, rect.maxX)
        case .right, .topRight, .bottomRight:
            minX = min(p.x, rect.minX)
            maxX = max(p.x, rect.minX)
        default:
            break
        }
        switch edge {
        case .bottom, .bottomLeft, .bottomRight:
            minY = min(p.y, rect.maxY)
            maxY = max(p.y, rect.maxY)
        case .top, .topLeft, .topRight:
            minY = min(p.y, rect.minY)
            maxY = max(p.y, rect.minY)
        default:
            break
        }
        let resized = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        return enforcingMinimumSize(clamped(resized, in: bounds), in: bounds)
    }

    /// 整体移动选区，钳制在屏幕内（尺寸不变）。
    public static func moved(_ rect: CGRect, by delta: CGSize, in bounds: CGRect) -> CGRect {
        let x = max(bounds.minX, min(rect.minX + delta.width, bounds.maxX - rect.width))
        let y = max(bounds.minY, min(rect.minY + delta.height, bounds.maxY - rect.height))
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }

    public static func hitTest(_ point: CGPoint, in rect: CGRect) -> SelectionHandle {
        let tol = hitTolerance
        let nearLeft = abs(point.x - rect.minX) <= tol
        let nearRight = abs(point.x - rect.maxX) <= tol
        let nearBottom = abs(point.y - rect.minY) <= tol
        let nearTop = abs(point.y - rect.maxY) <= tol
        if nearLeft && nearTop { return .topLeft }
        if nearRight && nearTop { return .topRight }
        if nearLeft && nearBottom { return .bottomLeft }
        if nearRight && nearBottom { return .bottomRight }
        let withinX = point.x >= rect.minX - tol && point.x <= rect.maxX + tol
        let withinY = point.y >= rect.minY - tol && point.y <= rect.maxY + tol
        if nearLeft && withinY { return .left }
        if nearRight && withinY { return .right }
        if nearBottom && withinX { return .bottom }
        if nearTop && withinX { return .top }
        return rect.contains(point) ? .inside : .outside
    }

    private static func enforcingMinimumSize(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        var result = rect
        if result.width < minimumSize {
            result.size.width = minimumSize
            if result.maxX > bounds.maxX {
                result.origin.x = bounds.maxX - minimumSize
            }
        }
        if result.height < minimumSize {
            result.size.height = minimumSize
            if result.maxY > bounds.maxY {
                result.origin.y = bounds.maxY - minimumSize
            }
        }
        return clamped(result, in: bounds)
    }
}

/// 实际像素尺寸（与导出图片一致）。
public struct PixelSize: Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public enum CaptureMetrics {
    /// 尺寸标签与选区间距（逻辑点）。
    public static let labelGap: CGFloat = 8

    /// 逻辑点选区 × backingScaleFactor = 实际像素，四舍五入。
    public static func pixelSize(of selection: CGRect, scale: CGFloat) -> PixelSize {
        PixelSize(
            width: max(1, Int((selection.width * scale).rounded())),
            height: max(1, Int((selection.height * scale).rounded())))
    }

    /// 选区吸附到设备像素网格：原点与尺寸按 1/scale 步进取整，
    /// 截取/贴图与物理像素严格对齐，避免半像素插值模糊。
    public static func snapped(_ rect: CGRect, scale: CGFloat) -> CGRect {
        let step = max(scale, 0.01)
        func snap(_ value: CGFloat) -> CGFloat {
            (value * step).rounded() / step
        }
        let x = snap(rect.minX)
        let y = snap(rect.minY)
        return CGRect(
            x: x, y: y,
            width: max(1 / step, snap(rect.maxX) - x),
            height: max(1 / step, snap(rect.maxY) - y))
    }

    public static func labelText(for size: PixelSize) -> String {
        "\(size.width) × \(size.height)"
    }

    /// 标签定位：优先选区上方居左；上方放不下移到选区内侧顶部；
    /// 水平钳制在屏幕内。坐标为 AppKit 左下原点。
    public static func labelFrame(
        selection: CGRect, labelSize: CGSize, in bounds: CGRect
    ) -> CGRect {
        var x = selection.minX
        var y = selection.maxY + labelGap
        if y + labelSize.height > bounds.maxY {
            x = selection.minX + labelGap
            y = selection.maxY - labelSize.height - labelGap
        }
        x = max(bounds.minX, min(x, bounds.maxX - labelSize.width))
        y = max(bounds.minY, min(y, bounds.maxY - labelSize.height))
        return CGRect(x: x, y: y, width: labelSize.width, height: labelSize.height)
    }

    /// 编辑器显示层降采样判定：仅当底图原像素明显高于屏幕实际显示像素（>1.25 倍）时，
    /// 返回与屏幕显示像素匹配的目标尺寸以降低 GPU 纹理占用；普通截屏返回 nil（零额外开销）。
    public static func displayLayerPixelSize(
        imagePixelSize: CGSize,
        displaySize: CGSize,
        backingScale: CGFloat
    ) -> PixelSize? {
        guard imagePixelSize.width > 0, imagePixelSize.height > 0,
              displaySize.width > 0, displaySize.height > 0
        else { return nil }
        let scale = max(1, backingScale)
        let targetW = max(1, Int((displaySize.width * scale).rounded()))
        let targetH = max(1, Int((displaySize.height * scale).rounded()))
        let ratioW = imagePixelSize.width / CGFloat(targetW)
        let ratioH = imagePixelSize.height / CGFloat(targetH)
        guard max(ratioW, ratioH) > 1.25 else { return nil }
        return PixelSize(width: targetW, height: targetH)
    }
}

/// 冻结帧选区裁剪计划：记录零拷贝裁剪像素区域及在导出画布中的精确绘制位置。
public struct SelectionCropPlan: Equatable, Sendable {
    public let cropPixelRect: CGRect
    public let drawRect: CGRect

    public init(cropPixelRect: CGRect, drawRect: CGRect) {
        self.cropPixelRect = cropPixelRect
        self.drawRect = drawRect
    }
}

/// AppKit 全局坐标（左下原点）与截图源坐标（左上原点）的换算。
public enum CaptureCoordinateConverter {
    /// ScreenCaptureKit `sourceRect`：相对目标显示器、左上原点、逻辑点。
    public static func sourceRect(selection: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: selection.minX - screenFrame.minX,
            y: screenFrame.maxY - selection.maxY,
            width: selection.width,
            height: selection.height)
    }

    /// 同上但换算为实际像素矩形。
    public static func pixelRect(
        selection: CGRect, screenFrame: CGRect, scale: CGFloat
    ) -> CGRect {
        let source = sourceRect(selection: selection, screenFrame: screenFrame)
        return CGRect(
            x: source.minX * scale,
            y: source.minY * scale,
            width: source.width * scale,
            height: source.height * scale)
    }

    /// 计算冻结帧零拷贝裁剪像素矩形及其在导出画布（左下原点、选区逻辑坐标）中的
    /// 1:1 精确绘制矩形，避免亚像素取整或选区越界时被强行拉伸铺满导致模糊或变形。
    public static func cropPlan(
        selection: CGRect,
        screenFrame: CGRect,
        scale: CGFloat,
        imagePixelSize: CGSize
    ) -> SelectionCropPlan? {
        guard scale > 0, imagePixelSize.width >= 1, imagePixelSize.height >= 1 else {
            return nil
        }
        let pixels = pixelRect(selection: selection, screenFrame: screenFrame, scale: scale)
        let imageBounds = CGRect(origin: .zero, size: imagePixelSize)
        let integral = pixels.integral.intersection(imageBounds)
        guard integral.width >= 1, integral.height >= 1 else {
            return nil
        }
        let drawRect = CGRect(
            x: (integral.minX - pixels.minX) / scale,
            y: (pixels.maxY - integral.maxY) / scale,
            width: integral.width / scale,
            height: integral.height / scale)
        return SelectionCropPlan(cropPixelRect: integral, drawRect: drawRect)
    }
}

/// 截图自动保存文件名：`Clipin_YYYYMMDD_HHmmss.png`，重名加序号。
public enum AutoSaveFilename {
    public static func fileName(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "Clipin_%04d%02d%02d_%02d%02d%02d.png",
            c.year ?? 0, c.month ?? 0, c.day ?? 0,
            c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    public static func uniqueFileName(
        for date: Date, calendar: Calendar = .current, existing: Set<String>
    ) -> String {
        let base = fileName(for: date, calendar: calendar)
        guard existing.contains(base) else { return base }
        let stem = String(base.dropLast(".png".count))
        var suffix = 1
        while existing.contains("\(stem)_\(suffix).png") {
            suffix += 1
        }
        return "\(stem)_\(suffix).png"
    }
}

/// 窗口识别几何：CGWindowList / ScreenCaptureKit 窗口 frame 为左上原点全局坐标，
/// 覆盖层用 AppKit 左下原点全局坐标。
public enum WindowSelectionGeometry {
    public struct WindowCandidate: Equatable, Sendable {
        public let quartzFrame: CGRect
        public let layer: Int
        public let alpha: Double
        public let ownerPID: Int32

        public init(quartzFrame: CGRect, layer: Int, alpha: Double, ownerPID: Int32) {
            self.quartzFrame = quartzFrame
            self.layer = layer
            self.alpha = alpha
            self.ownerPID = ownerPID
        }
    }

    public static func appKitFrame(
        fromQuartzFrame frame: CGRect, primaryScreenHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: frame.minX,
            y: primaryScreenHeight - frame.maxY,
            width: frame.width,
            height: frame.height)
    }

    /// 过滤非普通层、透明幽灵窗、自身进程窗与过小窗口，严格保持输入的从前到后（Z-order）顺序。
    public static func orderedAppKitFrames(
        from candidates: [WindowCandidate],
        excludingPID: Int32,
        primaryScreenHeight: CGFloat
    ) -> [CGRect] {
        candidates.compactMap { candidate in
            guard candidate.layer == 0,
                  candidate.alpha > 0,
                  candidate.ownerPID != excludingPID,
                  candidate.quartzFrame.width >= 40,
                  candidate.quartzFrame.height >= 40
            else { return nil }
            return appKitFrame(
                fromQuartzFrame: candidate.quartzFrame,
                primaryScreenHeight: primaryScreenHeight)
        }
    }

    /// candidates 按前到后排列，返回鼠标下最前面的窗口，
    /// 并钳制在当前屏幕内（窗口跨屏/出界时只选屏内部分）。
    public static func frontmost(
        at point: CGPoint, candidates: [CGRect], in screenFrame: CGRect
    ) -> CGRect? {
        for candidate in candidates where candidate.contains(point) {
            let clipped = candidate.intersection(screenFrame)
            if clipped.width >= SelectionGeometry.minimumSize,
               clipped.height >= SelectionGeometry.minimumSize {
                return clipped
            }
        }
        return nil
    }
}
