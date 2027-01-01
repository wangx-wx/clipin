import AppKit
import ClipinCore

/// 检查更新与一键应用内更新服务（零第三方依赖、平时零后台联网）：
/// 优先请求 GitHub Releases API；触发限流（如 403）时自动回落网页 `/releases/latest` 重定向；
/// 全部提示均采用非模态面板，避免 `NSAlert.runModal()` 阻塞全局快捷键。
@MainActor
enum UpdateCheckService {
    private nonisolated static let latestReleaseAPI = URL(
        string: "https://api.github.com/repos/wangx-wx/clipin/releases/latest")!
    private nonisolated static let latestReleaseWebURL = URL(
        string: "https://github.com/wangx-wx/clipin/releases/latest")!
    private static let releasesPageURL = URL(
        string: "https://github.com/wangx-wx/clipin/releases")!

    private static var busy = false
    private static var activePrompt: ClipinDialogPanel?

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }

    static func checkForUpdates() {
        guard !busy else {
            activePrompt?.makeKeyAndOrderFront(nil)
            return
        }
        busy = true
        let version = currentVersion
        ClipinLog.info("update", "checking updates (current=v\(version))")

        Task {
            do {
                let release = try await fetchLatestRelease(userAgentVersion: version)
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
                presentFailure(message: "暂未获取到发布信息，可稍后重试或直接访问 GitHub Releases。")
            }
        }
    }

    /// 优先拉取 GitHub Releases API；遇到非 2xx（常见为共享 IP 403 限流）自动回落网页重定向解析。
    private nonisolated static func fetchLatestRelease(
        userAgentVersion: String
    ) async throws -> GitHubReleaseInfo {
        do {
            var request = URLRequest(url: latestReleaseAPI, timeoutInterval: 10)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Clipin/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                return try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            ClipinLog.error("update", "API status=\(status), falling back to web redirect")
        } catch {
            ClipinLog.error("update", "API request error: \(error.localizedDescription), falling back")
        }

        var headReq = URLRequest(url: latestReleaseWebURL, timeoutInterval: 10)
        headReq.httpMethod = "HEAD"
        headReq.setValue("Clipin/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")
        let (_, webResp) = try await URLSession.shared.data(for: headReq)
        guard let finalURL = webResp.url,
              let fallback = UpdateChecker.fallbackRelease(fromRedirectURL: finalURL, arch: currentArch())
        else {
            throw UpdateInstallError.fetchFailed
        }
        ClipinLog.info("update", "fallback resolved tag=\(fallback.tagName)")
        return fallback
    }

    private nonisolated static func currentArch() -> String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    private static func presentResult(_ result: UpdateCheckResult, release: GitHubReleaseInfo) {
        switch result {
        case .upToDate(let current):
            ClipinLog.info("update", "already up to date (v\(current))")
            activePrompt?.dismiss()
            activePrompt = ClipinDialogPanel.present(
                width: 300,
                tone: .success,
                symbolName: "checkmark.circle",
                title: "已是最新版本",
                badge: "Clipin v\(current)",
                message: "当前安装的 Clipin 已是最新正式版本，无需更新。",
                actions: [
                    .init(title: "知道了", style: .primary),
                ],
                onDismiss: { activePrompt = nil })
        case .updateAvailable(let latest, let url, let notes):
            ClipinLog.info("update", "update available: v\(latest)")
            let preview = notes.isEmpty
                ? "可直接在应用内下载、校验 SHA-256 并自动重启完成更新。"
                : String(notes.prefix(320))
            activePrompt?.dismiss()
            if let dmgURL = release.dmgDownloadURL {
                activePrompt = ClipinDialogPanel.present(
                    width: 380,
                    tone: .accent,
                    symbolName: "arrow.down.circle",
                    title: "发现新版本",
                    badge: "v\(currentVersion) → v\(latest)",
                    message: preview,
                    leadingLinkTitle: "查看更新日志",
                    leadingLinkHandler: {
                        NSWorkspace.shared.open(url)
                    },
                    actions: [
                        .init(title: "稍后", style: .secondary),
                        .init(title: "下载并更新", style: .primary) {
                            downloadAndInstall(
                                dmgURL: dmgURL,
                                sha256URL: release.sha256DownloadURL,
                                latestVersion: latest,
                                fallbackPageURL: url)
                        },
                    ],
                    onDismiss: { activePrompt = nil })
            } else {
                activePrompt = ClipinDialogPanel.present(
                    width: 380,
                    tone: .accent,
                    symbolName: "arrow.down.circle",
                    title: "发现新版本",
                    badge: "v\(currentVersion) → v\(latest)",
                    message: preview,
                    actions: [
                        .init(title: "稍后", style: .secondary),
                        .init(title: "前往下载", style: .primary) {
                            NSWorkspace.shared.open(url)
                        },
                    ],
                    onDismiss: { activePrompt = nil })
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
        let progressPanel = ClipinProgressPanel.present(
            title: "正在更新 Clipin",
            message: "正在下载并校验 v\(latestVersion) 安装包…")

        Task {
            defer {
                progressPanel.dismiss()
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

    private static func presentFailure(message: String, fallbackURL: URL = releasesPageURL) {
        activePrompt?.dismiss()
        activePrompt = ClipinDialogPanel.present(
            width: 380,
            tone: .warning,
            symbolName: "exclamationmark.triangle",
            title: "检查更新未完成",
            message: message,
            actions: [
                .init(title: "关闭", style: .secondary),
                .init(title: "打开 Releases", style: .primary) {
                    NSWorkspace.shared.open(fallbackURL)
                },
            ],
            onDismiss: { activePrompt = nil })
    }

    private enum UpdateInstallError: LocalizedError {
        case fetchFailed
        case downloadFailed
        case checksumMismatch
        case appNotFoundInDMG
        case commandFailed(String)

        var errorDescription: String? {
            switch self {
            case .fetchFailed: return "获取最新版本失败"
            case .downloadFailed: return "下载安装包失败"
            case .checksumMismatch: return "SHA-256 校验未通过"
            case .appNotFoundInDMG: return "安装包中未找到 Clipin.app"
            case .commandFailed(let cmd): return "执行 \(cmd) 失败"
            }
        }
    }
}
