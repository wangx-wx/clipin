import CoreGraphics
import Foundation

/// 标注颜色（sRGB 分量 0...1）。全部工具共用当前颜色。
public struct AnnotationColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 工具栏常用色：红、橙、黄、绿、蓝、紫、黑、白。
    public static let palette: [AnnotationColor] = [
        AnnotationColor(red: 1, green: 0.23, blue: 0.19),
        AnnotationColor(red: 1, green: 0.58, blue: 0),
        AnnotationColor(red: 1, green: 0.84, blue: 0),
        AnnotationColor(red: 0.20, green: 0.78, blue: 0.35),
        AnnotationColor(red: 0, green: 0.48, blue: 1),
        AnnotationColor(red: 0.69, green: 0.32, blue: 0.87),
        AnnotationColor(red: 0, green: 0, blue: 0),
        AnnotationColor(red: 1, green: 1, blue: 1),
    ]

    /// 默认当前颜色：红（标注默认色）。
    public static let `default` = palette[0]

    /// 相对亮度（WCAG），用于编号数字黑白判定。
    public var luminance: Double {
        func linear(_ component: Double) -> Double {
            component <= 0.03928
                ? component / 12.92
                : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// 编号底色为此颜色时，数字是否用黑色（亮底黑字、暗底白字）。
    public var badgeTextIsBlack: Bool {
        luminance > 0.35
    }
}

/// 编辑器工具。select 为选择/移动，其余 7 个为标注工具。
public enum EditorTool: String, Codable, Equatable, Sendable, CaseIterable {
    case select
    case rectangle
    case ellipse
    case arrow
    case brush
    case text
    case badge
    case mosaic
}

/// 形状工具子类型：矩形、圆角矩形、聚光灯（框外压暗、框内高亮）。
public enum ShapeKind: String, Codable, Equatable, Sendable, CaseIterable {
    case rectangle
    case roundedRectangle
    case spotlight
}

/// 箭头/线条样式：锥形实心箭头、直杆实心箭头、简洁折线箭头、直线、波浪线。
public enum ArrowStyle: String, Codable, Equatable, Sendable, CaseIterable {
    case tapered
    case filled
    case line
    case straight
    case wavy
}

/// 矩形马赛克风格：像素方块、高斯模糊、纯色遮挡。
public enum MosaicStyle: String, Codable, Equatable, Sendable, CaseIterable {
    case pixel
    case blur
    case solid
}

public enum AnnotationKind: String, Codable, Equatable, Sendable {
    case rectangle
    case roundedRectangle
    case ellipse
    case spotlight
    case arrow
    case brush
    case text
    case badge
    case mosaic
}

/// 矢量标注对象。坐标为 AppKit 全局坐标（左下原点、逻辑点），
/// 与选区同坐标系，选区调整时标注位置稳定；导出时才合成。
public struct Annotation: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var kind: AnnotationKind
    /// 矩形/椭圆/箭头（起点到终点归一化）/文字/编号的包围框。
    public var rect: CGRect
    /// 箭头方向：true 表示箭头指向 rect 的右上端（拖拽终点在右上象限时由视图设定，
    /// 精确起终点存 points[0]/points[1]，rect 仅作包围框）。
    public var points: [CGPoint]
    public var text: String
    public var number: Int
    public var color: AnnotationColor
    public var lineWidth: CGFloat
    public var fontSize: CGFloat
    public var badgeSize: CGFloat
    public var mosaicStrength: CGFloat
    public var arrowStyle: ArrowStyle
    public var mosaicStyle: MosaicStyle
    public var spotlightDimAlpha: CGFloat

    public init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        rect: CGRect = .zero,
        points: [CGPoint] = [],
        text: String = "",
        number: Int = 0,
        color: AnnotationColor = .default,
        lineWidth: CGFloat = 3,
        fontSize: CGFloat = 18,
        badgeSize: CGFloat = 28,
        mosaicStrength: CGFloat = 12,
        arrowStyle: ArrowStyle = .tapered,
        mosaicStyle: MosaicStyle = .pixel,
        spotlightDimAlpha: CGFloat = 0.55
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.points = points
        self.text = text
        self.number = number
        self.color = color
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.badgeSize = badgeSize
        self.mosaicStrength = mosaicStrength
        self.arrowStyle = arrowStyle
        self.mosaicStyle = mosaicStyle
        self.spotlightDimAlpha = spotlightDimAlpha
    }

    /// 马赛克画完固定、不可移动（避免移开露出被遮盖内容）。
    public var canMove: Bool { kind != .mosaic }

    public var bounds: CGRect {
        switch kind {
        case .brush:
            return Self.strokeBounds(points: points, lineWidth: lineWidth)
        case .mosaic:
            return points.isEmpty ? rect : Self.strokeBounds(points: points, lineWidth: lineWidth)
        case .rectangle, .roundedRectangle, .ellipse, .spotlight, .arrow, .text, .badge:
            return rect
        }
    }

    private static func strokeBounds(points: [CGPoint], lineWidth: CGFloat) -> CGRect {
        guard let first = points.first else { return .zero }
        var result = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() {
            result = result.union(CGRect(origin: point, size: .zero))
        }
        let radius = lineWidth / 2
        return result.insetBy(dx: -radius, dy: -radius)
    }

    public func moved(by delta: CGSize) -> Annotation {
        guard canMove else { return self }
        var copy = self
        copy.rect = rect.offsetBy(dx: delta.width, dy: delta.height)
        copy.points = points.map {
            CGPoint(x: $0.x + delta.width, y: $0.y + delta.height)
        }
        return copy
    }

    /// 命中测试：描边类按边界容差，文字/编号按框/圆，笔触按点列距离。
    public func hitTest(_ point: CGPoint, tolerance: CGFloat = 6) -> Bool {
        switch kind {
        case .rectangle, .roundedRectangle:
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
                && !rect.insetBy(dx: tolerance, dy: tolerance).contains(point)
        case .ellipse:
            guard rect.width > 0, rect.height > 0 else { return false }
            let nx = (point.x - rect.midX) / (rect.width / 2)
            let ny = (point.y - rect.midY) / (rect.height / 2)
            let value = nx * nx + ny * ny
            let band = tolerance / max(1, min(rect.width, rect.height) / 2)
            return value <= (1 + band) * (1 + band)
                && value >= max(0, (1 - band) * (1 - band))
        case .spotlight:
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .arrow:
            guard points.count >= 2 else { return rect.contains(point) }
            return Self.distance(from: point, toSegment: points[0], points[1])
                <= max(tolerance, lineWidth / 2)
        case .brush:
            return Self.hitTestStroke(point, points: points, limit: max(tolerance, lineWidth / 2))
        case .mosaic:
            if points.isEmpty {
                return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
            }
            return Self.hitTestStroke(point, points: points, limit: max(tolerance, lineWidth / 2))
        case .text:
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .badge:
            let radius = badgeSize / 2 + tolerance
            return hypot(point.x - rect.midX, point.y - rect.midY) <= radius
        }
    }

    private static func hitTestStroke(_ point: CGPoint, points: [CGPoint], limit: CGFloat) -> Bool {
        if points.count == 1 {
            return hypot(point.x - points[0].x, point.y - points[0].y) <= limit
        }
        for index in 0..<(points.count - 1)
        where Self.distance(from: point, toSegment: points[index], points[index + 1]) <= limit {
            return true
        }
        return false
    }

    static func distance(from point: CGPoint, toSegment start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else {
            return hypot(point.x - start.x, point.y - start.y)
        }
        let t = max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        return hypot(point.x - (start.x + t * dx), point.y - (start.y + t * dy))
    }
}

/// 编辑器参数记忆：当前颜色与各工具参数，记住上次设置。
public struct EditorPreferences: Codable, Equatable, Sendable {
    public var color: AnnotationColor
    public var lineWidth: CGFloat
    public var fontSize: CGFloat
    public var badgeSize: CGFloat
    public var mosaicStrength: CGFloat
    public var shapeKind: ShapeKind
    public var arrowStyle: ArrowStyle
    public var mosaicStyle: MosaicStyle
    public var spotlightDimAlpha: CGFloat

    public init(
        color: AnnotationColor = .default,
        lineWidth: CGFloat = 3,
        fontSize: CGFloat = 18,
        badgeSize: CGFloat = 28,
        mosaicStrength: CGFloat = 12,
        shapeKind: ShapeKind = .rectangle,
        arrowStyle: ArrowStyle = .tapered,
        mosaicStyle: MosaicStyle = .pixel,
        spotlightDimAlpha: CGFloat = 0.55
    ) {
        self.color = color
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.badgeSize = badgeSize
        self.mosaicStrength = mosaicStrength
        self.shapeKind = shapeKind
        self.arrowStyle = arrowStyle
        self.mosaicStyle = mosaicStyle
        self.spotlightDimAlpha = spotlightDimAlpha
    }

    private enum CodingKeys: String, CodingKey {
        case color, lineWidth, fontSize, badgeSize, mosaicStrength
        case shapeKind, arrowStyle, mosaicStyle, spotlightDimAlpha
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = EditorPreferences()
        color = try container.decodeIfPresent(AnnotationColor.self, forKey: .color)
            ?? defaults.color
        lineWidth = try container.decodeIfPresent(CGFloat.self, forKey: .lineWidth)
            ?? defaults.lineWidth
        fontSize = try container.decodeIfPresent(CGFloat.self, forKey: .fontSize)
            ?? defaults.fontSize
        badgeSize = try container.decodeIfPresent(CGFloat.self, forKey: .badgeSize)
            ?? defaults.badgeSize
        mosaicStrength = try container.decodeIfPresent(CGFloat.self, forKey: .mosaicStrength)
            ?? defaults.mosaicStrength
        shapeKind = try container.decodeIfPresent(ShapeKind.self, forKey: .shapeKind)
            ?? defaults.shapeKind
        arrowStyle = try container.decodeIfPresent(ArrowStyle.self, forKey: .arrowStyle)
            ?? defaults.arrowStyle
        mosaicStyle = try container.decodeIfPresent(MosaicStyle.self, forKey: .mosaicStyle)
            ?? defaults.mosaicStyle
        spotlightDimAlpha = try container.decodeIfPresent(CGFloat.self, forKey: .spotlightDimAlpha)
            ?? defaults.spotlightDimAlpha
    }
}

/// 编辑状态机：标注集合、选中、撤销/重做（有界快照栈，防止大量笔迹无限增长）。
public struct EditorState: Equatable, Sendable {
    public private(set) var annotations: [Annotation] = []
    public var selectedID: UUID?
    public var currentTool: EditorTool = .rectangle
    public var currentColor: AnnotationColor = .default
    /// 下一个编号（删除不回退，保证同一次编辑内递增）。
    public private(set) var nextNumber = 1
    /// 撤销栈最大步数上限，避免连续绘制大量多点笔迹造成快照无限膨胀。
    public let maxHistoryCount: Int

    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []

    public init(maxHistoryCount: Int = 50) {
        self.maxHistoryCount = max(1, maxHistoryCount)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var selected: Annotation? {
        annotations.first { $0.id == selectedID }
    }

    private mutating func pushUndo() {
        if undoStack.count >= maxHistoryCount {
            undoStack.removeFirst(undoStack.count - maxHistoryCount + 1)
        }
        undoStack.append(annotations)
        redoStack.removeAll()
    }

    public mutating func add(_ annotation: Annotation) {
        pushUndo()
        annotations.append(annotation)
        selectedID = annotation.id
        if annotation.kind == .badge {
            nextNumber = max(nextNumber, annotation.number + 1)
        }
    }

    /// 生成下一个编号标注并推进计数（不自动加入集合；
    /// 连续生成不复用号码，删除后也不回退）。
    public mutating func makeBadge(at center: CGPoint, size: CGFloat = 28) -> Annotation {
        defer { nextNumber += 1 }
        return Annotation(
            kind: .badge,
            rect: CGRect(x: center.x - size / 2, y: center.y - size / 2,
                         width: size, height: size),
            number: nextNumber,
            color: currentColor,
            badgeSize: size)
    }

    /// 移动标注；马赛克返回 false 且不入撤销栈。
    @discardableResult
    public mutating func move(id: UUID, by delta: CGSize) -> Bool {
        guard let index = annotations.firstIndex(where: { $0.id == id }),
              annotations[index].canMove,
              delta != .zero
        else { return false }
        pushUndo()
        annotations[index] = annotations[index].moved(by: delta)
        return true
    }

    /// 拖动过程中的连续移动：只在手势开始时记一次撤销点。
    public mutating func beginContinuousEdit() {
        pushUndo()
    }

    /// 连续移动中直接改位置，不再入栈（配合 beginContinuousEdit）。
    public mutating func moveContinuously(id: UUID, by delta: CGSize) {
        guard let index = annotations.firstIndex(where: { $0.id == id }),
              annotations[index].canMove
        else { return }
        annotations[index] = annotations[index].moved(by: delta)
    }

    @discardableResult
    public mutating func deleteSelected() -> Bool {
        guard let selectedID,
              annotations.contains(where: { $0.id == selectedID })
        else { return false }
        pushUndo()
        annotations.removeAll { $0.id == selectedID }
        self.selectedID = nil
        return true
    }

    /// 文字重编辑；内容为空白时删除该标注。
    @discardableResult
    public mutating func updateText(id: UUID, text: String, rect: CGRect) -> Bool {
        guard let index = annotations.firstIndex(where: { $0.id == id }),
              annotations[index].kind == .text
        else { return false }
        pushUndo()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            annotations.remove(at: index)
            if selectedID == id { selectedID = nil }
        } else {
            annotations[index].text = text
            annotations[index].rect = rect
        }
        return true
    }

    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        annotations = previous
        if let selectedID, !annotations.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    public mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        annotations = next
        if let selectedID, !annotations.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    /// 顶层优先命中。
    public func hitTest(_ point: CGPoint, tolerance: CGFloat = 6) -> Annotation? {
        annotations.reversed().first { $0.hitTest(point, tolerance: tolerance) }
    }
}

/// 标注分层渲染计划（方案 B）：
/// 底层马赛克（视为脱敏后底图）→ 中层统一聚光灯压暗蒙版与白框 → 顶层其余矢量标注。
public struct AnnotationRenderPlan: Equatable, Sendable {
    public let mosaics: [Annotation]
    public let spotlights: [Annotation]
    public let spotlightDimAlpha: CGFloat?
    public let foregrounds: [Annotation]

    /// 是否存在任意两个聚光灯区域相交（无重叠时可直接用 evenOdd 矢量填充，避免分配离屏透明层）。
    public var spotlightsOverlap: Bool {
        guard spotlights.count > 1 else { return false }
        for i in 0..<(spotlights.count - 1) {
            for j in (i + 1)..<spotlights.count {
                if spotlights[i].rect.intersects(spotlights[j].rect) {
                    return true
                }
            }
        }
        return false
    }

    /// 可完全由 GPU CAShapeLayer 矢量渲染的前景标注（矩形/圆角/椭圆/箭头/画笔）。
    public var vectorForegrounds: [Annotation] {
        foregrounds.filter {
            switch $0.kind {
            case .rectangle, .roundedRectangle, .ellipse, .arrow, .brush:
                return true
            case .text, .badge, .mosaic, .spotlight:
                return false
            }
        }
    }

    /// 仍需位图画布绘制的标注（马赛克/文字/编号）。
    public var rasterAnnotations: [Annotation] {
        mosaics + foregrounds.filter { $0.kind == .text || $0.kind == .badge }
    }

    /// 仅覆盖马赛克/文字/编号的最小联合包围盒（留边距并钳制在选区内）；无此类标注返回 nil 以避免分配位图。
    public func rasterBounds(clippedTo selection: CGRect) -> CGRect? {
        let items = rasterAnnotations
        guard !items.isEmpty, !selection.isEmpty else { return nil }
        var union = CGRect.null
        for item in items {
            let padding: CGFloat = item.kind == .text ? 12 : 8
            let padded = item.bounds.insetBy(dx: -padding, dy: -padding)
            union = union.isNull ? padded : union.union(padded)
        }
        let clipped = union.intersection(selection)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
        return CGRect(
            x: floor(clipped.minX),
            y: floor(clipped.minY),
            width: ceil(clipped.maxX) - floor(clipped.minX),
            height: ceil(clipped.maxY) - floor(clipped.minY))
    }

    public init(
        mosaics: [Annotation],
        spotlights: [Annotation],
        spotlightDimAlpha: CGFloat?,
        foregrounds: [Annotation]
    ) {
        self.mosaics = mosaics
        self.spotlights = spotlights
        self.spotlightDimAlpha = spotlightDimAlpha
        self.foregrounds = foregrounds
    }

    public static func build(
        annotations: [Annotation], draft: Annotation? = nil
    ) -> AnnotationRenderPlan {
        var mosaics: [Annotation] = []
        var spotlights: [Annotation] = []
        var foregrounds: [Annotation] = []

        func classify(_ annotation: Annotation) {
            switch annotation.kind {
            case .mosaic:
                mosaics.append(annotation)
            case .spotlight:
                spotlights.append(annotation)
            case .rectangle, .roundedRectangle, .ellipse, .arrow, .brush, .text, .badge:
                foregrounds.append(annotation)
            }
        }

        for annotation in annotations {
            classify(annotation)
        }
        if let draft {
            classify(draft)
        }

        return AnnotationRenderPlan(
            mosaics: mosaics,
            spotlights: spotlights,
            spotlightDimAlpha: spotlights.last?.spotlightDimAlpha,
            foregrounds: foregrounds)
    }
}
