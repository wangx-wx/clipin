import CoreGraphics
import Foundation

/// 工具栏相对选区的位置。
public enum ToolbarPlacementKind: Equatable, Sendable {
    case above, below, right, left, insideBottom
}

/// 工具栏定位纯逻辑：绑定选区优先上方 8pt，不足依次下/右/左，
/// 四边放不下浮选区内侧底部；不超屏不裁切，小选区中心对齐后钳制。
/// 坐标为 AppKit 左下原点。
public enum ToolbarPlacement {
    public static let gap: CGFloat = 8
    /// 工具栏与屏幕边缘的最小留白。
    public static let screenMargin: CGFloat = 8

    public static func frame(
        selection: CGRect, toolbarSize: CGSize, in bounds: CGRect
    ) -> (frame: CGRect, placement: ToolbarPlacementKind) {
        let candidates: [(ToolbarPlacementKind, CGRect)] = [
            (.above, CGRect(
                x: selection.midX - toolbarSize.width / 2,
                y: selection.maxY + gap,
                width: toolbarSize.width, height: toolbarSize.height)),
            (.below, CGRect(
                x: selection.midX - toolbarSize.width / 2,
                y: selection.minY - gap - toolbarSize.height,
                width: toolbarSize.width, height: toolbarSize.height)),
            (.right, CGRect(
                x: selection.maxX + gap,
                y: selection.midY - toolbarSize.height / 2,
                width: toolbarSize.width, height: toolbarSize.height)),
            (.left, CGRect(
                x: selection.minX - gap - toolbarSize.width,
                y: selection.midY - toolbarSize.height / 2,
                width: toolbarSize.width, height: toolbarSize.height)),
        ]
        for (kind, candidate) in candidates {
            let clamped = clamp(candidate, in: bounds)
            // 钳制后仍与选区保持间距方向不重叠，才算放得下：
            // 上/下看纵向，左/右看横向。
            let fits: Bool
            switch kind {
            case .above: fits = candidate.maxY <= bounds.maxY - screenMargin
            case .below: fits = candidate.minY >= bounds.minY + screenMargin
            case .right: fits = candidate.maxX <= bounds.maxX - screenMargin
            case .left: fits = candidate.minX >= bounds.minX + screenMargin
            case .insideBottom: fits = false
            }
            if fits {
                return (clamped, kind)
            }
        }
        let inside = CGRect(
            x: selection.midX - toolbarSize.width / 2,
            y: selection.minY + gap,
            width: toolbarSize.width, height: toolbarSize.height)
        return (clamp(inside, in: bounds), .insideBottom)
    }

    /// 尺寸标签定位：工具栏在上方时改放选区内侧左上角避免重叠，
    /// 否则沿用选区上方规则（CaptureMetrics.labelFrame）。
    public static func labelFrame(
        selection: CGRect, labelSize: CGSize,
        placement: ToolbarPlacementKind, in bounds: CGRect
    ) -> CGRect {
        guard placement == .above else {
            return CaptureMetrics.labelFrame(
                selection: selection, labelSize: labelSize, in: bounds)
        }
        let frame = CGRect(
            x: selection.minX + gap,
            y: selection.maxY - gap - labelSize.height,
            width: labelSize.width, height: labelSize.height)
        return clamp(frame, in: bounds)
    }

    private static func clamp(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        var result = rect
        result.origin.x = max(
            bounds.minX + screenMargin,
            min(rect.minX, bounds.maxX - screenMargin - rect.width))
        result.origin.y = max(
            bounds.minY + screenMargin,
            min(rect.minY, bounds.maxY - screenMargin - rect.height))
        return result
    }
}

/// 编辑器键盘流纯逻辑：工具快捷键与 Esc 分级。
public enum EditorKeyboard {
    public enum EscapeAction: Equatable, Sendable {
        case cancelTextEditing
        case clearSelection
        case cancelCapture
    }

    /// V 选择/移动、R 矩形、O 椭圆、A 箭头、P 画笔、T 文字、N 编号、M 马赛克。
    public static func tool(forKey key: Character) -> EditorTool? {
        switch Character(key.lowercased()) {
        case "v": return .select
        case "r": return .rectangle
        case "o": return .ellipse
        case "a": return .arrow
        case "p": return .brush
        case "t": return .text
        case "n": return .badge
        case "m": return .mosaic
        default: return nil
        }
    }

    /// Esc 行为：文字编辑中先取消文字编辑，其余情况直接退出截图/贴图编辑。
    public static func escapeAction(
        isEditingText: Bool, hasSelectionOrTool: Bool
    ) -> EscapeAction {
        if isEditingText { return .cancelTextEditing }
        return .cancelCapture
    }
}
