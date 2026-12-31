import AppKit
import ClipinCore

/// 菜单栏入口：方案 A 取景钉角单色模板图标与原生菜单。
@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let onAction: (AppAction) -> Void
    private let openSettings: () -> Void
    private let onPinMenuAction: (PinMenuAction) -> Void

    init(
        onAction: @escaping (AppAction) -> Void,
        openSettings: @escaping () -> Void,
        onPinMenuAction: @escaping (PinMenuAction) -> Void
    ) {
        self.onAction = onAction
        self.openSettings = openSettings
        self.onPinMenuAction = onPinMenuAction
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        if let button = statusItem.button {
            button.image = Self.makeTemplateIcon()
            button.setAccessibilityLabel("Clipin")
        }
    }

    func rebuildMenu(settings: Settings, pins: [PinState] = []) {
        let menu = NSMenu()
        for action in AppAction.allCases where action != .pin {
            let item = NSMenuItem(
                title: action.displayName,
                action: #selector(menuAction(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = action.rawValue
            // 菜单 keyEquivalent 只接受单字符；Space/F1/方向键等特殊键
            // 无法在菜单中表达，此时不显示（全局热键本身仍生效）。
            if let hotkey = settings.hotkeys[action],
               hotkey.keyLabel.count == 1,
               hotkey.keyLabel.unicodeScalars.allSatisfy({ $0.isASCII }) {
                item.keyEquivalent = hotkey.keyLabel.lowercased()
                item.keyEquivalentModifierMask = Self.modifierMask(hotkey.modifiers)
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(settingsAction(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(checkUpdatesAction(_:)),
            keyEquivalent: ""
        )
        updateItem.target = self
        menu.addItem(updateItem)

        let aboutItem = NSMenuItem(
            title: "关于 Clipin",
            action: #selector(aboutAction(_:)),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(
            title: "退出 Clipin",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let action = AppAction(rawValue: rawValue)
        else { return }
        onAction(action)
    }

    @objc private func settingsAction(_ sender: NSMenuItem) {
        openSettings()
    }

    @objc private func checkUpdatesAction(_ sender: NSMenuItem) {
        UpdateCheckService.checkForUpdates()
    }

    @objc private func aboutAction(_ sender: NSMenuItem) {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(
            string: "轻量级 macOS 截图、贴图与剪切板工具\n纯本地运行 · 零第三方依赖",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: UpdateCheckService.currentVersion,
            .version: "",
            .credits: credits,
        ])
    }

    private static func modifierMask(_ modifiers: HotkeyModifiers) -> NSEvent.ModifierFlags {
        var mask: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { mask.insert(.command) }
        if modifiers.contains(.option) { mask.insert(.option) }
        if modifiers.contains(.control) { mask.insert(.control) }
        if modifiers.contains(.shift) { mask.insert(.shift) }
        return mask
    }

    /// 程序绘制方案 A 菜单栏单色模板图标：三边取景角框 + 右上角图钉。模板图随菜单栏深浅自动反色。
    private static func makeTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            // 三边圆角取景角框（左上、左下、右下）
            let corners = NSBezierPath()
            corners.lineWidth = 1.6
            corners.lineCapStyle = .round
            corners.lineJoinStyle = .round

            // 左上角
            corners.move(to: NSPoint(x: 3.0, y: 7.0))
            corners.appendArc(from: NSPoint(x: 3.0, y: 3.0), to: NSPoint(x: 8.0, y: 3.0), radius: 1.8)
            corners.line(to: NSPoint(x: 8.0, y: 3.0))

            // 左下角
            corners.move(to: NSPoint(x: 3.0, y: 11.0))
            corners.appendArc(from: NSPoint(x: 3.0, y: 15.0), to: NSPoint(x: 8.0, y: 15.0), radius: 1.8)
            corners.line(to: NSPoint(x: 8.0, y: 15.0))

            // 右下角
            corners.move(to: NSPoint(x: 15.0, y: 10.5))
            corners.appendArc(from: NSPoint(x: 15.0, y: 15.0), to: NSPoint(x: 10.5, y: 15.0), radius: 1.8)
            corners.line(to: NSPoint(x: 10.5, y: 15.0))
            corners.stroke()

            // 右上角图钉圆头 + 斜向针脚
            let pinHead = NSBezierPath(
                ovalIn: NSRect(x: 10.9, y: 1.9, width: 5.2, height: 5.2)
            )
            pinHead.fill()

            let pinStem = NSBezierPath()
            pinStem.move(to: NSPoint(x: 11.8, y: 6.2))
            pinStem.line(to: NSPoint(x: 9.5, y: 8.5))
            pinStem.lineWidth = 1.5
            pinStem.lineCapStyle = .round
            pinStem.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
