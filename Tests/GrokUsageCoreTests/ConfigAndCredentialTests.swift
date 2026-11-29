import XCTest
@testable import GrokUsageCore

final class ConfigAndCredentialTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("grok-usage-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testConfigDefaultsClampAndReread() async throws {
        let store = ConfigStore(fileURL: root.appendingPathComponent("config.json"))
        let created = try await store.load()
        XCTAssertEqual(created.pollIntervalSeconds, 300)
        XCTAssertEqual(try mode(root), 0o700)
        XCTAssertEqual(try mode(root.appendingPathComponent("config.json")), 0o600)

        try "not json".data(using: .utf8)!.write(to: root.appendingPathComponent("config.json"))
        let fallback = try await store.load()
        XCTAssertEqual(fallback.pollIntervalSeconds, 300)
        let preserved = try String(contentsOf: root.appendingPathComponent("config.json"))
        XCTAssertEqual(preserved, "not json")

        let low = #"{"pollIntervalSeconds":30,"keep":true}"#.data(using: .utf8)!
        try low.write(to: root.appendingPathComponent("config.json"))
        let clamped = try await store.load()
        XCTAssertEqual(clamped.pollIntervalSeconds, 60)
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("config.json")).contains("keep"))

        let edited = #"{"pollIntervalSeconds":180}"#.data(using: .utf8)!
        try edited.write(to: root.appendingPathComponent("config.json"))
        let reread = try await store.load()
        XCTAssertEqual(reread.pollIntervalSeconds, 180)
        XCTAssertEqual(try mode(root.appendingPathComponent("config.json")), 0o600)
    }

    func testOAuthClientIdFallsBackToBuiltInConstant() throws {
        let missing = try XCTUnwrap(ConfigStore.parse(Data(#"{"pollIntervalSeconds":300}"#.utf8)))
        XCTAssertNil(missing.oauthClientId)
        XCTAssertEqual(missing.resolvedOAuthClientId, OAuthEndpoints.clientID)

        let blank = try XCTUnwrap(ConfigStore.parse(Data(#"{"oauthClientId":"  "}"#.utf8)))
        XCTAssertEqual(blank.resolvedOAuthClientId, OAuthEndpoints.clientID)

        let override = try XCTUnwrap(ConfigStore.parse(Data(#"{"pollIntervalSeconds":120,"oauthClientId":"override-client"}"#.utf8)))
        XCTAssertEqual(override.oauthClientId, "override-client")
        XCTAssertEqual(override.resolvedOAuthClientId, "override-client")
        XCTAssertEqual(override.pollIntervalSeconds, 120)
    }

    func testAuthLogScrubsSecrets() throws {
        let url = root.appendingPathComponent("grok-usage.log")
        AuthLog.append("callback code=secret-code refresh_token=secret-refresh", to: url)
        let text = try String(contentsOf: url)
        XCTAssertTrue(text.contains("callback"))
        XCTAssertFalse(text.contains("secret-code"))
        XCTAssertFalse(text.contains("secret-refresh"))
        XCTAssertEqual(try mode(url), 0o600)
    }

    func testCredentialPermissionsRedactionAndSymlinkRefusal() async throws {
        let file = root.appendingPathComponent("credentials.json")
        let store = CredentialStore(fileURL: file)
        let secret = "super-secret-access-token-value"
        let refresh = "super-secret-refresh-token-value"
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)
        try await store.save(StoredCredentials(accessToken: secret, refreshToken: refresh, expiresAt: expiry, tokenType: "Bearer"))
        XCTAssertEqual(try mode(file), 0o600)
        let loadedValue = try await store.load()
        let loaded = try XCTUnwrap(loadedValue)
        XCTAssertEqual(loaded.accessToken, secret)
        XCTAssertFalse(loaded.needsRefresh(at: expiry.addingTimeInterval(-6 * 60)))
        XCTAssertTrue(loaded.needsRefresh(at: expiry.addingTimeInterval(-4 * 60)))
        XCTAssertFalse(String(describing: loaded).contains(secret))
        XCTAssertFalse(String(reflecting: loaded).contains(secret))
        XCTAssertFalse(String(describing: loaded).contains(refresh))

        let outside = root.appendingPathComponent("outside.json")
        try Data("{}".utf8).write(to: outside)
        let link = root.appendingPathComponent("linked.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let linkedStore = CredentialStore(fileURL: link)
        do {
            try await linkedStore.save(StoredCredentials(accessToken: secret))
            XCTFail("Expected symlink refusal")
        } catch let error as SecureFileError {
            guard case .symlinkRefused = error else {
                XCTFail("Unexpected error \(error)")
                return
            }
        }
        XCTAssertFalse(try String(contentsOf: outside).contains(secret))
    }

    func testNeverAcceptsGrokCLIAuthFile() async throws {
        let grok = root.appendingPathComponent(".grok", isDirectory: true)
        try FileManager.default.createDirectory(at: grok, withIntermediateDirectories: true)
        let auth = grok.appendingPathComponent("auth.json")
        try Data(#"{"keep":"cli"}"#.utf8).write(to: auth)
        let store = CredentialStore(fileURL: auth)
        do {
            _ = try await store.load()
            XCTFail("Expected the CLI auth file to be refused")
        } catch let error as SecureFileError {
            guard case .forbiddenGrokCLIAuth = error else {
                XCTFail("Unexpected error \(error)")
                return
            }
        }
        XCTAssertEqual(try String(contentsOf: auth), #"{"keep":"cli"}"#)
        XCTAssertTrue(SecureFile.isGrokCLIAuthFile(auth))
        XCTAssertFalse(SecureFile.isGrokCLIAuthFile(root.appendingPathComponent("credentials.json")))
    }

    func testLivePathsIgnoreGrokCLIHome() {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let paths = AppPaths.live(environment: [:], home: home)
        XCTAssertEqual(paths.root.lastPathComponent, ".grok-usage")
        XCTAssertEqual(paths.credentialsFile.lastPathComponent, "credentials.json")
        XCTAssertFalse(SecureFile.isGrokCLIAuthFile(paths.credentialsFile))
        let custom = AppPaths.live(environment: ["GROK_USAGE_HOME": "/tmp/grok-usage-home"], home: home)
        XCTAssertEqual(custom.root.path, "/tmp/grok-usage-home")
    }

    private func mode(_ url: URL) throws -> Int {
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        let raw = values[.posixPermissions] as? NSNumber
        return (raw?.intValue ?? 0) & 0o777
    }
}
