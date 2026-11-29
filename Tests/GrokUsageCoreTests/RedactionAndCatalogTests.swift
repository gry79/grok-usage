import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GrokUsageCore

final class RedactionAndCatalogTests: XCTestCase {
    func testRedactionKeepsUsageFields() throws {
        let raw = """
        {"config":{"creditUsagePercent":6,"access_token":"secret-access-token","email":"a@b.co"},"note":"mail a@b.co and eyJaaaaaaaaa.bbbbbbbbbb.cccccccccc"}
        """.data(using: .utf8)!
        let redacted = Redaction.redactJSON(raw, secrets: ["secret-access-token"])
        let text = String(decoding: redacted, as: UTF8.self)
        XCTAssertTrue(text.contains("creditUsagePercent"))
        XCTAssertTrue(text.contains("6"))
        XCTAssertFalse(text.contains("secret-access-token"))
        XCTAssertFalse(text.contains("a@b.co"))
        XCTAssertFalse(text.contains("eyJaaaaaaaaa"))
        XCTAssertTrue(text.contains("<redacted>"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: redacted) as? [String: Any])
        let config = try XCTUnwrap(object["config"] as? [String: Any])
        XCTAssertEqual(config["creditUsagePercent"] as? Int, 6)
        XCTAssertEqual(config["access_token"] as? String, "<redacted>")
    }

    func testProbeWritesRedactedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("grok-usage-probe-\(UUID().uuidString)", isDirectory: true)
        let client = ScriptedHTTPClient()
        let token = "secret-access-token-value"
        client.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(token)")
            let body = #"{"creditUsagePercent":4,"accessToken":"\#(token)","echo":"\#(token)"}"#
            return HTTPResult(statusCode: 200, body: Data(body.utf8))
        }
        let report = await ProbeRunner.run(
            credentials: StoredCredentials(accessToken: token, refreshToken: "secret-refresh-token-value"),
            client: client,
            directory: root.appendingPathComponent("probe"),
            now: Date(timeIntervalSince1970: 0)
        )
        XCTAssertFalse(report.signedOut)
        XCTAssertEqual(report.files.count, 4)
        let billing = try String(contentsOf: root.appendingPathComponent("probe/billing.json"))
        XCTAssertTrue(billing.contains("creditUsagePercent"))
        XCTAssertFalse(billing.contains(token))
        XCTAssertFalse(billing.contains("secret-refresh-token-value"))
        let mode = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("probe/billing.json").path)
        let permissions = (mode[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(permissions & 0o777, 0o600)
        try? FileManager.default.removeItem(at: root)
    }

    func testStringCatalogCoversUIStrings() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let catalogURL = root.appendingPathComponent("Sources/GrokUsage/Resources/Localizable.xcstrings")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any]
        XCTAssertEqual(catalog?["sourceLanguage"] as? String, "en")
        let strings = try XCTUnwrap(catalog?["strings"] as? [String: Any])
        let pattern = try NSRegularExpression(pattern: #"L\.(?:tr|format)\(\s*"((?:\\.|[^"\\])*)""#)
        let app = root.appendingPathComponent("Sources/GrokUsage")
        let files = try FileManager.default.subpathsOfDirectory(atPath: app.path).filter { $0.hasSuffix(".swift") }
        var used = Set<String>()
        for file in files {
            let source = try String(contentsOf: app.appendingPathComponent(file), encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            pattern.enumerateMatches(in: source, range: range) { match, _, _ in
                guard let match, match.numberOfRanges > 1, let slice = Range(match.range(at: 1), in: source) else { return }
                used.insert(String(source[slice]).replacingOccurrences(of: "\\\"", with: "\""))
            }
            if source.contains("Text(\"") && !file.hasSuffix("UsagePopoverView.swift") {
                XCTFail("Hard-coded Text in \(file)")
            }
        }
        XCTAssertFalse(used.isEmpty)
        for key in used.sorted() {
            let entry = strings[key] as? [String: Any]
            let localizations = entry?["localizations"] as? [String: Any]
            let english = localizations?["en"] as? [String: Any]
            let unit = english?["stringUnit"] as? [String: Any]
            XCTAssertEqual(unit?["value"] as? String, key, "Missing English catalog entry for \(key)")
        }
    }
}
