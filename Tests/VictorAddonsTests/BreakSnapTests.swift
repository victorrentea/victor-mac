import XCTest
@testable import VictorAddons

final class BreakSnapTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    private func at(_ h: Int, _ m: Int, _ s: Int = 0, tz: TimeZone? = nil) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz ?? utc
        return cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: h, minute: m, second: s))!
    }

    func testThirteenMinutesBeforeHalfPastSnapsToIt() {
        let slot = BreakSnap.slot(now: at(12, 17), timeZone: utc)
        XCTAssertEqual(slot, BreakSnap.Slot(target: at(12, 30), mark: ":30"))
        XCTAssertEqual(slot?.title, "☕️ until :30")
    }

    func testTwelveMinutesBeforeTheHourSnapsToColonZeroZero() {
        let slot = BreakSnap.slot(now: at(12, 48), timeZone: utc)
        XCTAssertEqual(slot, BreakSnap.Slot(target: at(13, 0), mark: ":00"))
    }

    func testElevenToFourteenMinutesAway() {
        XCTAssertNotNil(BreakSnap.slot(now: at(12, 19), timeZone: utc))   // 11
        XCTAssertNotNil(BreakSnap.slot(now: at(12, 16), timeZone: utc))   // 14
    }

    func testExactlyTenOrFifteenLeavesTheRowsAlone() {
        XCTAssertNil(BreakSnap.slot(now: at(12, 20), timeZone: utc))
        XCTAssertNil(BreakSnap.slot(now: at(12, 15), timeZone: utc))
        XCTAssertNil(BreakSnap.slot(now: at(12, 2), timeZone: utc))       // 28 away
        XCTAssertNil(BreakSnap.slot(now: at(12, 25), timeZone: utc))      // 5 away
    }

    func testRoundsToTheNearestMinute() {
        XCTAssertNil(BreakSnap.slot(now: at(12, 19, 40), timeZone: utc))      // 10:20 → 10
        XCTAssertNotNil(BreakSnap.slot(now: at(12, 19, 20), timeZone: utc))   // 10:40 → 11
        XCTAssertNotNil(BreakSnap.slot(now: at(12, 15, 40), timeZone: utc))   // 14:20 → 14
        XCTAssertNil(BreakSnap.slot(now: at(12, 15, 20), timeZone: utc))      // 14:40 → 15
        XCTAssertEqual(BreakSnap.slot(now: at(12, 17, 25), timeZone: utc)?.target, at(12, 30))
    }

    func testHalfHourZoneReadsTheMarkThere() {
        let india = TimeZone(identifier: "Asia/Kolkata")!       // UTC+5:30
        // 12:17 UTC is 17:47 in India: 13 min to their :00, which is 12:30 UTC.
        let slot = BreakSnap.slot(now: at(12, 17), timeZone: india)
        XCTAssertEqual(slot, BreakSnap.Slot(target: at(12, 30), mark: ":00"))
    }
}
