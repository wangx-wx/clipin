import ClipinApp

// 菜单栏常驻应用入口（accessory 模式，无 Dock 图标）。
MainActor.assumeIsolated {
    ClipinLauncher.run()
}
