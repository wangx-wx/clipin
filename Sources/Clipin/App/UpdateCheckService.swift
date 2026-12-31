import AppKit
import ClipinCore

/// 手动检查更新服务：仅用户主动点击时发起 1 次轻量 GitHub Releases API 请求，
/// 平时零后台联网、零第三方依赖、不上传任何本机数据。
@MainActor
enum UpdateCheckService {
    private static let latestReleaseAPI = URL(
        string: "https://api.github.com/repos/wangx-wx/clipin/releases/latest")!
    private static let releasesPageURL = URL(
        string: "https://github.com/wangx-wx/clipin/releases")!

    private static var checking = false

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }

    static func checkForUpdates() {
        guard !checking else { return }
        checking = true
        let version = currentVersion

        Task {
            defer { checking = false }
            do {
                var request = URLRequest(url: latestReleaseAPI, timeoutInterval: 10)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("Clipin/\(version)", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    presentFailure(message: "暂未获取到发布信息，可前往 GitHub Releases 页面查看。")
                    return
                }
                let release = try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
                guard let result = UpdateChecker.evaluate(currentVersion: version, release: release) else {
                    presentFailure(message: "无法解析最新版本号，请前往 GitHub Releases 查看。")
                    return
                }
                presentResult(result)
            } catch {
                presentFailure(message: "网络连接失败，请稍后重试或直接访问 GitHub Releases。")
            }
        }
    }

    private static func presentResult(_ result: UpdateCheckResult) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        switch result {
        case .upToDate(let current):
            alert.messageText = "当前已是最新版本"
            alert.informativeText = "Clipin v\(current) 已是最新公开版本。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        case .updateAvailable(let latest, let url, let notes):
            alert.messageText = "发现新版本 v\(latest)"
            let preview = notes.isEmpty
                ? "当前版本 v\(currentVersion)，可前往下载最新 .dmg 安装包。"
                : String(notes.prefix(320))
            alert.informativeText = preview
            alert.addButton(withTitle: "前往下载")
            alert.addButton(withTitle: "稍后")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private static func presentFailure(message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "检查更新未完成"
        alert.informativeText = message
        alert.addButton(withTitle: "打开 Releases 页面")
        alert.addButton(withTitle: "关闭")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(releasesPageURL)
        }
    }
}
