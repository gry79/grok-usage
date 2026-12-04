import Foundation

/// Numeric version such as `1.0.10`. A leading `v` is ignored. Missing
/// components compare as zero, so `1.0` and `1.0.0` are the same version.
public struct SemanticVersion: Equatable, Sendable {
    public var components: [Int]

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.first == "v" || text.first == "V" {
            text.removeFirst()
        }
        if let plus = text.firstIndex(of: "+") {
            text = String(text[..<plus])
        }
        if let dash = text.firstIndex(of: "-") {
            text = String(text[..<dash])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            // "01" is not a canonical component. `Int` would turn it into 1.
            guard !part.isEmpty, part.allSatisfy(\.isNumber), !(part.count > 1 && part.first == "0") else {
                return nil
            }
            guard let value = Int(part) else { return nil }
            numbers.append(value)
        }
        self.components = numbers
    }

    public static func compare(_ lhs: SemanticVersion, _ rhs: SemanticVersion) -> ComparisonResult {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
        }
        return .orderedSame
    }

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        compare(lhs, rhs) == .orderedSame
    }
}

public extension SemanticVersion {
    static func > (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        compare(lhs, rhs) == .orderedDescending
    }
}

/// The latest stable GitHub release, if the payload is one.
public struct LatestRelease: Equatable, Sendable {
    public var version: SemanticVersion
    /// Tag shown in the menu, with a leading `v`.
    public var displayTag: String
    public var pageURL: URL

    public init(version: SemanticVersion, displayTag: String, pageURL: URL) {
        self.version = version
        self.displayTag = displayTag
        self.pageURL = pageURL
    }
}

public enum UpdateCheck {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/gry79/grok-usage/releases/latest")!
    public static let releasesPageURL = URL(string: "https://github.com/gry79/grok-usage/releases/latest")!
    public static let userAgent = "grok-usage"

    public static func request(url: URL = latestReleaseURL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// A stable release newer than `current`. Drafts, prereleases, and bad payloads are `nil`.
    public static func newerRelease(current: String, body: Data) -> LatestRelease? {
        guard let release = decode(body),
              let installed = SemanticVersion(current),
              release.version > installed
        else { return nil }
        return release
    }

    public static func decode(_ data: Data) -> LatestRelease? {
        guard let root = JSONValues.object(from: data) else { return nil }
        if JSONValues.bool(root["draft"]) == true { return nil }
        if JSONValues.bool(root["prerelease"]) == true { return nil }
        guard let tag = JSONValues.string(root["tag_name"]),
              let version = SemanticVersion(tag)
        else { return nil }
        let page = JSONValues.string(root["html_url"]).flatMap(URL.init(string:)) ?? releasesPageURL
        return LatestRelease(version: version, displayTag: displayTag(tag), pageURL: page)
    }

    public static func displayTag(_ tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.first == "v" || trimmed.first == "V" {
            return "v" + trimmed.dropFirst()
        }
        return "v" + trimmed
    }
}
