import XCTest
@testable import VictorAddons

final class QuickVotesTests: XCTestCase {
    func testParsesTheDaemonMessage() {
        let v = QuickVotes(json: ["type": "quick_votes", "yes": 5, "no": 2, "yes_no_resets_in_s": 280,
                                  "abcd": ["A": 3, "B": 0, "C": 1, "D": 2], "abcd_voters": 5, "abcd_resets_in_s": 120])
        XCTAssertEqual(v, QuickVotes(yes: 5, no: 2, yesNoResetsIn: 280, abcd: [3, 0, 1, 2], abcdVoters: 5, abcdResetsIn: 120))
        XCTAssertEqual(v.text, "🗳️ Vote   5 × ✅ · 2 × ❌ · 3 × 🇦 · 1 × 🇨 · 2 × 🇩")
    }

    func testOnlyTheGroupsSomeoneAnswered() {
        XCTAssertEqual(QuickVotes(yes: 0, no: 1).text, "🗳️ Vote   1 × ❌")
        XCTAssertEqual(QuickVotes(yes: 2, no: 0).text, "🗳️ Vote   2 × ✅")
        XCTAssertEqual(QuickVotes(abcd: [0, 2, 0, 0], abcdVoters: 2).text, "🗳️ Vote   2 × 🇧")
        XCTAssertEqual(QuickVotes(json: [:]).text, "")
    }
}
