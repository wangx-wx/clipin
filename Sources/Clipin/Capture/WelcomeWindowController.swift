import AppKit

/// 屏幕录制权限：按需索取。首次启动欢迎窗引导一次；
/// 之后点截图时温和提醒，不反复打扰。
enum ScreenCapturePermission {
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func openSettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        else { return }
        NSWorkspace.shared.open(url)
    }

    private static let requestedDefaultsKey = "clipin.screenCapture.requested.v1"

    /// 点截图时未授权：只弹一个提示。首次用系统弹窗（同时把应用
    /// 注册进系统设置的权限列表），之后用自有引导框，不叠加。
    @MainActor
    static func requestAndGuide() {
        if isGranted { return }
        if !UserDefaults.standard.bool(forKey: requestedDefaultsKey) {
            UserDefaults.standard.set(true, forKey: requestedDefaultsKey)
            _ = CGRequestScreenCaptureAccess()
            return
        }
        let alert = NSAlert()
        alert.messageText = "截图需要屏幕录制权限"
        alert.informativeText = """
            Clipin 需要 macOS「屏幕录制」权限才能截图，截图内容只存本机。\
            请在系统设置中允许 Clipin 后再试。
            """
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            openSettings()
        }
    }
}

/// 首次启动欢迎窗（蓝白）：简述三功能、说明屏幕录制权限与内容只存本机；
/// 主按钮直达系统设置，授权后自动检测关闭。只出现一次。
@MainActor
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    static let shownDefaultsKey = "clipin.welcome.shown.v1"

    private var pollTimer: Timer?
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 440, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        window.title = "欢迎使用 Clipin"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        window.contentView = makeContentView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 首次启动且未授权时才显示；已授权或已显示过则不打扰。
    static func shouldShow(defaults: UserDefaults = .standard) -> Bool {
        !ScreenCapturePermission.isGranted
            && !defaults.bool(forKey: shownDefaultsKey)
    }

    func show() {
        UserDefaults.standard.set(true, forKey: Self.shownDefaultsKey)
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        // 授权后自动检测并关闭。
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if ScreenCapturePermission.isGranted {
                    self.close()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func windowWillClose(_ notification: Notification) {
        pollTimer?.invalidate()
        pollTimer = nil
        onClose()
    }

    private func makeContentView() -> NSView {
        let title = NSTextField(labelWithString: "Clipin")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        title.textColor = Theme.accent

        let subtitle = NSTextField(labelWithString: "轻量截图、贴图与剪切板历史")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor

        let features = NSTextField(wrappingLabelWithString: """
            • 快速截图 ⌥⌘A，自定义截图标注 ⌥⌘S
            • 图片贴图置顶 ⌥⌘P
            • 剪切板历史 ⌥⌘V，文字与图片可搜索找回

            截图需要 macOS「屏幕录制」权限。所有内容只存本机，不联网、不上传。
            """)
        features.font = .systemFont(ofSize: 13)

        let openButton = NSButton(
            title: "打开系统设置授权",
            target: self,
            action: #selector(openSettings(_:)))
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"
        openButton.contentTintColor = Theme.accent

        let laterButton = NSButton(
            title: "稍后再说",
            target: self,
            action: #selector(closeWindow(_:)))
        laterButton.bezelStyle = .rounded

        let buttonRow = NSStackView(views: [laterButton, openButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 12
        buttonRow.alignment = .centerY

        let stack = NSStackView(views: [title, subtitle, features, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 32, bottom: 28, right: 32)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    @objc private func openSettings(_ sender: NSButton) {
        // 只开系统设置，不再叠系统弹窗；应用已由首次请求注册进列表，
        // 未注册时点截图会走首次系统弹窗。
        ScreenCapturePermission.openSettings()
    }

    @objc private func closeWindow(_ sender: NSButton) {
        close()
    }
}
