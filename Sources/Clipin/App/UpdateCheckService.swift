import AppKit
import ClipinCore

/// 检查更新与一键应用内更新服务（零第三方依赖、平时零后台联网）：
/// 用户手动触发 → 请求 GitHub Releases latest → 支持一键下载 DMG、校验 SHA-256、替换并重启。
@MainActor
enum UpdateCheckService {
    private static let latestReleaseAPI = URL(
        string: "https://api.github.com/repos/wangx-wx/clipin/releases/latest")!
    private static let releasesPageURL = URL(
        string: "https://github.com/wangx-wx/clipin/releases")!

    private static var busy = false

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }

    static func checkForUpdates() {
        guard !busy else { return }
        busy = true
        let version = currentVersion
        ClipinLog.info("update", "checking updates (current=v\(version))")

        Task {
            do {
                var request = URLRequest(url: latestReleaseAPI, timeoutInterval: 12)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("Clipin/\(version)", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode) else {
                    busy = false
                    ClipinLog.error("update", "latest release HTTP status invalid")
                    presentFailure(message: "暂未获取到发布信息，可前往 GitHub Releases 页面查看。")
                    return
                }
                let release = try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
                guard let result = UpdateChecker.evaluate(
                    currentVersion: version, release: release) else {
                    busy = false
                    ClipinLog.error("update", "failed to parse version tag=\(release.tagName)")
                    presentFailure(message: "无法解析最新版本号，请前往 GitHub Releases 查看。")
                    return
                }
                busy = false
                presentResult(result, release: release)
            } catch {
                busy = false
                ClipinLog.error("update", "check failed: \(error.localizedDescription)")
                presentFailure(message: "网络连接失败，请稍后重试或直接访问 GitHub Releases。")
            }
        }
    }

    private static func presentResult(_ result: UpdateCheckResult, release: GitHubReleaseInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        switch result {
        case .upToDate(let current):
            ClipinLog.info("update", "already up to date (v\(current))")
            alert.messageText = "当前已是最新版本"
            alert.informativeText = "Clipin v\(current) 已是最新公开版本。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        case .updateAvailable(let latest, let url, let notes):
            ClipinLog.info("update", "update available: v\(latest)")
            alert.messageText = "发现新版本 v\(latest)"
            let preview = notes.isEmpty
                ? "当前版本 v\(currentVersion)，是否立即下载并更新？"
                : String(notes.prefix(320))
            alert.informativeText = preview
            if let dmgURL = release.dmgDownloadURL {
                alert.addButton(withTitle: "立即更新")
                alert.addButton(withTitle: "前往下载")
                alert.addButton(withTitle: "稍后")
                let choice = alert.runModal()
                if choice == .alertFirstButtonReturn {
                    downloadAndInstall(
                        dmgURL: dmgURL,
                        sha256URL: release.sha256DownloadURL,
                        latestVersion: latest,
                        fallbackPageURL: url)
                } else if choice == .alertSecondButtonReturn {
                    NSWorkspace.shared.open(url)
                }
            } else {
                alert.addButton(withTitle: "前往下载")
                alert.addButton(withTitle: "稍后")
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    // MARK: - 应用内下载、校验、替换并重启

    private static func downloadAndInstall(
        dmgURL: URL,
        sha256URL: URL?,
        latestVersion: String,
        fallbackPageURL: URL
    ) {
        guard !busy else { return }
        let currentAppURL = Bundle.main.bundleURL
        guard currentAppURL.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: currentAppURL.deletingLastPathComponent().path) else {
            presentFailure(
                message: "当前安装目录不可直接写入，请前往 GitHub Releases 手动下载替换。",
                fallbackURL: fallbackPageURL)
            return
        }

        busy = true
        let progressPanel = makeProgressPanel(version: latestVersion)
        progressPanel.center()
        progressPanel.makeKeyAndOrderFront(nil)

        Task {
            defer {
                progressPanel.orderOut(nil)
                busy = false
            }
            do {
                try await performInstall(
                    dmgURL: dmgURL,
                    sha256URL: sha256URL,
                    targetAppURL: currentAppURL)
                ClipinLog.info("update", "installed v\(latestVersion), relaunching")
                relaunch(appURL: currentAppURL)
            } catch {
                ClipinLog.error("update", "auto-install failed: \(error.localizedDescription)")
                presentFailure(
                    message: "自动更新失败（\(error.localizedDescription)），请前往 Releases 页面手动下载安装。",
                    fallbackURL: fallbackPageURL)
            }
        }
    }

    private nonisolated static func performInstall(
        dmgURL: URL,
        sha256URL: URL?,
        targetAppURL: URL
    ) async throws {
        let start = CFAbsoluteTimeGetCurrent()
        let (dmgData, dmgResp) = try await URLSession.shared.data(from: dmgURL)
        guard let http = dmgResp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw UpdateInstallError.downloadFailed
        }
        if let sha256URL {
            let (shaData, shaResp) = try await URLSession.shared.data(from: sha256URL)
            if let shaHTTP = shaResp as? HTTPURLResponse, (200...299).contains(shaHTTP.statusCode),
               let shaText = String(data: shaData, encoding: .utf8),
               !UpdateChecker.verify(data: dmgData, expectedSHA256Text: shaText) {
                throw UpdateInstallError.checksumMismatch
            }
        }
        ClipinLog.info(
            "update",
            "downloaded \(dmgData.count / 1024)KB in \(ClipinLog.elapsedMs(since: start))ms")

        let fm = FileManager.default
        let workDir = fm.temporaryDirectory
            .appendingPathComponent("clipin-update-\(UUID().uuidString)", isDirectory: true)
        let dmgFile = workDir.appendingPathComponent("Clipin.dmg")
        let mountDir = workDir.appendingPathComponent("mount", isDirectory: true)
        try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        try dmgData.write(to: dmgFile, options: .atomic)

        try runProcess("/usr/bin/hdiutil", [
            "attach", "-nobrowse", "-quiet", "-readonly",
            "-mountpoint", mountDir.path, dmgFile.path,
        ])
        defer {
            _ = try? runProcess("/usr/bin/hdiutil", ["detach", "-quiet", mountDir.path])
        }

        let mountedApp = mountDir.appendingPathComponent("Clipin.app")
        guard fm.fileExists(atPath: mountedApp.path) else {
            throw UpdateInstallError.appNotFoundInDMG
        }

        let stagingApp = targetAppURL.deletingLastPathComponent()
            .appendingPathComponent(".Clipin-update-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: stagingApp) }
        try fm.copyItem(at: mountedApp, to: stagingApp)
        _ = try? runProcess("/usr/bin/xattr", ["-dr", "com.apple.quarantine", stagingApp.path])
        _ = try fm.replaceItemAt(targetAppURL, withItemAt: stagingApp)
    }

    private nonisolated static func runProcess(_ executable: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateInstallError.commandFailed(executable)
        }
    }

    private static func relaunch(appURL: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "sleep 0.5 && open -n \"$1\"",
            "--",
            appURL.path,
        ]
        try? process.run()
        NSApp.terminate(nil)
    }

    private static func makeProgressPanel(version: String) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 84),
            styleMask: [.titled],
            backing: .buffered, defer: false)
        panel.title = "正在更新 Clipin"
        panel.isReleasedWhenClosed = false
        panel.level = .floating

        let indicator = NSProgressIndicator()
        indicator.style = .bar
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)

        let label = NSTextField(labelWithString: "正在下载并校验 v\(version)…")
        label.font = .systemFont(ofSize: 12.5)
        label.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [label, indicator])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(stack)
        if let content = panel.contentView {
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: content.topAnchor),
                stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                indicator.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
            ])
        }
        return panel
    }

    private static func presentFailure(message: String, fallbackURL: URL = releasesPageURL) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "检查更新未完成"
        alert.informativeText = message
        alert.addButton(withTitle: "打开 Releases 页面")
        alert.addButton(withTitle: "关闭")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(fallbackURL)
        }
    }

    private enum UpdateInstallError: LocalizedError {
        case downloadFailed
        case checksumMismatch
        case appNotFoundInDMG
        case commandFailed(String)

        var errorDescription: String? {
            switch self {
            case .downloadFailed: return "下载安装包失败"
            case .checksumMismatch: return "SHA-256 校验未通过"
            case .appNotFoundInDMG: return "安装包中未找到 Clipin.app"
            case .commandFailed(let cmd): return "执行 \(cmd) 失败"
            }
        }
    }
}
