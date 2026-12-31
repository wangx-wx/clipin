import Foundation
import Testing
@testable import ClipinCore

@Suite("UpdateCheck")
struct UpdateCheckTests {
    @Test("语义化版本号解析与比较（支持 v 前缀与两段/三段版本）")
    func parsesAndComparesVersions() {
        #expect(SemanticVersion(parsing: "v0.1.0") == SemanticVersion(major: 0, minor: 1, patch: 0))
        #expect(SemanticVersion(parsing: "1.2") == SemanticVersion(major: 1, minor: 2, patch: 0))
        #expect(SemanticVersion(parsing: "v0.1.0")! < SemanticVersion(parsing: "v0.1.1")!)
        #expect(SemanticVersion(parsing: "0.1.9")! < SemanticVersion(parsing: "0.2.0")!)
        #expect(SemanticVersion(parsing: "0.9.9")! < SemanticVersion(parsing: "1.0.0")!)
        #expect(SemanticVersion(parsing: "v1.2.3-beta.1") == SemanticVersion(major: 1, minor: 2, patch: 3))
        #expect(SemanticVersion(parsing: "invalid") == nil)
    }

    @Test("发现新版本返回 updateAvailable，同版本或更旧返回 upToDate")
    func evaluatesReleaseAgainstCurrentVersion() {
        let release = GitHubReleaseInfo(
            tagName: "v0.2.0",
            htmlURL: URL(string: "https://github.com/wangx-wx/clipin/releases/tag/v0.2.0")!,
            body: "优化内存占用与贴图防重")

        let newer = UpdateChecker.evaluate(currentVersion: "0.1.0", release: release)
        #expect(newer == .updateAvailable(
            latest: "0.2.0",
            url: release.htmlURL,
            notes: "优化内存占用与贴图防重"))

        let same = UpdateChecker.evaluate(currentVersion: "0.2.0", release: release)
        #expect(same == .upToDate(current: "0.2.0"))

        let older = UpdateChecker.evaluate(currentVersion: "0.3.0", release: release)
        #expect(older == .upToDate(current: "0.3.0"))
    }

    @Test("GitHub Release JSON 解码（含 DMG 与 SHA256 资产提取）")
    func decodesGitHubReleaseJSON() throws {
        let json = """
        {
          "tag_name": "v0.1.1",
          "html_url": "https://github.com/wangx-wx/clipin/releases/tag/v0.1.1",
          "body": "Initial release",
          "assets": [
            {
              "name": "Clipin-0.1.1-arm64.dmg",
              "browser_download_url": "https://github.com/wangx-wx/clipin/releases/download/v0.1.1/Clipin-0.1.1-arm64.dmg"
            },
            {
              "name": "Clipin-0.1.1-arm64.dmg.sha256",
              "browser_download_url": "https://github.com/wangx-wx/clipin/releases/download/v0.1.1/Clipin-0.1.1-arm64.dmg.sha256"
            }
          ]
        }
        """.data(using: .utf8)!
        let info = try JSONDecoder().decode(GitHubReleaseInfo.self, from: json)
        #expect(info.tagName == "v0.1.1")
        #expect(info.dmgDownloadURL?.lastPathComponent == "Clipin-0.1.1-arm64.dmg")
        #expect(info.sha256DownloadURL?.lastPathComponent == "Clipin-0.1.1-arm64.dmg.sha256")
    }

    @Test("解析 shasum -a 256 输出并校验文件摘要")
    func parsesAndVerifiesSHA256Text() {
        let sample = Data("clipin-dmg-bytes".utf8)
        let hex = ContentHash.sha256Hex(sample)
        let fileText = "\(hex)  Clipin-0.1.1-arm64.dmg\n"
        #expect(UpdateChecker.parseSHA256Hex(from: fileText) == hex)
        #expect(UpdateChecker.verify(data: sample, expectedSHA256Text: fileText))
        #expect(!UpdateChecker.verify(data: Data("tampered".utf8), expectedSHA256Text: fileText))
        #expect(UpdateChecker.parseSHA256Hex(from: "not-a-hash") == nil)
    }

    @Test("API 限流时从网页重定向 URL 构造最新 Release 与 DMG/SHA256 下载链接")
    func buildsFallbackReleaseFromRedirectURL() {
        let redirect = URL(string: "https://github.com/wangx-wx/clipin/releases/tag/v1.0.1")!
        let info = UpdateChecker.fallbackRelease(fromRedirectURL: redirect, arch: "arm64")
        #expect(info?.tagName == "v1.0.1")
        #expect(info?.htmlURL == redirect)
        #expect(info?.dmgDownloadURL?.absoluteString
            == "https://github.com/wangx-wx/clipin/releases/download/v1.0.1/Clipin-1.0.1-arm64.dmg")
        #expect(info?.sha256DownloadURL?.absoluteString
            == "https://github.com/wangx-wx/clipin/releases/download/v1.0.1/Clipin-1.0.1-arm64.dmg.sha256")

        let invalid = URL(string: "https://github.com/wangx-wx/clipin/releases")!
        #expect(UpdateChecker.fallbackRelease(fromRedirectURL: invalid, arch: "arm64") == nil)
    }
}
