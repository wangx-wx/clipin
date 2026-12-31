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

    @Test("GitHub Release JSON 解码")
    func decodesGitHubReleaseJSON() throws {
        let json = """
        {
          "tag_name": "v0.1.0",
          "html_url": "https://github.com/wangx-wx/clipin/releases/tag/v0.1.0",
          "body": "Initial release"
        }
        """.data(using: .utf8)!
        let info = try JSONDecoder().decode(GitHubReleaseInfo.self, from: json)
        #expect(info.tagName == "v0.1.0")
        #expect(info.htmlURL.absoluteString == "https://github.com/wangx-wx/clipin/releases/tag/v0.1.0")
        #expect(info.body == "Initial release")
    }
}
