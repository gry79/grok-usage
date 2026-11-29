import Foundation

/// `~/.grok-usage/config.json`. Re-read the file on every poll; do not cache it
/// in the scheduler. Values below 60 seconds are raised to 60. A missing or
/// unreadable value falls back to 300 seconds (5 minutes).
public struct AppConfig: Equatable, Sendable {
    public static let defaultPollIntervalSeconds = 300
    public static let minimumPollIntervalSeconds = 60

    public var pollIntervalSeconds: Int

    public init(pollIntervalSeconds: Int) {
        self.pollIntervalSeconds = Self.clamp(pollIntervalSeconds)
    }

    public static let `default` = AppConfig(pollIntervalSeconds: defaultPollIntervalSeconds)

    public static func clamp(_ seconds: Int) -> Int {
        max(minimumPollIntervalSeconds, seconds)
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
        guard let raw = JSONValues.double(root["pollIntervalSeconds"]) else {
            return .default
        }
        return AppConfig(pollIntervalSeconds: Int(raw.rounded()))
    }

    private func writeDefault() throws {
        let object: [String: Any] = ["pollIntervalSeconds": AppConfig.defaultPollIntervalSeconds]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try SecureFile.write(data, to: fileURL)
    }
}
