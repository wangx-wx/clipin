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

/// GitHub Releases latest 接口精简模型。
public struct GitHubReleaseInfo: Codable, Equatable, Sendable {
    public let tagName: String
    public let htmlURL: URL
    public let body: String

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case body
    }

    public init(tagName: String, htmlURL: URL, body: String) {
        self.tagName = tagName
        self.htmlURL = htmlURL
        self.body = body
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try container.decode(String.self, forKey: .tagName)
        htmlURL = try container.decode(URL.self, forKey: .htmlURL)
        body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
    }
}

public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate(current: String)
    case updateAvailable(latest: String, url: URL, notes: String)
}

/// 版本比对纯逻辑（无网络副作用，便于单元测试）。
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
}
