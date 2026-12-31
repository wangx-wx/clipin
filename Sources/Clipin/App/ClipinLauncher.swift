import AppKit

/// 菜单栏应用启动入口：供可执行目标 `Clipin` 调用，同时允许 `ClipinUITests` 直接导入 `ClipinApp`。
public enum ClipinLauncher {
    @MainActor
    public static func run() {
        let delegate = AppDelegate()
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
