import Foundation

/// 语义化版本号（major.minor.patch），支持可选 `v` 前缀与预发布后缀。
public struct SemanticVersion: Equatable, Comparable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        let core = trimmed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? trimmed
        let parts = core.split(separator: ".")
        guard parts.count == 2 || parts.count == 3,
              let major = Int(parts[0]), major >= 0,
              let minor = Int(parts[1]), minor >= 0
        else { return nil }
        let patch: Int
        if parts.count == 3 {
            guard let parsed = Int(parts[2]), parsed >= 0 else { return nil }
            patch = parsed
        } else {
            patch = 0
        }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public var displayString: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// GitHub Release 资产项。
public struct GitHubReleaseAsset: Codable, Equatable, Sendable {
    public let name: String
    public let downloadURL: URL

    enum CodingKeys: String, CodingKey {
        case name
        case downloadURL = "browser_download_url"
    }

    public init(name: String, downloadURL: URL) {
        self.name = name
        self.downloadURL = downloadURL
    }
}

/// GitHub Releases latest 接口精简模型（含 DMG 与 SHA256 下载链接提取）。
public struct GitHubReleaseInfo: Codable, Equatable, Sendable {
    public let tagName: String
    public let htmlURL: URL
    public let body: String
    public let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case body
        case assets
    }

    public init(
        tagName: String,
        htmlURL: URL,
        body: String,
        assets: [GitHubReleaseAsset] = []
    ) {
        self.tagName = tagName
        self.htmlURL = htmlURL
        self.body = body
        self.assets = assets
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try container.decode(String.self, forKey: .tagName)
        htmlURL = try container.decode(URL.self, forKey: .htmlURL)
        body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
        assets = try container.decodeIfPresent([GitHubReleaseAsset].self, forKey: .assets) ?? []
    }

    public var dmgDownloadURL: URL? {
        assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })?.downloadURL
    }

    public var sha256DownloadURL: URL? {
        assets.first(where: { $0.name.lowercased().hasSuffix(".dmg.sha256") })?.downloadURL
    }
}

public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate(current: String)
    case updateAvailable(latest: String, url: URL, notes: String)
}

/// 版本比对与下载校验纯逻辑（无网络副作用，便于单元测试）。
public enum UpdateChecker {
    public static func evaluate(
        currentVersion: String,
        release: GitHubReleaseInfo
    ) -> UpdateCheckResult? {
        guard let current = SemanticVersion(parsing: currentVersion),
              let latest = SemanticVersion(parsing: release.tagName)
        else { return nil }
        if current < latest {
            return .updateAvailable(
                latest: latest.displayString,
                url: release.htmlURL,
                notes: release.body.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return .upToDate(current: current.displayString)
    }

    /// 解析 `shasum -a 256` 文本第一段的 64 位十六进制摘要。
    public static func parseSHA256Hex(from text: String) -> String? {
        guard let token = text.split(whereSeparator: \.isWhitespace).first else {
            return nil
        }
        let hex = token.lowercased()
        guard hex.count == 64,
              hex.unicodeScalars.allSatisfy({
                  ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f")
              })
        else { return nil }
        return hex
    }

    public static func verify(data: Data, expectedSHA256Text: String) -> Bool {
        guard let expected = parseSHA256Hex(from: expectedSHA256Text) else { return false }
        return ContentHash.sha256Hex(data) == expected
    }

    /// 当 GitHub API 触发未认证限流（403）时，从 `.../releases/latest` 重定向后的
    /// `.../releases/tag/<tag>` URL 提取版本号，并构造标准 DMG 与 SHA256 下载资产。
    public static func fallbackRelease(
        fromRedirectURL url: URL,
        arch: String = "arm64"
    ) -> GitHubReleaseInfo? {
        let components = url.pathComponents
        guard let tagIndex = components.firstIndex(of: "tag"),
              tagIndex + 1 < components.count
        else { return nil }
        let tagName = components[tagIndex + 1]
        guard let semver = SemanticVersion(parsing: tagName) else { return nil }
        let basePrefix = components.prefix(tagIndex).joined(separator: "/")
            .replacingOccurrences(of: "//", with: "/")
        let scheme = url.scheme ?? "https"
        let host = url.host ?? "github.com"
        let version = semver.displayString
        let dmgName = "Clipin-\(version)-\(arch).dmg"
        let shaName = "\(dmgName).sha256"
        var assets: [GitHubReleaseAsset] = []
        if let dmgURL = URL(string: "\(scheme)://\(host)\(basePrefix)/download/\(tagName)/\(dmgName)") {
            assets.append(GitHubReleaseAsset(name: dmgName, downloadURL: dmgURL))
        }
        if let shaURL = URL(string: "\(scheme)://\(host)\(basePrefix)/download/\(tagName)/\(shaName)") {
            assets.append(GitHubReleaseAsset(name: shaName, downloadURL: shaURL))
        }
        return GitHubReleaseInfo(tagName: tagName, htmlURL: url, body: "", assets: assets)
    }
}
