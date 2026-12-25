import XCTest
@testable import VictorAddons

final class BacklogStatusTests: XCTestCase {
    private func at(_ h: Int, _ m: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: h, minute: m))!
    }
    private func json(_ state: String, _ from: Date, _ to: Date, _ extra: String) -> String {
        "{\"state\":\"\(state)\",\"from\":\(from.timeIntervalSince1970),\"to\":\(to.timeIntervalSince1970),\(extra)}"
    }

    func testNothingRecordedMeansNoRow() {
        XCTAssertNil(BacklogStatus().title(waiting: nil))
    }

    func testRunningThenDoneThenGone() {
        var s = BacklogStatus()
        s.handle(json("running", at(17, 51), at(18, 26), "\"done\":12,\"total\":41"))
        XCTAssertEqual(s.title(waiting: at(17, 51)), "🔋 Transcribing recording 17:51–18:26 · 12/41")
        s.handle(json("done", at(17, 51), at(18, 26), "\"lines\":28"), now: at(18, 41))
        XCTAssertEqual(s.title(waiting: nil, now: at(18, 42)),
                       "🔋 Recording 17:51–18:26 transcribed at 18:41 · 28 lines")
        XCTAssertNil(s.title(waiting: nil, now: at(18, 41).addingTimeInterval(BacklogStatus.keep)))
    }

    func testStretchesOfOneCatchUpReadAsOne() {
        var s = BacklogStatus()
        s.handle(json("done", at(17, 51), at(18, 26), "\"lines\":28"), now: at(18, 41))
        s.handle(json("done", at(18, 26), at(18, 41), "\"lines\":1"), now: at(18, 42))
        XCTAssertEqual(s.title(waiting: nil, now: at(18, 43)),
                       "🔋 Recording 17:51–18:41 transcribed at 18:42 · 29 lines")
    }

    func testAFailureOrADeadWhisperIsNotTranscribing() {
        for stop in [{ (s: inout BacklogStatus) in s.handle("{\"state\":\"failed\"}") },
                     { (s: inout BacklogStatus) in s.whisperStopped() }] {
            var s = BacklogStatus()
            s.handle(json("running", at(10, 0), at(10, 5), "\"done\":0,\"total\":3"))
            stop(&s)
            XCTAssertEqual(s.title(waiting: at(10, 0)), "🔋 Recording from 10:00 waiting to be transcribed")
        }
    }

    func testAnOrphanSidecarIsNotWaiting() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = root.appendingPathComponent("battery-audio")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{\"start\":1000}".utf8).write(to: dir.appendingPathComponent("a.s16le16k.json"))
        XCTAssertNil(BacklogStatus.oldestWaiting(in: root))
        try Data([0, 0]).write(to: dir.appendingPathComponent("a.s16le16k.pcm"))
        XCTAssertEqual(BacklogStatus.oldestWaiting(in: root), Date(timeIntervalSince1970: 1000))
    }
}
