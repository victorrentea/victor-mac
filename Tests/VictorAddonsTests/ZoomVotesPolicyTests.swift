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
        XCTAssertEqual(t.thumbs, 4)
    }

    func testThumbsAreHeldAfterTheyFade() {
        let t0 = Date()
        var h = ZoomVotesPolicy.thumbsHeld(now: 3, held: 0, lastSeen: nil, at: t0)
        XCTAssertEqual(h.held, 3)
        h = ZoomVotesPolicy.thumbsHeld(now: 0, held: h.held, lastSeen: h.lastSeen, at: t0 + 60)   // faded
        XCTAssertEqual(h.held, 3)
        h = ZoomVotesPolicy.thumbsHeld(now: 1, held: h.held, lastSeen: h.lastSeen, at: t0 + 90)   // fewer now
        XCTAssertEqual(h.held, 3)
        h = ZoomVotesPolicy.thumbsHeld(now: 0, held: h.held, lastSeen: h.lastSeen, at: t0 + 90 + ZoomVotesPolicy.thumbsHold)
        XCTAssertEqual(h.held, 0)
        XCTAssertTrue(ZoomVotesPolicy.isThumbsUp("Thumbs Up"))
        XCTAssertTrue(ZoomVotesPolicy.isThumbsUp("👍"))
    }
}

final class ZoomChatVotesPolicyTests: XCTestCase {
    func testReadsTheRowsDescription() {
        // Seen live on 2026-12-11.
        XCTAssertEqual(ZoomChatVotesPolicy.row("You, a b, 6:47 PM", previous: nil),
                       .init(sender: "You", text: "a b", minute: 18 * 60 + 47))
        XCTAssertEqual(ZoomChatVotesPolicy.row("Ana Pop, a,b, 9:05 AM", previous: nil)?.text, "a,b")
        let ana = ZoomChatVotesPolicy.Row(sender: "Ana Pop", text: "a", minute: 18 * 60 + 47)
        XCTAssertEqual(ZoomChatVotesPolicy.row("C, 18:48", previous: ana),
                       .init(sender: "Ana Pop", text: "C", minute: 18 * 60 + 48))
        // A grouped follow-up, seen live: no sender, no time.
        XCTAssertEqual(ZoomChatVotesPolicy.row("b, ", previous: ana), .init(sender: "Ana Pop", text: "b", minute: ana.minute))
        XCTAssertNil(ZoomChatVotesPolicy.row("b, ", previous: nil))
        XCTAssertNil(ZoomChatVotesPolicy.row("12:30 PM", previous: ana))
    }

    func testOnlyLetterAnswersCount() {
        XCTAssertEqual(ZoomChatVotesPolicy.letters("a"), [0])
        XCTAssertEqual(ZoomChatVotesPolicy.letters("B"), [1])
        XCTAssertEqual(ZoomChatVotesPolicy.letters("a,b"), [0, 1])
        XCTAssertEqual(ZoomChatVotesPolicy.letters("a B"), [0, 1])
        XCTAssertEqual(ZoomChatVotesPolicy.letters("a b c"), [0, 1, 2])
        XCTAssertEqual(ZoomChatVotesPolicy.letters("C."), [2])
        XCTAssertNil(ZoomChatVotesPolicy.letters("a bit late"))
        XCTAssertNil(ZoomChatVotesPolicy.letters("E"))
        XCTAssertNil(ZoomChatVotesPolicy.letters("ok"))
    }

    func testEachPersonsLastAnswerOfTheCurrentQuestion() {
        let m = 18 * 60
        let rows: [ZoomChatVotesPolicy.Row] = [
            .init(sender: "Old", text: "d", minute: m - 20),        // an earlier question
            .init(sender: "Ana", text: "a", minute: m),
            .init(sender: "Bob", text: "a b", minute: m + 1),
            .init(sender: "Ana", text: "c", minute: m + 2),         // a second letter: A and C
            .init(sender: "Cid", text: "thanks", minute: m + 2),    // not an answer
            .init(sender: "You", text: "b", minute: m + 2),         // the host
        ]
        let t = ZoomChatVotesPolicy.tally(rows, nowMinute: m + 3)
        XCTAssertEqual(t.abcd, [2, 1, 1, 0])
        XCTAssertEqual(t.voters, 2)
        XCTAssertEqual(ZoomChatVotesPolicy.tally(rows, nowMinute: m + 9).voters, 0)   // 5 min quiet: forgotten
        XCTAssertEqual(ZoomChatVotesPolicy.tally(rows, nowMinute: m + 3, includeOwn: true).voters, 3)
    }

    /// Victor's live case: a, b, b, a as four messages → A and B, once each.
    func testSeparateMessagesAddUp() {
        let m = 19 * 60
        let rows = ["a", "b", "b", "a"].map { ZoomChatVotesPolicy.Row(sender: "Ana", text: $0, minute: m) }
        let t = ZoomChatVotesPolicy.tally(rows, nowMinute: m)
        XCTAssertEqual(t.abcd, [1, 1, 0, 0])
        XCTAssertEqual(t.voters, 1)
    }
}
