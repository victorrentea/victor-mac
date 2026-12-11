import XCTest
@testable import VictorAddons

final class ZoomVotesPolicyTests: XCTestCase {
    func testParsesZoomsReactionSummary() {
        // Seen live on 2026-12-11.
        XCTAssertEqual(ZoomVotesPolicy.parse("1 participant(s) send(s) Heart reaction(s)")?.kind, "Heart")
        XCTAssertEqual(ZoomVotesPolicy.parse("12 participants send Yes reactions")?.count, 12)
        XCTAssertNil(ZoomVotesPolicy.parse("Ask to unmute"))
    }

    func testCountsOnlyYesAndNo() {
        let t = ZoomVotesPolicy.tally(["3 participant(s) send(s) Yes reaction(s)",
                                       "1 participant(s) send(s) No reaction(s)",
                                       "4 participant(s) send(s) Thumbs Up reaction(s)",
                                       "Stop video"])
        XCTAssertEqual(t.yes, 3)
        XCTAssertEqual(t.no, 1)
    }
}
