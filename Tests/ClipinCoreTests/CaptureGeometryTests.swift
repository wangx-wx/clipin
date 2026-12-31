import CoreGraphics
import Foundation
import Testing
import ClipinCore

@Suite("SelectionGeometry")
struct SelectionGeometryTests {
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test("拖拽两点归一化（任意方向）")
    func normalizedFromDragPoints() {
        let rect = SelectionGeometry.normalized(
            from: CGPoint(x: 300, y: 400), to: CGPoint(x: 100, y: 150), in: bounds)
        #expect(rect == CGRect(x: 100, y: 150, width: 200, height: 250))
    }

    @Test("拖拽超出屏幕钳制在屏幕内")
    func normalizedClampsToBounds() {
        let rect = SelectionGeometry.normalized(
            from: CGPoint(x: -50, y: 900), to: CGPoint(x: 1200, y: 100), in: bounds)
        #expect(rect == CGRect(x: 0, y: 100, width: 1000, height: 700))
    }

    @Test("最小尺寸：过小选区扩到最小边长且不越界")
    func minimumSizeEnforced() {
        let rect = SelectionGeometry.normalized(
            from: CGPoint(x: 999, y: 799), to: CGPoint(x: 1000, y: 800), in: bounds)
        #expect(rect.width >= SelectionGeometry.minimumSize)
        #expect(rect.height >= SelectionGeometry.minimumSize)
        #expect(bounds.contains(rect))
    }

    @Test("拖右边缘：对边固定")
    func resizeRightEdgeKeepsLeftFixed() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        let resized = SelectionGeometry.resized(
            rect, edge: .right, to: CGPoint(x: 450, y: 0), in: bounds)
        #expect(resized == CGRect(x: 100, y: 100, width: 350, height: 150))
    }

    @Test("拖左边缘越过右边缘：翻转且对边为锚点")
    func resizeLeftEdgeFlipsPastRight() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        let resized = SelectionGeometry.resized(
            rect, edge: .left, to: CGPoint(x: 400, y: 0), in: bounds)
        #expect(resized == CGRect(x: 300, y: 100, width: 100, height: 150))
    }

    @Test("拖角同时调整宽高，越界钳制")
    func resizeCornerClampsToBounds() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        let resized = SelectionGeometry.resized(
            rect, edge: .topRight, to: CGPoint(x: 2000, y: 2000), in: bounds)
        #expect(resized == CGRect(x: 100, y: 100, width: 900, height: 700))
    }

    @Test("拖下边缘向上翻转")
    func resizeBottomEdgeFlipsUp() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        let resized = SelectionGeometry.resized(
            rect, edge: .bottom, to: CGPoint(x: 0, y: 350), in: bounds)
        #expect(resized == CGRect(x: 100, y: 250, width: 200, height: 100))
    }

    @Test("选区内移动钳制在屏幕内")
    func moveClampsToBounds() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        let moved = SelectionGeometry.moved(
            rect, by: CGSize(width: 2000, height: -500), in: bounds)
        #expect(moved == CGRect(x: 800, y: 0, width: 200, height: 150))
    }

    @Test("命中测试：角、边、内部、外部")
    func hitTesting() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        #expect(SelectionGeometry.hitTest(CGPoint(x: 100, y: 250), in: rect) == .topLeft)
        #expect(SelectionGeometry.hitTest(CGPoint(x: 300, y: 175), in: rect) == .right)
        #expect(SelectionGeometry.hitTest(CGPoint(x: 200, y: 175), in: rect) == .inside)
        #expect(SelectionGeometry.hitTest(CGPoint(x: 500, y: 500), in: rect) == .outside)
    }
}

@Suite("PixelSize")
struct PixelSizeTests {

    @Test("Retina 2x 实际像素换算与标签文案")
    func retinaPixelSizeAndLabel() {
        let size = CaptureMetrics.pixelSize(
            of: CGRect(x: 0, y: 0, width: 640, height: 360), scale: 2)
        #expect(size == PixelSize(width: 1280, height: 720))
        #expect(CaptureMetrics.labelText(for: size) == "1280 × 720")
    }

    @Test("非整数逻辑尺寸按四舍五入到像素")
    func fractionalSizeRoundsToPixels() {
        let size = CaptureMetrics.pixelSize(
            of: CGRect(x: 0, y: 0, width: 100.4, height: 50.6), scale: 2)
        #expect(size == PixelSize(width: 201, height: 101))
    }

    @Test("1x 外接屏像素等于逻辑点")
    func nonRetinaPixelSize() {
        let size = CaptureMetrics.pixelSize(
            of: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1)
        #expect(size == PixelSize(width: 800, height: 600))
    }

    @Test("尺寸标签优先选区上方居左")
    func labelAboveSelection() {
        let frame = CaptureMetrics.labelFrame(
            selection: CGRect(x: 100, y: 100, width: 200, height: 150),
            labelSize: CGSize(width: 90, height: 20),
            in: CGRect(x: 0, y: 0, width: 1000, height: 800))
        #expect(frame == CGRect(x: 100, y: 258, width: 90, height: 20))
    }

    @Test("贴近屏幕顶部时标签移到选区内侧顶部")
    func labelInsideWhenNoRoomAbove() {
        let frame = CaptureMetrics.labelFrame(
            selection: CGRect(x: 100, y: 600, width: 200, height: 190),
            labelSize: CGSize(width: 90, height: 20),
            in: CGRect(x: 0, y: 0, width: 1000, height: 800))
        #expect(frame == CGRect(x: 108, y: 762, width: 90, height: 20))
    }

    @Test("标签水平钳制不超出屏幕")
    func labelClampsHorizontally() {
        let frame = CaptureMetrics.labelFrame(
            selection: CGRect(x: 950, y: 100, width: 40, height: 100),
            labelSize: CGSize(width: 90, height: 20),
            in: CGRect(x: 0, y: 0, width: 1000, height: 800))
        #expect(frame.maxX <= 1000)
        #expect(frame.minX >= 0)
    }

    @Test("显示层降采样目标像素：原图匹配屏幕像素返回 nil，超分大图返回目标像素")
    func displayLayerPixelSizeThreshold() {
        // 普通 1080p@1x 截屏：原图等于显示像素，不降采样。
        #expect(CaptureMetrics.displayLayerPixelSize(
            imagePixelSize: CGSize(width: 1920, height: 1080),
            displaySize: CGSize(width: 1920, height: 1080),
            backingScale: 1) == nil)
        // 普通 Retina 2x 截屏：原图等于显示像素，不降采样。
        #expect(CaptureMetrics.displayLayerPixelSize(
            imagePixelSize: CGSize(width: 3024, height: 1964),
            displaySize: CGSize(width: 1512, height: 982),
            backingScale: 2) == nil)
        // 1x 屏显示 4K 图：超分 2 倍，按显示像素降采样到 1920x1080。
        #expect(CaptureMetrics.displayLayerPixelSize(
            imagePixelSize: CGSize(width: 3840, height: 2160),
            displaySize: CGSize(width: 1920, height: 1080),
            backingScale: 1) == PixelSize(width: 1920, height: 1080))
        // 2x 屏缩小贴图编辑：3840x2160 显示在 400x225@2x -> 800x450。
        #expect(CaptureMetrics.displayLayerPixelSize(
            imagePixelSize: CGSize(width: 3840, height: 2160),
            displaySize: CGSize(width: 400, height: 225),
            backingScale: 2) == PixelSize(width: 800, height: 450))
    }
}

@Suite("CaptureCoordinateConverter")
struct CaptureCoordinateConverterTests {

    @Test("主屏：AppKit 左下原点转截图源左上原点（点）")
    func mainDisplaySourceRect() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let selection = CGRect(x: 100, y: 700, width: 640, height: 200)
        let source = CaptureCoordinateConverter.sourceRect(
            selection: selection, screenFrame: screen)
        #expect(source == CGRect(x: 100, y: 82, width: 640, height: 200))
    }

    @Test("副屏偏移：全局坐标减屏幕原点")
    func secondaryDisplayOffset() {
        // 副屏在主屏右侧且纵向错位。
        let screen = CGRect(x: 1512, y: -200, width: 1920, height: 1080)
        let selection = CGRect(x: 1612, y: 500, width: 400, height: 300)
        let source = CaptureCoordinateConverter.sourceRect(
            selection: selection, screenFrame: screen)
        #expect(source == CGRect(x: 100, y: 80, width: 400, height: 300))
    }

    @Test("像素矩形按缩放倍数换算")
    func pixelRectScales() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let selection = CGRect(x: 100, y: 700, width: 640, height: 200)
        let pixels = CaptureCoordinateConverter.pixelRect(
            selection: selection, screenFrame: screen, scale: 2)
        #expect(pixels == CGRect(x: 200, y: 164, width: 1280, height: 400))
    }

    @Test("选区裁剪计划：整数对齐选区直接铺满画布")
    func cropPlanAlignedSelection() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let selection = CGRect(x: 100, y: 200, width: 300, height: 150)
        let plan = CaptureCoordinateConverter.cropPlan(
            selection: selection, screenFrame: screen, scale: 2,
            imagePixelSize: CGSize(width: 2000, height: 1600))
        #expect(plan == SelectionCropPlan(
            cropPixelRect: CGRect(x: 200, y: 900, width: 600, height: 300),
            drawRect: CGRect(x: 0, y: 0, width: 300, height: 150)))
    }

    @Test("选区裁剪计划：亚像素坐标按 1:1 像素对齐绘制，不拉伸压缩")
    func cropPlanSubpixelAvoidsStretching() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        // scale = 2 -> pixelRect = (20.5, 1159.5, 200, 100)
        // integral = (20, 1159, 201, 101)
        let selection = CGRect(x: 10.25, y: 170.25, width: 100, height: 50)
        let plan = CaptureCoordinateConverter.cropPlan(
            selection: selection, screenFrame: screen, scale: 2,
            imagePixelSize: CGSize(width: 2000, height: 1600))
        #expect(plan == SelectionCropPlan(
            cropPixelRect: CGRect(x: 20, y: 1159, width: 201, height: 101),
            drawRect: CGRect(x: -0.25, y: -0.25, width: 100.5, height: 50.5)))
    }

    @Test("选区裁剪计划：部分越界时只绘制有效区域，不拉伸铺满选区")
    func cropPlanPartiallyOutOfBoundsDoesNotStretch() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        // 右侧超出 50pt，底部超出 20pt
        let selection = CGRect(x: 900, y: -20, width: 150, height: 100)
        let plan = CaptureCoordinateConverter.cropPlan(
            selection: selection, screenFrame: screen, scale: 2,
            imagePixelSize: CGSize(width: 2000, height: 1600))
        // pixelRect = (1800, 1440, 300, 200) -> 裁剪到 imageBounds = (1800, 1440, 200, 160)
        // drawRect 在选区左下原点坐标系中：x = 0, y = (1640 - 1600) / 2 = 20, w = 100, h = 80
        #expect(plan == SelectionCropPlan(
            cropPixelRect: CGRect(x: 1800, y: 1440, width: 200, height: 160),
            drawRect: CGRect(x: 0, y: 20, width: 100, height: 80)))
    }

    @Test("选区裁剪计划：完全越界或非法参数返回 nil")
    func cropPlanInvalidOrOutsideReturnsNil() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let outside = CaptureCoordinateConverter.cropPlan(
            selection: CGRect(x: 1200, y: 100, width: 100, height: 100),
            screenFrame: screen, scale: 2,
            imagePixelSize: CGSize(width: 2000, height: 1600))
        #expect(outside == nil)
        let badScale = CaptureCoordinateConverter.cropPlan(
            selection: CGRect(x: 100, y: 100, width: 100, height: 100),
            screenFrame: screen, scale: 0,
            imagePixelSize: CGSize(width: 2000, height: 1600))
        #expect(badScale == nil)
    }
}

@Suite("AutoSaveFilename")
struct AutoSaveFilenameTests {

    private func fixedDate() -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 30
        components.hour = 10
        components.minute = 16
        components.second = 35
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar.date(from: components)!
    }

    @Test("时间戳文件名格式")
    func timestampFilename() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let name = AutoSaveFilename.fileName(for: fixedDate(), calendar: calendar)
        #expect(name == "Clipin_20261230_101635.png")
    }

    @Test("重名加序号递增")
    func uniqueNameAddsSuffix() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let existing: Set<String> = [
            "Clipin_20261230_101635.png",
            "Clipin_20261230_101635_1.png",
        ]
        let name = AutoSaveFilename.uniqueFileName(
            for: fixedDate(), calendar: calendar, existing: existing)
        #expect(name == "Clipin_20261230_101635_2.png")
    }

    @Test("无重名直接用时间戳名")
    func uniqueNameWithoutCollision() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let name = AutoSaveFilename.uniqueFileName(
            for: fixedDate(), calendar: calendar, existing: [])
        #expect(name == "Clipin_20261230_101635.png")
    }

    @Test("选区吸附设备像素网格")
    func snappedToPixelGrid() {
        let rect = CGRect(x: 100.37, y: 50.24, width: 200.3, height: 100.8)
        let snapped = CaptureMetrics.snapped(rect, scale: 2)
        #expect(snapped == CGRect(x: 100.5, y: 50, width: 200, height: 101))
        let unit = CaptureMetrics.snapped(rect, scale: 1)
        #expect(unit == CGRect(x: 100, y: 50, width: 201, height: 101))
    }
}

@Suite("WindowSelectionGeometry")
struct WindowSelectionGeometryTests {
    @Test("Quartz 左上坐标换算 AppKit 左下坐标")
    func convertsQuartzFrame() {
        let frame = WindowSelectionGeometry.appKitFrame(
            fromQuartzFrame: CGRect(x: 100, y: 50, width: 800, height: 600),
            primaryScreenHeight: 900)
        #expect(frame == CGRect(x: 100, y: 250, width: 800, height: 600))
    }

    @Test("重叠窗口取最前面一个")
    func picksFrontmostWindow() {
        let browser = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let dialog = CGRect(x: 300, y: 200, width: 400, height: 300)
        let hit = WindowSelectionGeometry.frontmost(
            at: CGPoint(x: 400, y: 300),
            candidates: [dialog, browser],
            in: CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(hit == dialog)
    }

    @Test("窗口出界时钳制到屏幕内，桌面空白不命中")
    func clipsToScreenAndMissesDesktop() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let hit = WindowSelectionGeometry.frontmost(
            at: CGPoint(x: 1400, y: 850),
            candidates: [CGRect(x: 1000, y: 700, width: 800, height: 400)],
            in: screen)
        #expect(hit == CGRect(x: 1000, y: 700, width: 440, height: 200))
        #expect(WindowSelectionGeometry.frontmost(
            at: CGPoint(x: 20, y: 20),
            candidates: [CGRect(x: 100, y: 100, width: 400, height: 300)],
            in: screen) == nil)
    }

    @Test("按 CGWindowList Z-order 过滤透明/非普通层/自身/过小窗口并保持从前到后顺序")
    func filtersAndPreservesZOrder() {
        let raw: [WindowSelectionGeometry.WindowCandidate] = [
            // 自身窗口 -> 排除
            .init(quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), layer: 0, alpha: 1, ownerPID: 999),
            // 透明幽灵窗 -> 排除
            .init(quartzFrame: CGRect(x: 100, y: 100, width: 600, height: 400), layer: 0, alpha: 0, ownerPID: 100),
            // 非普通层级（菜单栏/悬浮层） -> 排除
            .init(quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 40), layer: 25, alpha: 1, ownerPID: 101),
            // 过小窗口 -> 排除
            .init(quartzFrame: CGRect(x: 200, y: 200, width: 30, height: 30), layer: 0, alpha: 1, ownerPID: 102),
            // 最上层有效窗口
            .init(quartzFrame: CGRect(x: 200, y: 100, width: 500, height: 400), layer: 0, alpha: 1, ownerPID: 200),
            // 下层有效窗口
            .init(quartzFrame: CGRect(x: 0, y: 0, width: 1200, height: 800), layer: 0, alpha: 1, ownerPID: 201),
        ]
        let frames = WindowSelectionGeometry.orderedAppKitFrames(
            from: raw, excludingPID: 999, primaryScreenHeight: 900)
        #expect(frames.count == 2)
        // 保持从前到后顺序，最上层窗口排第一。
        #expect(frames[0] == CGRect(x: 200, y: 400, width: 500, height: 400))
        #expect(frames[1] == CGRect(x: 0, y: 100, width: 1200, height: 800))
    }
}
