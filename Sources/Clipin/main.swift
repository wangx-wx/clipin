import AppKit

// 菜单栏常驻应用：accessory 模式，无 Dock 图标（打包时 Info.plist 另设 LSUIElement）。
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    let app = NSApplication.shared
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
