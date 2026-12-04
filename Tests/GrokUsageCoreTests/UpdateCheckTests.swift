import XCTest
@testable import GrokUsageCore

final class UpdateCheckTests: XCTestCase {
    func testSemanticVersionOrdersNumerically() {
        let older = SemanticVersion("1.0.9")
        let newer = SemanticVersion("v1.0.10")
        XCTAssertEqual(SemanticVersion.compare(older!, newer!), .orderedAscending)
        XCTAssertTrue(newer! > older!)
        XCTAssertEqual(SemanticVersion("1.0"), SemanticVersion("1.0.0"))
        XCTAssertEqual(SemanticVersion.compare(SemanticVersion("1.2")!, SemanticVersion("1.1.9")!), .orderedDescending)
        XCTAssertNil(SemanticVersion("1.01"))
        XCTAssertNil(SemanticVersion(""))
    }

    func testLatestReleaseJSON() throws {
        let body = """
        {"tag_name":"v1.4.0","html_url":"https://github.com/gry79/grok-usage/releases/tag/v1.4.0","draft":false,"prerelease":false}
        """.data(using: .utf8)!
        let release = try XCTUnwrap(UpdateCheck.decode(body))
        XCTAssertEqual(release.displayTag, "v1.4.0")
        XCTAssertEqual(release.pageURL.absoluteString, "https://github.com/gry79/grok-usage/releases/tag/v1.4.0")
        let offer = UpdateCheck.newerRelease(current: "1.0.9", body: body)
        XCTAssertEqual(offer?.displayTag, "v1.4.0")
        XCTAssertNil(UpdateCheck.newerRelease(current: "1.4.0", body: body))
        XCTAssertNil(UpdateCheck.newerRelease(current: "2.0", body: body))

        let bare = #"{"tag_name":"1.2.3"}"#.data(using: .utf8)!
        XCTAssertEqual(UpdateCheck.decode(bare)?.displayTag, "v1.2.3")
        XCTAssertEqual(UpdateCheck.decode(bare)?.pageURL, UpdateCheck.releasesPageURL)
    }

    func testDraftAndPrereleaseAreIgnored() {
        let draft = #"{"tag_name":"v9.0.0","draft":true,"prerelease":false}"#.data(using: .utf8)!
        let preview = #"{"tag_name":"v9.0.0","draft":false,"prerelease":true}"#.data(using: .utf8)!
        XCTAssertNil(UpdateCheck.decode(draft))
        XCTAssertNil(UpdateCheck.decode(preview))
        XCTAssertNil(UpdateCheck.decode(Data("not-json".utf8)))
        XCTAssertNil(UpdateCheck.newerRelease(current: "1.0.0", body: draft))
    }

    func testReleaseRequestHeaders() {
        let request = UpdateCheck.request()
        XCTAssertEqual(request.url, UpdateCheck.latestReleaseURL)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "grok-usage")
        XCTAssertEqual(request.timeoutInterval, 10)
    }

    func testUpdateConfigDefaultsAndClamp() throws {
        let missing = try XCTUnwrap(ConfigStore.parse(Data(#"{"pollIntervalSeconds":300}"#.utf8)))
        XCTAssertTrue(missing.updateCheck)
        XCTAssertEqual(missing.updateCheckIntervalHours, 6)

        let off = try XCTUnwrap(ConfigStore.parse(Data(#"{"updateCheck":false,"updateCheckIntervalHours":0}"#.utf8)))
        XCTAssertFalse(off.updateCheck)
        XCTAssertEqual(off.updateCheckIntervalHours, 1)

        let custom = try XCTUnwrap(ConfigStore.parse(Data(#"{"updateCheck":true,"updateCheckIntervalHours":12}"#.utf8)))
        XCTAssertTrue(custom.updateCheck)
        XCTAssertEqual(custom.updateCheckIntervalHours, 12)
    }
}
