import AppKit
import ClipinCore
import Testing
@testable import ClipinApp

@Suite("PinManager UI", .serialized)
@MainActor
struct PinManagerUITests {

    private static func makePNG(color: NSColor, width: Int = 120, height: Int = 80) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0)!
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        color.setFill()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: width, height: height)).fill()
        ctx.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    @Test("不同截图可连续贴出多张，互不覆盖")
    func pinMultipleDifferentScreenshots() {
        UITestSupport.ensureAppReady()
        let manager = PinManager()
        defer { manager.closeAll() }

        let png1 = Self.makePNG(color: .systemRed, width: 120, height: 80)
        let png2 = Self.makePNG(color: .systemBlue, width: 140, height: 90)
        let png3 = Self.makePNG(color: .systemGreen, width: 160, height: 100)

        #expect(manager.pin(pngData: png1, contentKey: "img:\(ContentHash.sha256Hex(png1))"))
        #expect(manager.pin(pngData: png2, contentKey: "img:\(ContentHash.sha256Hex(png2))"))
        #expect(manager.pin(pngData: png3, contentKey: "img:\(ContentHash.sha256Hex(png3))"))
        #expect(manager.pins.count == 3)
    }

    @Test("通过 pinFromPasteboard 连续贴出两张不同图片应同时存在两张")
    func pinFromPasteboardSupportsMultipleDistinctImages() {
        UITestSupport.ensureAppReady()
        let manager = PinManager()
        defer { manager.closeAll() }

        let png1 = Self.makePNG(color: .systemOrange, width: 100, height: 70)
        let png2 = Self.makePNG(color: .systemPurple, width: 110, height: 75)

        PNGExport.copyToPasteboard(png1)
        #expect(manager.pinFromPasteboard())
        #expect(manager.pins.count == 1)

        // 同图再按一次不重复新建
        #expect(manager.pinFromPasteboard())
        #expect(manager.pins.count == 1)

        // 换新图后应贴出第 2 张
        PNGExport.copyToPasteboard(png2)
        #expect(manager.pinFromPasteboard())
        #expect(manager.pins.count == 2)
    }

    @Test("连按 ⌥3：最新图已在屏上时自动顺延贴出历史中尚未贴出的截图，全部贴完不重复新建")
    func pinFromPasteboardCascadesToUnpinnedHistoryImages() {
        UITestSupport.ensureAppReady()
        let manager = PinManager()
        defer { manager.closeAll() }

        let png1 = Self.makePNG(color: .systemRed, width: 100, height: 60)
        let png2 = Self.makePNG(color: .systemGreen, width: 110, height: 65)
        let png3 = Self.makePNG(color: .systemBlue, width: 120, height: 70)
        let historyImages: [(data: Data, key: String)] = [
            (png3, "img:\(ContentHash.sha256Hex(png3))"),
            (png2, "img:\(ContentHash.sha256Hex(png2))"),
            (png1, "img:\(ContentHash.sha256Hex(png1))"),
        ]
        let fallback: (Set<String>) -> (data: Data, contentKey: String)? = { pinnedKeys in
            guard let next = historyImages.first(where: { !pinnedKeys.contains($0.key) }) else {
                return nil
            }
            return (next.data, next.key)
        }

        // 模拟连截 3 张图后系统剪切板只有最后一张 png3
        PNGExport.copyToPasteboard(png3)

        // 第 1 次按 ⌥3：贴出 png3
        #expect(manager.pinFromPasteboard(fallbackImageProvider: fallback))
        #expect(manager.pins.count == 1)

        // 第 2 次按 ⌥3：png3 已在屏上，自动顺延贴出 png2
        #expect(manager.pinFromPasteboard(fallbackImageProvider: fallback))
        #expect(manager.pins.count == 2)

        // 第 3 次按 ⌥3：顺延贴出 png1
        #expect(manager.pinFromPasteboard(fallbackImageProvider: fallback))
        #expect(manager.pins.count == 3)

        // 第 4 次按 ⌥3：全部 3 张都已在屏上，不重复新建
        #expect(manager.pinFromPasteboard(fallbackImageProvider: fallback))
        #expect(manager.pins.count == 3)
    }
}
