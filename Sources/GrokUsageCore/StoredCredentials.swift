import Foundation

/// OAuth tokens kept in `~/.grok-usage/credentials.json` (mode `0600`).
/// This is intentionally not the Grok CLI file. Refresh tokens rotate, so the
/// app must not share a token row with another client.
public struct StoredCredentials: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?
    public var tokenType: String?
    public var scope: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        tokenType: String? = nil,
        scope: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.tokenType = tokenType
        self.scope = scope
    }

    /// True when the access token should be renewed before the next request.
    /// A missing expiry is not refreshed up front; a 401 still triggers one refresh.
    public func needsRefresh(at now: Date, leeway: TimeInterval = OAuthEndpoints.refreshLeeway) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSince(now) <= leeway
    }

    public var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt <= Date()
    }

    public func isExpired(at now: Date) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt <= now
    }

    public var description: String {
        "StoredCredentials(expiresAt: \(String(describing: expiresAt)), hasRefreshToken: \(refreshToken?.isEmpty == false))"
    }

    public var debugDescription: String { description }
}

public actor CredentialStore {
    public let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL) {
        self.fileURL = fileURL
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = ISO8601Parsing.date(from: raw) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unreadable expiry")
            }
            return date
        }
        self.decoder = decoder
    }

    public init(paths: AppPaths) {
        self.init(fileURL: paths.credentialsFile)
    }

    public func load() throws -> StoredCredentials? {
        guard try SecureFile.regularFileExists(fileURL) else { return nil }
        try SecureFile.enforceFileMode(fileURL)
        let data = try SecureFile.read(fileURL)
        return try decoder.decode(StoredCredentials.self, from: data)
    }

    public func save(_ credentials: StoredCredentials) throws {
        let data = try encoder.encode(credentials)
        try SecureFile.write(data, to: fileURL)
    }

    public func clear() throws {
        try SecureFile.remove(fileURL)
    }
}
