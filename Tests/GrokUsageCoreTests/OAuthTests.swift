import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GrokUsageCore

final class OAuthTests: XCTestCase {
    func testSHA256AndPKCEVector() {
        XCTAssertEqual(hex(SHA256.hash(Data())), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(hex(SHA256.hash(Data("abc".utf8))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        XCTAssertEqual(PKCE.challenge(for: verifier), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let generated = PKCE.generate()
        XCTAssertGreaterThanOrEqual(generated.verifier.count, 43)
        XCTAssertLessThanOrEqual(generated.verifier.count, 128)
        XCTAssertEqual(generated.challenge, PKCE.challenge(for: generated.verifier))
    }

    func testAuthorizeURLUsesPKCEPlanAndFixedRedirect() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let url = OAuthRequests.authorizationURL(pkce: pkce, state: "state-1", nonce: "nonce-1")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        XCTAssertEqual(value("response_type"), "code")
        XCTAssertEqual(value("client_id"), "b1a00492-073a-47ea-816f-4c329264a828")
        XCTAssertEqual(value("redirect_uri"), "http://127.0.0.1:56121/callback")
        XCTAssertEqual(value("code_challenge_method"), "S256")
        XCTAssertEqual(value("code_challenge"), pkce.challenge)
        XCTAssertEqual(value("plan"), "generic")
        XCTAssertEqual(value("state"), "state-1")
        XCTAssertEqual(value("nonce"), "nonce-1")
        XCTAssertTrue(value("scope")?.contains("offline_access") == true)
        XCTAssertTrue(value("scope")?.contains("grok-cli:access") == true)
        XCTAssertNil(value("client_secret"))
        XCTAssertFalse(url.absoluteString.contains("client_secret"))
        XCTAssertEqual(OAuthEndpoints.redirectPort, 56121)
        XCTAssertEqual(OAuthEndpoints.redirectPath, "/callback")
        let overridden = OAuthRequests.authorizationURL(clientID: "override-client", pkce: pkce, state: "state-1", nonce: "nonce-1")
        let overriddenID = URLComponents(url: overridden, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == "client_id" }?
            .value
        XCTAssertEqual(overriddenID, "override-client")
    }

    func testTokenRequestsAndRotation() async throws {
        let client = ScriptedHTTPClient()
        let provider = XaiOAuthProvider(client: client, sleep: { _ in })
        client.handler = { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            XCTAssertFalse(body.contains("client_secret"))
            if body.contains("grant_type=authorization_code") {
                XCTAssertTrue(body.contains("code_verifier="))
                XCTAssertTrue(body.contains("code=abc"))
                return HTTPResult(statusCode: 200, body: Data(#"{"access_token":"access-1","refresh_token":"refresh-1","expires_in":3600,"token_type":"Bearer"}"#.utf8))
            }
            if body.contains("grant_type=refresh_token") {
                XCTAssertTrue(body.contains("refresh_token=refresh-1"))
                return HTTPResult(statusCode: 200, body: Data(#"{"access_token":"access-2","expires_in":120}"#.utf8))
            }
            return HTTPResult(statusCode: 500, body: Data())
        }
        let pkce = PKCE(verifier: "verifier-1")
        let first = try await provider.exchangeAuthorizationCode("abc", pkce: pkce)
        let now = Date(timeIntervalSince1970: 1_000)
        let stored = first.stored(now: now, previous: nil)
        XCTAssertEqual(stored.refreshToken, "refresh-1")
        XCTAssertEqual(stored.expiresAt, now.addingTimeInterval(3600))
        let rotated = try await provider.refresh(refreshToken: "refresh-1")
        let next = rotated.stored(now: now, previous: stored)
        XCTAssertEqual(next.accessToken, "access-2")
        XCTAssertEqual(next.refreshToken, "refresh-1")
        XCTAssertEqual(next.expiresAt, now.addingTimeInterval(120))
        XCTAssertFalse(String(reflecting: next).contains("access-2"))
    }

    func testDevicePollInterpreter() {
        XCTAssertEqual(TokenResponseParser.devicePoll(status: 400, body: Data(#"{"error":"authorization_pending"}"#.utf8)), .pending)
        XCTAssertEqual(TokenResponseParser.devicePoll(status: 400, body: Data(#"{"error":"slow_down"}"#.utf8)), .slowDown)
        XCTAssertEqual(TokenResponseParser.devicePoll(status: 400, body: Data(#"{"error":"access_denied"}"#.utf8)), .denied)
        XCTAssertEqual(TokenResponseParser.devicePoll(status: 400, body: Data(#"{"error":"expired_token"}"#.utf8)), .expired)
        let success = TokenResponseParser.devicePoll(status: 200, body: Data(#"{"access_token":"a","refresh_token":"r","expires_in":10}"#.utf8))
        guard case .success(let tokens) = success else {
            return XCTFail("Expected success")
        }
        XCTAssertEqual(tokens.accessToken, "a")
        XCTAssertEqual(tokens.refreshToken, "r")
    }

    func testFormEncodingEscapesReservedCharacters() {
        let body = String(data: FormBody.encode([("refresh_token", "a b+c/=")]), encoding: .utf8)
        XCTAssertEqual(body, "refresh_token=a%20b%2Bc%2F%3D")
    }

    func testAuthFailurePolicyClearsOnThirdFailure() {
        var policy = AuthFailurePolicy()
        XCTAssertFalse(policy.recordFailure())
        XCTAssertFalse(policy.recordFailure())
        XCTAssertTrue(policy.recordFailure())
        policy.recordSuccess()
        XCTAssertEqual(policy.consecutiveFailures, 0)
    }

    func testCLIHeadersMatchReferenceClient() {
        var request = GrokAPI.get(url: GrokAPI.billing, token: "token-value", style: .cli)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "xai-grok-cli/0.2.111")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-grok-client-version"), "0.2.111")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-grok-client-mode"), "cli")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-grok-client-identifier"), "grok-usage-menubar")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-value")
        request = GrokAPI.get(url: GrokAPI.subscriptions, token: "token-value", style: .web)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://grok.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://grok.com/")
        XCTAssertNil(request.value(forHTTPHeaderField: "x-grok-client-mode"))
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

final class ScriptedHTTPClient: HTTPClient, @unchecked Sendable {
    var handler: (URLRequest) throws -> HTTPResult = { _ in
        HTTPResult(statusCode: 500, body: Data())
    }
    private(set) var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests.append(request)
        return try handler(request)
    }
}
