import XCTest
@testable import VictorAddons

final class CallCaptionsTextTests: XCTestCase {
    func testAppendJoinsWithOneSpace() {
        XCTAssertEqual(CallCaptionsText.append("", " hello ", keep: 100), "hello")
        XCTAssertEqual(CallCaptionsText.append("hello", "world", keep: 100), "hello world")
        XCTAssertEqual(CallCaptionsText.append("hello", "  ", keep: 100), "hello")
        XCTAssertEqual(CallCaptionsText.append("hello", ".", keep: 100), "hello")
        XCTAssertEqual(CallCaptionsText.append("", " . ", keep: 100), "")
    }

    func testTailCutsAtAWordBoundary() {
        XCTAssertEqual(CallCaptionsText.tail("alpha beta gamma", keep: 9), "gamma")
        XCTAssertEqual(CallCaptionsText.tail("short", keep: 9), "short")
    }

    func testWordsToDropFindsTheFewest() {
        // Fits once at most 4 of 10 words remain.
        XCTAssertEqual(CallCaptionsText.wordsToDrop(total: 10) { 10 - $0 <= 4 }, 6)
        XCTAssertEqual(CallCaptionsText.wordsToDrop(total: 10) { _ in true }, 0)
        XCTAssertEqual(CallCaptionsText.wordsToDrop(total: 3) { $0 >= 3 }, 3)
    }

    func testReadingTimeIsTwiceFourWordsASecond() {
        XCTAssertEqual(CallCaptionsText.readSeconds(words: 8), 4, accuracy: 0.001)
        XCTAssertEqual(CallCaptionsText.readSeconds(words: 0), 0, accuracy: 0.001)
    }

    func testReadUntilQueuesNewWordsCappedByWhatIsShown() {
        // 10 new words at t=100: 5 s of reading.
        XCTAssertEqual(CallCaptionsText.readUntil(previous: 0, now: 100, newWords: 10, shownWords: 10), 105, accuracy: 0.001)
        // Another 10 a second later: queued after the first 10 (110), shown 20 caps at 111.
        XCTAssertEqual(CallCaptionsText.readUntil(previous: 105, now: 101, newWords: 10, shownWords: 20), 110, accuracy: 0.001)
        // A long monologue: the queue is capped by what still fits on screen (24 words = 12 s).
        XCTAssertEqual(CallCaptionsText.readUntil(previous: 160, now: 120, newWords: 6, shownWords: 24), 132, accuracy: 0.001)
        // One word still gets the minimum hold.
        XCTAssertEqual(CallCaptionsText.readUntil(previous: 0, now: 50, newWords: 1, shownWords: 1), 52, accuracy: 0.001)
    }

    func testUnseenDropsWhatFadedAlready() {
        XCTAssertEqual(CallCaptionsText.unseen("hello there. how are you", after: "hello there."), "how are you")
        XCTAssertEqual(CallCaptionsText.unseen("hello there.", after: "hello there."), "")
        XCTAssertEqual(CallCaptionsText.unseen("brand new words", after: ""), "brand new words")
        // The seen text scrolled out of the engine's tail entirely: everything is new.
        XCTAssertEqual(CallCaptionsText.unseen("something else", after: "old stuff"), "something else")
    }
}

