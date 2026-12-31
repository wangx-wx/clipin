import AppKit
import ApplicationServices

/// 自动粘贴：辅助功能授权检查/引导 + 模拟 ⌘V。
/// 权限按需索取：仅用户打开自动粘贴开关时才引导，首次启动不提。
enum AutoPaste {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// 弹窗说明用途并提供直达系统设置入口。
    /// 返回 true 表示已授权可生效；未授权返回 false，开关应保持关闭。
    @MainActor
    static func requestAuthorizationIfNeeded() -> Bool {
        if isTrusted { return true }
        // 先触发系统授权提示（把 Clipin 加入辅助功能列表）。
        // kAXTrustedCheckOptionPrompt 在 SDK 中是非 const 全局变量，
        // Swift 6 并发检查下引用报错；其值即字符串 "AXTrustedCheckOptionPrompt"，直接用字面量。
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        let alert = NSAlert()
        alert.messageText = "自动粘贴需要辅助功能授权"
        alert.informativeText = """
            开启后，在剪切板历史中选中条目会自动粘贴到当前应用。\
            Clipin 仅用此权限模拟一次 ⌘V，不读取其他应用内容。

            请在「系统设置 → 隐私与安全性 → 辅助功能」中打开 Clipin（若系统提示\
            「系统与 App 保护覆盖」也请放行）。如更新或重装后仍不生效，请先点「-」删除旧项、\
            再点「+」重新添加并重启 Clipin。
            """
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            openAccessibilitySettings()
        }
        return isTrusted
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        NSWorkspace.shared.open(url)
    }

    /// 授权被撤销时退回只复制的提示。
    @MainActor
    static func notifyTrustRevoked() {
        let alert = NSAlert()
        alert.messageText = "已复制，未自动粘贴"
        alert.informativeText = "辅助功能授权已被撤销，自动粘贴已退回只复制。可在系统设置中重新授权。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    /// 模拟 ⌘V。调用前须确认 isTrusted 且目标应用已激活。
    static func simulatePaste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKeyCode: CGKeyCode = 9 // V
        guard let keyDown = CGEvent(
                keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(
                keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false)
        else { return }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
