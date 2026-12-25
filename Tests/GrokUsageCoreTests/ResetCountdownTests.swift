import XCTest
@testable import GrokUsageCore

final class ResetCountdownTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testDaysHoursAndMinutes() {
        let reset = now.addingTimeInterval(TimeInterval((2 * 24 * 60 + 3 * 60 + 4) * 60))
        XCTAssertEqual(ResetCountdown.english(until: reset, now: now), "2 days, 3 hours, 4 minutes")
    }

    func testSingularUnits() {
        let reset = now.addingTimeInterval(TimeInterval((1 * 24 * 60 + 1 * 60 + 1) * 60))
        XCTAssertEqual(ResetCountdown.english(until: reset, now: now), "1 day, 1 hour, 1 minute")
    }

    func testDaysWithZeroHours() {
        let reset = now.addingTimeInterval(TimeInterval((2 * 24 * 60 + 4) * 60))
        XCTAssertEqual(ResetCountdown.english(until: reset, now: now), "2 days, 0 hours, 4 minutes")
    }

    func testHoursAndMinutesWhenDaysAreZero() {
        let reset = now.addingTimeInterval(TimeInterval((3 * 60 + 4) * 60))
        XCTAssertEqual(ResetCountdown.english(until: reset, now: now), "3 hours, 4 minutes")
        let one = now.addingTimeInterval(TimeInterval((1 * 60 + 1) * 60))
        XCTAssertEqual(ResetCountdown.english(until: one, now: now), "1 hour, 1 minute")
    }

    func testMinutesOnlyWhenDaysAndHoursAreZero() {
        let reset = now.addingTimeInterval(4 * 60)
        XCTAssertEqual(ResetCountdown.english(until: reset, now: now), "4 minutes")
        let one = now.addingTimeInterval(60)
        XCTAssertEqual(ResetCountdown.english(until: one, now: now), "1 minute")
    }

    func testSubMinuteShowsLessThanOneMinute() {
        XCTAssertEqual(ResetCountdown.english(until: now.addingTimeInterval(1), now: now), "< 1 minute")
        XCTAssertEqual(ResetCountdown.english(until: now.addingTimeInterval(59), now: now), "< 1 minute")
        XCTAssertEqual(
            ResetCountdown.display(until: now.addingTimeInterval(59.9), now: now),
            .lessThanAMinute
        )
    }

    func testPastAndZeroAreHidden() {
        XCTAssertNil(ResetCountdown.english(until: now, now: now))
        XCTAssertNil(ResetCountdown.english(until: now.addingTimeInterval(-1), now: now))
        XCTAssertEqual(ResetCountdown.display(until: now.addingTimeInterval(-30), now: now), .hidden)
    }

    func testFloorsPartialMinutes() {
        // 2 minutes 59 seconds is still 2 minutes, not rounded up.
        let reset = now.addingTimeInterval(2 * 60 + 59)
        XCTAssertEqual(ResetCountdown.english(until: reset, now: now), "2 minutes")
    }
}
