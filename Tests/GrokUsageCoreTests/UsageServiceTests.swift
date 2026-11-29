import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GrokUsageCore

final class UsageServiceTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("grok-usage-service-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRefreshParsesBillingAndSkipsFallbacksWhenPlanIsPresent() async throws {
        let client = ScriptedHTTPClient()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let harness = try await makeHarness(client: client, now: now, expiresIn: 3_600)
        client.handler = { request in
            switch request.url?.path {
            case "/v1/billing":
                return HTTPResult(statusCode: 200, body: Self.billingJSON)
            case "/rest/subscriptions":
                return HTTPResult(statusCode: 200, body: Self.subscriptionJSON)
            default:
                XCTFail("Unexpected \(request.url?.absoluteString ?? "")")
                return HTTPResult(statusCode: 500, body: Data())
            }
        }
        let outcome = await harness.service.refresh()
        guard case .success(let snapshot) = outcome else {
            return XCTFail("Expected success, got \(outcome)")
        }
        XCTAssertEqual(snapshot.usedPercent, 6)
        XCTAssertEqual(snapshot.planName, "Premium")
        XCTAssertEqual(snapshot.tier, "SUBSCRIPTION_TIER_PREMIUM")
        XCTAssertEqual(snapshot.periodType, "USAGE_PERIOD_TYPE_WEEKLY")
        XCTAssertEqual(snapshot.products.map(\.product), ["GrokChat", "GrokBuild", "GrokBot"])
        let paths = client.requests.compactMap { $0.url?.path }
        XCTAssertEqual(paths, ["/v1/billing", "/rest/subscriptions"])
        let cached = await harness.cache.load()
        XCTAssertEqual(cached?.planName, "Premium")
    }

    func testSettingsThenUserFallback() async throws {
        let client = ScriptedHTTPClient()
        let harness = try await makeHarness(client: client, now: Date(), expiresIn: 3_600)
        client.handler = { request in
            switch request.url?.absoluteString {
            case GrokAPI.billing.absoluteString:
                return HTTPResult(statusCode: 200, body: Data(#"{"config":{"creditUsagePercent":1}}"#.utf8))
            case GrokAPI.subscriptions.absoluteString:
                return HTTPResult(statusCode: 200, body: Data(#"{"subscriptions":[]}"#.utf8))
            case GrokAPI.settings.absoluteString:
                return HTTPResult(statusCode: 200, body: Data(#"{}"#.utf8))
            case GrokAPI.user.absoluteString:
                return HTTPResult(statusCode: 200, body: Data(#"{"subscriptionTier":"GrokPro"}"#.utf8))
            default:
                return HTTPResult(statusCode: 404, body: Data())
            }
        }
        let outcome = await harness.service.refresh()
        guard case .success(let snapshot) = outcome else {
            return XCTFail("Unexpected \(outcome)")
        }
        XCTAssertEqual(snapshot.planName, "GrokPro")
    }

    func testRetryOnceOn401AndClearOnlyAfterThreeFailures() async throws {
        let client = ScriptedHTTPClient()
        let harness = try await makeHarness(client: client, now: Date(timeIntervalSince1970: 1_000), expiresIn: 10_000)
        var refreshCount = 0
        client.handler = { request in
            if request.url == OAuthEndpoints.token {
                refreshCount += 1
                let body = #"{"access_token":"next-\#(refreshCount)","refresh_token":"rot-\#(refreshCount)","expires_in":10000}"#
                return HTTPResult(statusCode: 200, body: Data(body.utf8))
            }
            return HTTPResult(statusCode: 401, body: Data("{}".utf8))
        }
        let first = await harness.service.refresh()
        guard case .failure(.unauthorized, _) = first else {
            return XCTFail("Expected one unauthorized failure, got \(first)")
        }
        let stillThere = try await harness.credentials.load()
        XCTAssertEqual(stillThere?.refreshToken, "rot-1")

        _ = await harness.service.refresh()
        let afterTwo = try await harness.credentials.load()
        XCTAssertNotNil(afterTwo)
        let third = await harness.service.refresh()
        guard case .signedOut(.sessionCleared) = third else {
            return XCTFail("Expected session clear, got \(third)")
        }
        let cleared = try await harness.credentials.load()
        XCTAssertNil(cleared)
    }

    func testSuccessResetsFailureCount() async throws {
        let client = ScriptedHTTPClient()
        let harness = try await makeHarness(client: client, now: Date(), expiresIn: 10_000)
        var calls = 0
        client.handler = { request in
            if request.url == OAuthEndpoints.token {
                return HTTPResult(statusCode: 200, body: Data(#"{"access_token":"t","refresh_token":"r","expires_in":10000}"#.utf8))
            }
            calls += 1
            if calls < 5 {
                return HTTPResult(statusCode: 401, body: Data())
            }
            return HTTPResult(statusCode: 200, body: Self.billingJSON)
        }
        _ = await harness.service.refresh()
        _ = await harness.service.refresh()
        let recovered = await harness.service.refresh()
        guard case .success = recovered else {
            return XCTFail("Expected recovery, got \(recovered)")
        }
        client.handler = { request in
            if request.url == OAuthEndpoints.token {
                return HTTPResult(statusCode: 200, body: Data(#"{"access_token":"t2","refresh_token":"r2","expires_in":10000}"#.utf8))
            }
            return HTTPResult(statusCode: 401, body: Data())
        }
        _ = await harness.service.refresh()
        _ = await harness.service.refresh()
        let remaining = try await harness.credentials.load()
        XCTAssertNotNil(remaining)
    }

    func testProactiveRefreshUsesNewToken() async throws {
        let client = ScriptedHTTPClient()
        let now = Date(timeIntervalSince1970: 5_000)
        let harness = try await makeHarness(client: client, now: now, expiresIn: 60)
        client.handler = { request in
            if request.url == OAuthEndpoints.token {
                return HTTPResult(statusCode: 200, body: Data(#"{"access_token":"fresh-access","refresh_token":"fresh-refresh","expires_in":3600}"#.utf8))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fresh-access")
            if request.url == GrokAPI.billing {
                return HTTPResult(statusCode: 200, body: Self.billingJSON)
            }
            return HTTPResult(statusCode: 200, body: Self.subscriptionJSON)
        }
        let outcome = await harness.service.refresh()
        guard case .success = outcome else {
            return XCTFail("Unexpected \(outcome)")
        }
        let refreshed = try await harness.credentials.load()
        XCTAssertEqual(refreshed?.accessToken, "fresh-access")
    }

    func testTransportDoesNotClearSession() async throws {
        let client = ScriptedHTTPClient()
        let harness = try await makeHarness(client: client, now: Date(), expiresIn: 10_000)
        try await harness.cache.save(UsageSnapshot(usedPercent: 3, planName: "Premium", fetchedAt: Date()))
        client.handler = { _ in throw HTTPClientError.transport }
        let outcome = await harness.service.refresh()
        guard case .failure(.transport, let cached) = outcome else {
            return XCTFail("Unexpected \(outcome)")
        }
        XCTAssertEqual(cached?.usedPercent, 3)
        let kept = try await harness.credentials.load()
        XCTAssertNotNil(kept)
    }

    private func makeHarness(client: ScriptedHTTPClient, now: Date, expiresIn: TimeInterval) async throws -> Harness {
        let paths = AppPaths(root: root)
        let credentials = CredentialStore(paths: paths)
        let cache = CacheStore(paths: paths)
        try await credentials.save(StoredCredentials(
            accessToken: "old-access",
            refreshToken: "old-refresh",
            expiresAt: now.addingTimeInterval(expiresIn)
        ))
        let service = UsageService(
            client: client,
            credentials: credentials,
            cache: cache,
            clock: { now }
        )
        return Harness(service: service, credentials: credentials, cache: cache)
    }

    private struct Harness {
        var service: UsageService
        var credentials: CredentialStore
        var cache: CacheStore
    }

    private static let billingJSON = Data("""
    {"config":{"creditUsagePercent":6,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","end":"2026-12-01T00:00:00Z"},"productUsage":[{"product":"GrokChat","usagePercent":4},{"product":"GrokBuild","usagePercent":1},{"product":"GrokBot","usagePercent":1}]}}
    """.utf8)

    private static let subscriptionJSON = Data("""
    {"subscriptions":[{"tier":"SUBSCRIPTION_TIER_PREMIUM","status":"SUBSCRIPTION_STATUS_ACTIVE","billingSystem":"BILLING_SYSTEM_COMMERCE","createTime":"2026-10-13T00:00:00Z","billingPeriodEnd":"2027-10-13T00:00:00Z"}],"dominantPlan":{"surfaceNames":{"SURFACE_DISPLAY":"Premium"}}}
    """.utf8)
}
