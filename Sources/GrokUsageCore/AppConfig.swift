import Foundation

/// `~/.grok-usage/config.json`. Re-read the file on every poll; do not cache it
/// in the scheduler. Values below 60 seconds are raised to 60. A missing or
/// unreadable value falls back to 300 seconds (5 minutes).
public struct AppConfig: Equatable, Sendable {
    public static let defaultPollIntervalSeconds = 300
    public static let minimumPollIntervalSeconds = 60
    /// Reset line. The billing timestamp includes a time of day; minutes are the default precision.
    public static let defaultDateFormat = "dd.MM.yyyy HH:mm"
    /// Renewal line. The same timestamp parser applies, and the default shows the calendar date.
    public static let defaultRenewalDateFormat = "dd.MM.yyyy"
    public static let defaultUpdateCheckIntervalHours = 6
    public static let minimumUpdateCheckIntervalHours = 1

    public var pollIntervalSeconds: Int
    /// Optional override from `config.json`. `nil` means use `OAuthEndpoints.clientID`.
    public var oauthClientId: String?
    /// Unicode date pattern for the reset line. Always a usable pattern.
    public var dateFormat: String
    /// Unicode date pattern for the renewal line. Always a usable pattern.
    public var renewalDateFormat: String
    /// When false, Sparkle does not schedule automatic update checks.
    /// Check for Updates still runs.
    public var updateCheck: Bool
    /// Hours between Sparkle's automatic checks. At least one hour.
    public var updateCheckIntervalHours: Int
    /// When true, Sparkle downloads an update in the background.
    /// The default leaves the download in Sparkle's standard dialog.
    public var automaticallyDownloadsUpdates: Bool

    public init(
        pollIntervalSeconds: Int,
        oauthClientId: String? = nil,
        dateFormat: String? = nil,
        renewalDateFormat: String? = nil,
        updateCheck: Bool = true,
        updateCheckIntervalHours: Int? = nil,
        automaticallyDownloadsUpdates: Bool = false
    ) {
        self.pollIntervalSeconds = Self.clamp(pollIntervalSeconds)
        let trimmed = oauthClientId?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.oauthClientId = (trimmed?.isEmpty == false) ? trimmed : nil
        self.dateFormat = DatePatterns.normalized(dateFormat, fallback: Self.defaultDateFormat)
        self.renewalDateFormat = DatePatterns.normalized(renewalDateFormat, fallback: Self.defaultRenewalDateFormat)
        self.updateCheck = updateCheck
        let hours = updateCheckIntervalHours ?? Self.defaultUpdateCheckIntervalHours
        self.updateCheckIntervalHours = max(Self.minimumUpdateCheckIntervalHours, hours)
        self.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
    }

    public static let `default` = AppConfig(pollIntervalSeconds: defaultPollIntervalSeconds)

    public static func clamp(_ seconds: Int) -> Int {
        max(minimumPollIntervalSeconds, seconds)
    }

    /// Config override when present, otherwise the built-in public client id.
    public var resolvedOAuthClientId: String {
        oauthClientId ?? OAuthEndpoints.clientID
    }
}

public actor ConfigStore {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public init(paths: AppPaths) {
        self.fileURL = paths.configFile
    }

    /// Reads the file from disk. Creates a default file only when it is missing.
    /// A corrupt file is left untouched so a half-written edit is not overwritten.
    public func load() throws -> AppConfig {
        try SecureFile.ensureDirectory(fileURL.deletingLastPathComponent())
        guard try SecureFile.regularFileExists(fileURL) else {
            try writeDefault()
            return .default
        }
        try SecureFile.enforceFileMode(fileURL)
        return Self.parse(try SecureFile.read(fileURL)) ?? .default
    }

    public static func parse(_ data: Data) -> AppConfig? {
        guard let root = JSONValues.object(from: data) else { return nil }
        let seconds: Int
        if let raw = JSONValues.double(root["pollIntervalSeconds"]) {
            seconds = Int(raw.rounded())
        } else {
            seconds = AppConfig.defaultPollIntervalSeconds
        }
        return AppConfig(
            pollIntervalSeconds: seconds,
            oauthClientId: JSONValues.string(root["oauthClientId"]),
            dateFormat: JSONValues.string(root["dateFormat"]),
            renewalDateFormat: JSONValues.string(root["renewalDateFormat"]),
            updateCheck: JSONValues.bool(root["updateCheck"]) ?? true,
            updateCheckIntervalHours: JSONValues.int(root["updateCheckIntervalHours"]),
            automaticallyDownloadsUpdates: JSONValues.bool(root["automaticallyDownloadsUpdates"]) ?? false
        )
    }

    private func writeDefault() throws {
        let object: [String: Any] = ["pollIntervalSeconds": AppConfig.defaultPollIntervalSeconds]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try SecureFile.write(data, to: fileURL)
    }
}
