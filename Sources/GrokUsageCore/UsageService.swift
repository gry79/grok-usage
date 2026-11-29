import Foundation

public enum SignedOutReason: Equatable, Sendable {
    case noCredentials
    case sessionCleared
}

public enum UsageFailure: Equatable, Sendable {
    case unauthorized
    case httpStatus(Int)
    case badPayload
    case transport
    case timedOut
    case unreadableCredentials
}

public enum RefreshOutcome: Equatable, Sendable {
    case signedOut(SignedOutReason)
    case success(UsageSnapshot)
    case failure(UsageFailure, cached: UsageSnapshot?)
}

/// Fetches billing, then the plan name and renewal date.
///
/// A normal refresh is two GETs (billing + subscriptions). Settings and the
/// user endpoint are called only when the plan label is still missing.
/// The access token is refreshed about five minutes before expiry and once
/// after an HTTP 401. The saved session is deleted only after three
/// consecutive auth failures. Config is not read here; the scheduler re-reads
/// `config.json` around every call.
public actor UsageService {
    private let client: any HTTPClient
    private let credentials: CredentialStore
    private let cache: CacheStore
    private let clock: @Sendable () -> Date
    private let oauthClientID: @Sendable () async -> String
    private var policy = AuthFailurePolicy()
    private var epoch = 0

    public init(
        client: any HTTPClient,
        credentials: CredentialStore,
        cache: CacheStore,
        clock: @escaping @Sendable () -> Date = { Date() },
        oauthClientID: @escaping @Sendable () async -> String = { OAuthEndpoints.clientID }
    ) {
        self.client = client
        self.credentials = credentials
        self.cache = cache
        self.clock = clock
        self.oauthClientID = oauthClientID
    }

    /// Bumps the generation so an in-flight refresh cannot write tokens after sign-out.
    public func invalidate() {
        epoch += 1
        policy = AuthFailurePolicy()
    }

    public func refresh() async -> RefreshOutcome {
        let generation = epoch
        let now = clock()

        let loaded: StoredCredentials
        do {
            guard let stored = try await credentials.load() else {
                return .signedOut(.noCredentials)
            }
            loaded = stored
        } catch {
            return .failure(.unreadableCredentials, cached: nil)
        }

        var current = loaded
        if current.needsRefresh(at: now) {
            do {
                current = try await refreshAndSave(current, generation: generation)
            } catch let error as OAuthError {
                if current.isExpired(at: now) && error.countsAsAuthFailure {
                    if await failAuth(generation) {
                        return .signedOut(.sessionCleared)
                    }
                    return .failure(.unauthorized, cached: await cache.load())
                }
            } catch {
                // Keep the current access token and let the request decide.
            }
        }

        guard generation == epoch else { return .signedOut(.noCredentials) }

        let billing: HTTPResult
        do {
            let pair = try await authorizedGET(
                url: GrokAPI.billing,
                style: .cli,
                credentials: current,
                generation: generation
            )
            billing = pair.0
            current = pair.1
        } catch let error as OAuthError {
            if error.countsAsAuthFailure, await failAuth(generation) {
                return .signedOut(.sessionCleared)
            }
            return .failure(mapOAuth(error), cached: await cache.load())
        } catch let error as HTTPClientError {
            return .failure(mapHTTP(error), cached: await cache.load())
        } catch {
            return .failure(.transport, cached: await cache.load())
        }

        if billing.statusCode == 401 {
            if await failAuth(generation) {
                return .signedOut(.sessionCleared)
            }
            return .failure(.unauthorized, cached: await cache.load())
        }
        guard (200..<300).contains(billing.statusCode) else {
            return .failure(.httpStatus(billing.statusCode), cached: await cache.load())
        }

        let parsed: BillingCredits
        do {
            parsed = try BillingParser.parse(billing.body)
        } catch {
            return .failure(.badPayload, cached: await cache.load())
        }
        policy.recordSuccess()

        let plan = await loadPlan(token: current.accessToken)
        let snapshot = UsageSnapshot(
            usedPercent: parsed.usedPercent,
            periodType: parsed.periodType,
            periodStart: parsed.periodStart,
            periodEnd: parsed.periodEnd,
            products: parsed.products,
            planName: plan.name,
            renewsAt: plan.renewsAt,
            tier: plan.tier,
            billingSystem: plan.billingSystem,
            fetchedAt: clock()
        )
        guard generation == epoch else { return .signedOut(.noCredentials) }
        try? await cache.save(snapshot)
        return .success(snapshot)
    }

    private struct PlanPieces {
        var name: String?
        var renewsAt: Date?
        var tier: String?
        var billingSystem: String?
    }

    private func loadPlan(token: String) async -> PlanPieces {
        var pieces = PlanPieces()
        if let result = try? await client.send(GrokAPI.get(url: GrokAPI.subscriptions, token: token, style: .web)),
           (200..<300).contains(result.statusCode),
           let details = SubscriptionParser.parse(result.body)
        {
            pieces.name = details.planName
            pieces.renewsAt = details.renewsAt
            pieces.tier = details.tier
            pieces.billingSystem = details.billingSystem
        }
        var settingsName: String?
        var userTier: String?
        if PlanNameResolver.nonempty(pieces.name) == nil,
           let result = try? await client.send(GrokAPI.get(url: GrokAPI.settings, token: token, style: .cli)),
           (200..<300).contains(result.statusCode)
        {
            settingsName = SettingsParser.displayName(from: result.body)
        }
        if PlanNameResolver.nonempty(pieces.name) == nil && PlanNameResolver.nonempty(settingsName) == nil,
           let result = try? await client.send(GrokAPI.get(url: GrokAPI.user, token: token, style: .cli)),
           (200..<300).contains(result.statusCode)
        {
            userTier = UserParser.tier(from: result.body)
        }
        pieces.name = PlanNameResolver.resolve(
            surfaceDisplay: pieces.name,
            settingsDisplay: settingsName,
            userTier: userTier,
            subscriptionTier: pieces.tier
        )
        return pieces
    }

    private func authorizedGET(
        url: URL,
        style: GrokAPI.HeaderStyle,
        credentials current: StoredCredentials,
        generation: Int
    ) async throws -> (HTTPResult, StoredCredentials) {
        let first = try await client.send(GrokAPI.get(url: url, token: current.accessToken, style: style))
        if first.statusCode != 401 {
            return (first, current)
        }
        let updated = try await refreshAndSave(current, generation: generation)
        let second = try await client.send(GrokAPI.get(url: url, token: updated.accessToken, style: style))
        return (second, updated)
    }

    private func refreshAndSave(_ current: StoredCredentials, generation: Int) async throws -> StoredCredentials {
        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            throw OAuthError.noRefreshToken
        }
        let tokens = try await makeAuth().refresh(refreshToken: refreshToken)
        guard generation == epoch else { throw OAuthError.cancelled }
        let stored = tokens.stored(now: clock(), previous: current)
        try await credentials.save(stored)
        return stored
    }

    private func makeAuth() async -> XaiOAuthProvider {
        let raw = await oauthClientID()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientID = trimmed.isEmpty ? OAuthEndpoints.clientID : trimmed
        return XaiOAuthProvider(client: client, clientID: clientID)
    }

    private func failAuth(_ generation: Int) async -> Bool {
        guard generation == epoch else { return false }
        let shouldClear = policy.recordFailure()
        if shouldClear {
            try? await credentials.clear()
            try? await cache.clear()
        }
        return shouldClear
    }

    private func mapOAuth(_ error: OAuthError) -> UsageFailure {
        switch error {
        case .timedOut: return .timedOut
        case .transport: return .transport
        case .noRefreshToken, .rejected, .accessDenied, .expired, .missingClientID: return .unauthorized
        case .badResponse, .stateMismatch, .cancelled: return .transport
        }
    }

    private func mapHTTP(_ error: HTTPClientError) -> UsageFailure {
        switch error {
        case .timedOut: return .timedOut
        case .transport, .notHTTP: return .transport
        }
    }
}
