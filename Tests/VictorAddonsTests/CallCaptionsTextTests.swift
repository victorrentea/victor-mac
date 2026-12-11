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
}
