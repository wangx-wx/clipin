import CoreGraphics
import Foundation
import Testing
import ClipinCore

@Suite("PinState")
struct PinStateTests {
    @Test("透明度钳制在 0.1...1.0")
    func opacityClamped() {
        var pin = PinState(
            frame: CGRect(x: 0, y: 0, width: 200, height: 100),
            pixelWidth: 400, pixelHeight: 200, opacity: 2)
        #expect(pin.opacity == 1.0)
        pin.opacity = 0.01
        #expect(pin.opacity == 0.1)
        pin.opacity = 0.55
        #expect(pin.opacity == 0.55)
    }

    @Test("默认带窗口阴影，标题含序号与像素尺寸")
    func defaultsAndTitle() {
        let pin = PinState(
            sequence: 3, frame: .zero, pixelWidth: 1280, pixelHeight: 720)
        #expect(pin.hasShadow == true)
        #expect(pin.title == "贴图 3 · 1280×720")
    }
}

@Suite("PinCollection")
struct PinCollectionTests {
    private func frame(_ x: CGFloat) -> CGRect {
        CGRect(x: x, y: 0, width: 100, height: 50)
    }

    @Test("多张独立新增，序号递增")
    func addMultiple() {
        var pins = PinCollection()
        let a = pins.add(frame: frame(0), pixelWidth: 200, pixelHeight: 100)
        let b = pins.add(frame: frame(10), pixelWidth: 300, pixelHeight: 150)
        #expect(pins.pins.count == 2)
        #expect(a.id != b.id)
        #expect(a.sequence == 1)
        #expect(b.sequence == 2)
    }

    @Test("关闭单张不影响其他，全部关闭清空")
    func closeOneAndAll() {
        var pins = PinCollection()
        let a = pins.add(frame: frame(0), pixelWidth: 10, pixelHeight: 10)
        _ = pins.add(frame: frame(10), pixelWidth: 10, pixelHeight: 10)
        pins.close(id: a.id)
        #expect(pins.pins.count == 1)
        #expect(pins[a.id] == nil)
        pins.closeAll()
        #expect(pins.pins.isEmpty)
    }

    @Test("阴影开关逐张独立，编辑回贴更新像素尺寸")
    func shadowAndPixelsPerPin() {
        var pins = PinCollection()
        let a = pins.add(frame: frame(0), pixelWidth: 10, pixelHeight: 10)
        let b = pins.add(frame: frame(10), pixelWidth: 10, pixelHeight: 10)
        pins.setShadow(false, id: a.id)
        pins.updatePixels(width: 800, height: 600, id: b.id)
        #expect(pins[a.id]?.hasShadow == false)
        #expect(pins[b.id]?.hasShadow == true)
        #expect(pins[b.id]?.pixelWidth == 800)
        #expect(pins[b.id]?.pixelHeight == 600)
    }

    @Test("更新位置尺寸与透明度")
    func updateFrameAndOpacity() {
        var pins = PinCollection()
        let a = pins.add(frame: frame(0), pixelWidth: 10, pixelHeight: 10)
        pins.updateFrame(CGRect(x: 5, y: 6, width: 80, height: 40), id: a.id)
        pins.setOpacity(0.3, id: a.id)
        #expect(pins[a.id]?.frame == CGRect(x: 5, y: 6, width: 80, height: 40))
        #expect(pins[a.id]?.opacity == 0.3)
    }

    @Test("对不存在 id 操作不崩溃")
    func unknownIDNoOp() {
        var pins = PinCollection()
        let ghost = UUID()
        pins.close(id: ghost)
        pins.setShadow(false, id: ghost)
        pins.updatePixels(width: 1, height: 1, id: ghost)
        pins.setOpacity(0.5, id: ghost)
        pins.updateFrame(.zero, id: ghost)
        #expect(pins.pins.isEmpty)
    }

    @Test("按内容键防重：已有贴图命中返回原项，关闭后允许重新贴出")
    func deduplicatesByContentKey() {
        var pins = PinCollection()
        let first = pins.add(
            frame: CGRect(x: 0, y: 0, width: 200, height: 100),
            pixelWidth: 400, pixelHeight: 200,
            contentKey: "img:abc123")
        #expect(pins.pin(forContentKey: "img:abc123")?.id == first.id)
        #expect(pins.pin(forContentKey: "img:other") == nil)

        pins.close(id: first.id)
        #expect(pins.pin(forContentKey: "img:abc123") == nil)

        let second = pins.add(
            frame: CGRect(x: 0, y: 0, width: 200, height: 100),
            pixelWidth: 400, pixelHeight: 200,
            contentKey: "img:abc123")
        #expect(pins.pin(forContentKey: "img:abc123")?.id == second.id)
        pins.closeAll()
        #expect(pins.pin(forContentKey: "img:abc123") == nil)
    }

    @Test("超出最大数量上限时淘汰最早贴图并返回被淘汰 id")
    func evictsOldestWhenExceedingMaxCount() {
        var pins = PinCollection(maxCount: 3)
        #expect(PinCollection().maxCount == 10)
        let a = pins.add(frame: frame(0), pixelWidth: 10, pixelHeight: 10)
        let b = pins.add(frame: frame(10), pixelWidth: 10, pixelHeight: 10)
        let c = pins.add(frame: frame(20), pixelWidth: 10, pixelHeight: 10)
        #expect(pins.trimToMaxCount().isEmpty)
        let d = pins.add(frame: frame(30), pixelWidth: 10, pixelHeight: 10)
        let evicted = pins.trimToMaxCount()
        #expect(evicted == [a.id])
        #expect(pins.pins.map(\.id) == [b.id, c.id, d.id])
    }
}

@Suite("PinGeometry")
struct PinGeometryTests {
    let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test("Retina 实际像素换算逻辑尺寸并居中")
    func initialFrameRetina() {
        let frame = PinGeometry.initialFrame(
            pixelSize: CGSize(width: 800, height: 400),
            backingScale: 2, visibleFrame: visible)
        #expect(frame.size == CGSize(width: 400, height: 200))
        #expect(frame.midX == visible.midX)
        #expect(frame.midY == visible.midY)
    }

    @Test("超屏图片等比缩小到屏幕 80% 内")
    func initialFrameOversized() {
        let frame = PinGeometry.initialFrame(
            pixelSize: CGSize(width: 4000, height: 2000),
            backingScale: 2, visibleFrame: visible)
        #expect(frame.width == 800)
        #expect(frame.height == 400)
        #expect(visible.contains(frame))
    }

    @Test("小图不放大")
    func initialFrameSmallNotUpscaled() {
        let frame = PinGeometry.initialFrame(
            pixelSize: CGSize(width: 100, height: 50),
            backingScale: 2, visibleFrame: visible)
        #expect(frame.size == CGSize(width: 50, height: 25))
    }

    @Test("缩放比例钳制与百分比文案")
    func zoomClampAndPercent() {
        #expect(PinGeometry.clampedScale(0.01) == 0.1)
        #expect(PinGeometry.clampedScale(99) == 4.0)
        #expect(PinGeometry.clampedScale(1.25) == 1.25)
        #expect(PinGeometry.percentText(scale: 1.0) == "100%")
        #expect(PinGeometry.percentText(scale: 1.254) == "125%")
        #expect(PinGeometry.percentText(scale: 0.5) == "50%")
    }

    @Test("以锚点缩放保持锚点相对位置与宽高比")
    func zoomAroundAnchor() {
        let frame = CGRect(x: 100, y: 100, width: 200, height: 100)
        let base = CGSize(width: 200, height: 100)
        let zoomed = PinGeometry.frame(
            zooming: frame, baseSize: base, toScale: 2,
            anchor: CGPoint(x: 200, y: 150))
        #expect(zoomed.size == CGSize(width: 400, height: 200))
        // 锚点原在中心，缩放后仍在中心。
        #expect(zoomed.midX == 200)
        #expect(zoomed.midY == 150)
    }

    @Test("缩放超限按钳制比例")
    func zoomClampedFrame() {
        let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        let zoomed = PinGeometry.frame(
            zooming: frame, baseSize: frame.size, toScale: 100,
            anchor: CGPoint(x: 100, y: 50))
        #expect(zoomed.width == 800)
    }

    @Test("当前缩放比例由宽度与基准宽度得出")
    func currentScale() {
        #expect(PinGeometry.scale(
            frame: CGRect(x: 0, y: 0, width: 300, height: 150),
            baseSize: CGSize(width: 200, height: 100)) == 1.5)
    }

    @Test("原位贴图用选区 frame，不居中不缩小")
    func preferredFrameKeepsSelection() {
        let selection = CGRect(x: 100, y: 600, width: 1200, height: 280)
        let frame = PinGeometry.frame(preferred: selection, visibleFrame: visible)
        #expect(frame == selection)
    }

    @Test("拖动钳制至少保留一部分在屏幕内")
    func dragClampKeepsPartVisible() {
        let frame = CGRect(x: -500, y: 900, width: 200, height: 100)
        let clamped = PinGeometry.clampedOrigin(frame: frame, visibleFrame: visible)
        #expect(clamped.maxX >= 48)
        #expect(clamped.minY <= visible.maxY - 48)
        let inside = CGRect(x: 10, y: 10, width: 200, height: 100)
        #expect(PinGeometry.clampedOrigin(frame: inside, visibleFrame: visible) == inside)
    }

}
