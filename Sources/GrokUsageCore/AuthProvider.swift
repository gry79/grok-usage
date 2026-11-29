import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol AuthProvider: Sendable {
    func authorizationURL(pkce: PKCE, state: String, nonce: String) -> URL
    func exchangeAuthorizationCode(_ code: String, pkce: PKCE) async throws -> TokenSet
    func refresh(refreshToken: String) async throws -> TokenSet
    func beginDeviceAuthorization(now: Date) async throws -> DeviceAuthorization
    func pollDeviceAuthorization(_ pending: DeviceAuthorization, now: @escaping @Sendable () -> Date) async throws -> TokenSet
    func revoke(_ credentials: StoredCredentials) async
}

public struct XaiOAuthProvider: AuthProvider, Sendable {
    public var client: any HTTPClient
    public var clientID: String
    public var sleep: @Sendable (TimeInterval) async throws -> Void

    public init(
        client: any HTTPClient,
        clientID: String = OAuthEndpoints.clientID,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { interval in
            let nanoseconds = UInt64(max(0, interval) * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanoseconds)
        }
    ) {
        self.client = client
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientID = trimmed.isEmpty ? OAuthEndpoints.clientID : trimmed
        self.sleep = sleep
    }

    public func authorizationURL(pkce: PKCE, state: String, nonce: String) -> URL {
        OAuthRequests.authorizationURL(clientID: clientID, pkce: pkce, state: state, nonce: nonce)
    }

    public func exchangeAuthorizationCode(_ code: String, pkce: PKCE) async throws -> TokenSet {
        let result = try await send(OAuthRequests.authorizationCodeToken(clientID: clientID, code: code, pkce: pkce))
        return try TokenResponseParser.tokenSet(status: result.statusCode, body: result.body)
    }

    public func refresh(refreshToken: String) async throws -> TokenSet {
        guard !refreshToken.isEmpty else { throw OAuthError.noRefreshToken }
        let result = try await send(OAuthRequests.refresh(clientID: clientID, refreshToken: refreshToken))
        return try TokenResponseParser.tokenSet(status: result.statusCode, body: result.body)
    }

    public func beginDeviceAuthorization(now: Date) async throws -> DeviceAuthorization {
        let result = try await send(OAuthRequests.deviceCode(clientID: clientID))
        return try TokenResponseParser.deviceAuthorization(status: result.statusCode, body: result.body, now: now)
    }

    /// Polls until the user approves, denies, or the device code expires.
    /// The first wait follows RFC 8628 (`interval` seconds before each poll).
    /// `slow_down` adds five seconds.
    public func pollDeviceAuthorization(
        _ pending: DeviceAuthorization,
        now: @escaping @Sendable () -> Date = { Date() }
    ) async throws -> TokenSet {
        var interval = pending.interval
        while true {
            try Task.checkCancellation()
            if now() >= pending.expiresAt {
                throw OAuthError.expired
            }
            try await sleep(interval)
            try Task.checkCancellation()
            if now() >= pending.expiresAt {
                throw OAuthError.expired
            }
            let result = try await send(OAuthRequests.devicePoll(clientID: clientID, deviceCode: pending.deviceCode))
            switch TokenResponseParser.devicePoll(status: result.statusCode, body: result.body) {
            case .pending:
                continue
            case .slowDown:
                interval += 5
                continue
            case .denied:
                throw OAuthError.accessDenied
            case .expired:
                throw OAuthError.expired
            case .success(let tokens):
                return tokens
            case .failed(let status, let code):
                throw OAuthError.rejected(status: status, code: code)
            }
        }
    }

    public func revoke(_ credentials: StoredCredentials) async {
        if let refresh = credentials.refreshToken, !refresh.isEmpty {
            await revokeToken(refresh, hint: "refresh_token")
        }
        if !credentials.accessToken.isEmpty {
            await revokeToken(credentials.accessToken, hint: "access_token")
        }
    }

    private func revokeToken(_ token: String, hint: String) async {
        _ = try? await send(OAuthRequests.revoke(clientID: clientID, token: token, hint: hint))
    }

    private func send(_ request: URLRequest) async throws -> HTTPResult {
        do {
            return try await client.send(request)
        } catch let error as HTTPClientError {
            switch error {
            case .timedOut: throw OAuthError.timedOut
            case .transport, .notHTTP: throw OAuthError.transport
            }
        } catch let error as OAuthError {
            throw error
        } catch {
            throw OAuthError.transport
        }
    }
}
