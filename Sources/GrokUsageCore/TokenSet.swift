import Foundation

public struct TokenSet: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresIn: TimeInterval?
    public var tokenType: String?
    public var scope: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresIn: TimeInterval? = nil,
        tokenType: String? = nil,
        scope: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.tokenType = tokenType
        self.scope = scope
    }

    /// Builds the credential row to persist. A rotated refresh token replaces
    /// the previous one. When the token response omits `refresh_token`, the
    /// previous refresh token is kept. A missing `expires_in` clears the stored
    /// expiry so a stale deadline cannot force a refresh of a new access token.
    public func stored(now: Date, previous: StoredCredentials?) -> StoredCredentials {
        StoredCredentials(
            accessToken: accessToken,
            refreshToken: refreshToken ?? previous?.refreshToken,
            expiresAt: expiresIn.map { now.addingTimeInterval($0) },
            tokenType: tokenType ?? previous?.tokenType,
            scope: scope ?? previous?.scope
        )
    }

    public var description: String { "TokenSet(hasRefreshToken: \(refreshToken?.isEmpty == false))" }
    public var debugDescription: String { description }
}

public enum OAuthError: Error, Equatable {
    case rejected(status: Int, code: String?)
    case missingClientID
    case noRefreshToken
    case badResponse
    case transport
    case timedOut
    case accessDenied
    case expired
    case stateMismatch
    case cancelled

    /// Session-clearing failures are HTTP 400/401 from the token endpoint,
    /// a missing refresh token, or an explicit denial. Transport errors and
    /// 5xx responses are not auth failures.
    public var countsAsAuthFailure: Bool {
        switch self {
        case .rejected(let status, _):
            return status == 400 || status == 401
        case .noRefreshToken, .accessDenied, .expired:
            return true
        case .missingClientID, .badResponse, .transport, .timedOut, .stateMismatch, .cancelled:
            return false
        }
    }

    /// Status and error code only. Safe to write to the auth log.
    public var safeLogDescription: String {
        switch self {
        case .rejected(let status, let code):
            return "HTTP \(status) \(code ?? "unknown")"
        case .missingClientID:
            return "missing client id"
        case .noRefreshToken:
            return "no refresh token"
        case .badResponse:
            return "bad token response"
        case .transport:
            return "transport"
        case .timedOut:
            return "timed out"
        case .accessDenied:
            return "access denied"
        case .expired:
            return "expired"
        case .stateMismatch:
            return "state mismatch"
        case .cancelled:
            return "cancelled"
        }
    }
}

public struct DeviceAuthorization: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var deviceCode: String
    public var userCode: String
    public var verificationURI: URL
    public var verificationURIComplete: URL?
    public var interval: TimeInterval
    public var expiresAt: Date

    public var browserURL: URL { verificationURIComplete ?? verificationURI }

    public var description: String {
        "DeviceAuthorization(userCode: \(userCode), expiresAt: \(expiresAt))"
    }

    public var debugDescription: String { description }
}

public enum DevicePoll: Equatable, Sendable {
    case pending
    case slowDown
    case denied
    case expired
    case success(TokenSet)
    case failed(status: Int, code: String?)
}

/// How many consecutive auth failures clear the saved session.
public struct AuthFailurePolicy: Equatable, Sendable {
    public static let limit = 3
    public private(set) var consecutiveFailures: Int

    public init(consecutiveFailures: Int = 0) {
        self.consecutiveFailures = max(0, consecutiveFailures)
    }

    public mutating func recordSuccess() {
        consecutiveFailures = 0
    }

    /// Returns true when the saved session should be deleted.
    public mutating func recordFailure() -> Bool {
        consecutiveFailures += 1
        return consecutiveFailures >= Self.limit
    }
}
