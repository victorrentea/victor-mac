import XCTest
@testable import VictorAddons

final class CallCaptionsTextTests: XCTestCase {
    private typealias T = CallCaptionsText

    func testALoneFullStopIsNoWord() {
        XCTAssertFalse(T.hasWords(" . "))
        XCTAssertTrue(T.words([.init(text: " .", start: 0, end: 1)], after: 0, pauses: []).isEmpty)
    }

    func testRunsInsideOneWordAreGlued() {
        let w = T.words([.init(text: " mod", start: 0, end: 1), .init(text: "ule", start: 1, end: 2),
                         .init(text: " next", start: 2, end: 3)], after: 0, pauses: [])
        XCTAssertEqual(w.map(\.text), ["module", "next"])
        XCTAssertEqual(w[0].end, 2)
    }

    /// Times as the transcriber gave them on 2026-12-16: the pause is inside "Yes,".
    func testAPauseGoesToTheFirstWordEndingAfterIt() {
        let w = T.words([.init(text: " Yes,", start: 3.06, end: 4.5), .init(text: " exactly.", start: 4.5, end: 5.16)],
                        after: 2.94, pauses: [.init(start: 2.7, end: 4.2)])
        XCTAssertEqual(w.map(\.afterPause), [true, false])
    }

    func testAPauseBetweenTwoWordsOfAFinal() {
        let w = T.words([.init(text: "one", start: 0, end: 1), .init(text: " two", start: 1, end: 3)],
                        after: 0, pauses: [.init(start: 1, end: 2.5)])
        XCTAssertEqual(w.map(\.afterPause), [false, true])
    }

    func testAVolatileResultBreaksOnlyAtItsStart() {
        let piece = T.Piece(text: " And then we", start: 7.8, end: 11.6)
        XCTAssertEqual(T.words([piece], after: 7.74, pauses: [.init(start: 7, end: 10.5)]).map(\.afterPause),
                       [true, false, false])
        XCTAssertEqual(T.words([piece], after: 7.74, pauses: [.init(start: 9, end: 10.5)]).map(\.afterPause),
                       [false, false, false])
    }

    /// The pause came after "That one", inside the volatile's one long range.
    func testAPauseAfterAVolatileIsNotGivenToIt() {
        XCTAssertEqual(T.words([.init(text: " That one", start: 5.22, end: 6.8)], after: 5.16,
                               pauses: [.init(start: 5.8, end: 6.7)]).map(\.afterPause), [false, false])
    }

    func testPausesAreFoundInTheAudio() {
        var p = SpeechPauses(sampleRate: 1000)
        let loud = [Float](repeating: 0.1, count: 1000)
        p.feed(loud); p.feed([Float](repeating: 0, count: 500)); p.feed(loud)
        XCTAssertTrue(p.found.isEmpty, "half a second is a breath")
        p.feed([Float](repeating: 0, count: 1000)); p.feed(loud)
        XCTAssertEqual(p.found.count, 1)
        XCTAssertEqual(p.found[0].start, 2.5, accuracy: 0.06)
        XCTAssertEqual(p.found[0].end, 3.5, accuracy: 0.06)
    }

    /// Victor's boxes on the 1728 pt Retina; 👤 his camera starts at 1170.
    func testBothSizesStayLeftOfTheCamera() {
        typealias P = CallCaptionsPill
        XCTAssertLessThanOrEqual(1728 * P.smallSpot.centre + P.canvas.width / 2, 1170)
        XCTAssertLessThanOrEqual(1728 * (P.bigSpot.centre + P.bigWidth / 2), 1170)
        // The engine label's strip above the text is not part of the box he drew.
        XCTAssertEqual((P.canvas.height - P.style.headroom) * 1728 * P.bigWidth / P.canvas.width, 112, accuracy: 4)
    }

    // MARK: - The lines on screen

    private func ticker() -> LiveCaptionBand.TickerView {
        let v = LiveCaptionBand.TickerView(style: CallCaptionsPill.style)
        v.canvas = CallCaptionsPill.canvas
        return v
    }

    func testAPauseStartsANewLine() {
        let v = ticker()
        v.setWords(["hello", "there"], committed: 2)
        v.setWords(["hello", "there", "yes"], committed: 2, breaks: [2])
        XCTAssertEqual(v.lineTexts, ["hello there", "yes"])
    }

    func testAPauseFoundLaterSplitsTheLine() {
        let v = ticker()
        v.setWords(["hello", "there", "yes"], committed: 0)
        v.setWords(["hello", "there", "yes"], committed: 3, breaks: [2])
        XCTAssertEqual(v.lineTexts, ["hello there", "yes"])
    }

    func testAnOldLineLeavesAfterItsOwnReadTimeAndNeverComesBack() {
        let v = ticker()
        v.setWords(["hello", "there"], committed: 0)
        let t = CACurrentMediaTime()
        v.advance(dt: 0.01, now: t + 1)
        XCTAssertEqual(v.lineTexts, ["hello there"])
        v.advance(dt: 0.01, now: t + 2.5)
        XCTAssertEqual(v.lineTexts, [])
        // The final comes late and shorter: still gone.
        v.setWords(["hello"], committed: 1)
        XCTAssertEqual(v.lineTexts, [])
        v.setWords(["hello", "so"], committed: 1, breaks: [1])
        XCTAssertEqual(v.lineTexts, ["so"])
    }

    func testACorrectionThatOverflowsWraps() {
        let v = ticker()
        let short = (0..<12).map { "w\($0)" }
        v.setWords(short, committed: 0)
        XCTAssertEqual(v.lineTexts.count, 1)
        v.setWords(short.map { $0 == "w0" ? $0 : "lengthened" + $0 }, committed: 12)
        XCTAssertGreaterThan(v.lineTexts.count, 1)
        XCTAssertEqual(v.lineTexts.joined(separator: " ").split(separator: " ").last, "lengthenedw11")
    }

    func testHoldKeepsLines() {
        let v = ticker()
        v.setWords(["a", "b"], committed: 2, breaks: [1])
        let t = CACurrentMediaTime()
        v.hold = .all
        v.advance(dt: 0.01, now: t + 60)
        XCTAssertEqual(v.lineTexts, ["a", "b"])
        v.hold = .last
        v.advance(dt: 0.01, now: t + 61)
        v.advance(dt: 0.01, now: t + 62)
        XCTAssertEqual(v.lineTexts, ["b"])
    }

    func testCuttingTheHeadKeepsTheLines() {
        let v = ticker()
        v.setWords(["a", "b", "c"], committed: 3, breaks: [1, 2]) // two lines fit: "a" is pushed out
        XCTAssertEqual(v.lineTexts, ["b", "c"])
        v.dropHead(1)
        v.setWords(["b", "c", "d"], committed: 3, breaks: [0, 1])
        XCTAssertEqual(v.lineTexts, ["b", "c d"])
    }

    func testAGrowingLastWordIsNotACorrection() {
        XCTAssertEqual(LiveCaptionBand.TickerView.align(["the", "mod"], ["the", "module"], growing: true).count, 2)
        XCTAssertEqual(LiveCaptionBand.TickerView.align(["the", "mod"], ["the", "module"]).count, 1)
    }

    // MARK: - ElevenLabs segments

    func testEachSegmentAndThePartialStartALine() {
        let f = CallCaptionsText.feed(segments: ["Hello there.", "How are you?"], voices: [[], []],
                                      partial: "I am", dropped: 0)
        XCTAssertEqual(f.words.map(\.text), ["Hello", "there.", "How", "are", "you?", "I", "am"])
        XCTAssertEqual(f.committed, 5)
        XCTAssertEqual(f.words.indices.filter { f.words[$0].afterPause }, [2, 5])
    }

    func testANewVoiceInsideACorrectedSegmentStartsALine() {
        let f = CallCaptionsText.feed(segments: ["yes I agree no wait"], voices: [[3]], partial: "", dropped: 7)
        XCTAssertEqual(f.words.indices.filter { f.words[$0].afterPause }, [3])
        XCTAssertEqual(f.base, 7)
        XCTAssertEqual(f.committed, 5)
    }

    func testNothingYet() {
        let f = CallCaptionsText.feed(segments: [], voices: [], partial: "so", dropped: 0)
        XCTAssertEqual(f.words.map(\.text), ["so"])
        XCTAssertFalse(f.words[0].afterPause)
        XCTAssertEqual(f.committed, 0)
    }
}
