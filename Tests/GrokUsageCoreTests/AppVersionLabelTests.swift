import XCTest
@testable import GrokUsageCore

final class AppVersionLabelTests: XCTestCase {
    func testPrefixesTheMarketingVersion() {
        XCTAssertEqual(AppVersionLabel.display(shortVersion: "1.0.8"), "v1.0.8")
        XCTAssertEqual(AppVersionLabel.display(shortVersion: " 1.0.0 "), "v1.0.0")
    }

    func testDoesNotDoubleAnExistingV() {
        XCTAssertEqual(AppVersionLabel.display(shortVersion: "v1.0.8"), "v1.0.8")
        XCTAssertEqual(AppVersionLabel.display(shortVersion: "V1.2.3"), "v1.2.3")
    }

    func testMissingVersionIsNil() {
        XCTAssertNil(AppVersionLabel.display(shortVersion: nil))
        XCTAssertNil(AppVersionLabel.display(shortVersion: ""))
        XCTAssertNil(AppVersionLabel.display(shortVersion: "   "))
        XCTAssertNil(AppVersionLabel.display(shortVersion: "v"))
    }
}
