import AppKit

/// UI 规格的品牌色：固定品牌蓝，蓝白基调；外观跟随系统深浅色。
enum Theme {
    /// 浅色 #007AFF，深色 #0A84FF（保证深色下对比度）。
    static let accent = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255, alpha: 1)
        }
        return NSColor(srgbRed: 0x00 / 255, green: 0x7A / 255, blue: 0xFF / 255, alpha: 1)
    }

    /// 1px 物理像素细线宽度：1x 屏用 1.0pt 避免亚像素发虚，2x Retina 屏用 0.5pt。
    @MainActor
    static func hairlineWidth(for view: NSView) -> CGFloat {
        let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0
        return 1.0 / max(1.0, scale)
    }
}
