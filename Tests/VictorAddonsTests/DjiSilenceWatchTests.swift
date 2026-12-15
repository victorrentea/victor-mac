import XCTest
@testable import VictorAddons

final class DjiSilenceWatchTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var posted: [Date] = []
    private var withdrawn = 0

    private func watch() -> DjiSilenceWatch {
        DjiSilenceWatch(now: { [unowned self] in self.clock },
                        post: { [unowned self] in self.posted.append($0) },
                        withdraw: { [unowned self] in self.withdrawn += 1 })
    }

    private func armed() -> DjiSilenceWatch {
        let w = watch()
        w.gateChanged(.linked)
        w.whisperRunningChanged(true)
        w.sourceChanged("🎤")
        return w
    }

    private func pass(_ seconds: TimeInterval, _ w: DjiSilenceWatch) {
        clock = clock.addingTimeInterval(seconds)
        w.tick()
    }

    func testFiveMinutesOfQuietOnALinkedDjiPostsOnce() {
        let w = armed()
        let start = clock
        pass(299, w)
        XCTAssertTrue(posted.isEmpty)
        pass(1, w)
        XCTAssertEqual(posted, [start], "says since when it has been quiet")
        pass(600, w)
        XCTAssertEqual(posted.count, 1, "once per silent run")
    }

    func testVoiceOnTheMicChannelRestartsTheClock() {
        let w = armed()
        pass(240, w)
        w.voice("Victor")
        pass(240, w)
        XCTAssertTrue(posted.isEmpty)
    }

    func testTheRoomTalkingIsNotTheDji() {
        let w = armed()
        pass(240, w)
        w.voice("Audience")
        pass(60, w)
        XCTAssertEqual(posted.count, 1)
    }

    func testVoiceAfterTheNotificationWithdrawsItAndRearms() {
        let w = armed()
        pass(300, w)
        w.voice("Victor")
        XCTAssertEqual(withdrawn, 1)
        XCTAssertFalse(w.isNotified)
        pass(300, w)
        XCTAssertEqual(posted.count, 2, "a new silent run, a new notification")
    }

    func testNotWatchedWithoutALinkedTx() {
        let w = watch()
        w.gateChanged(.noTx)
        w.whisperRunningChanged(true)
        w.sourceChanged("🎤")
        pass(3600, w)
        XCTAssertTrue(posted.isEmpty)
    }

    func testNotWatchedWhenAnotherMicIsTheSource() {
        let w = armed()
        w.sourceChanged("🎙️")
        pass(3600, w)
        XCTAssertTrue(posted.isEmpty)
    }

    func testNotWatchedWhileWhisperIsOff() {
        let w = armed()
        w.whisperRunningChanged(false)
        pass(3600, w)
        XCTAssertTrue(posted.isEmpty)
    }

    func testClockStartsWhenTheConditionsDoNotBefore() {
        let w = watch()
        w.gateChanged(.linked)
        w.sourceChanged("🎤")
        pass(3600, w)            // whisper off: proves nothing
        w.whisperRunningChanged(true)
        pass(299, w)
        XCTAssertTrue(posted.isEmpty)
        pass(1, w)
        XCTAssertEqual(posted.count, 1)
    }

    func testBodySaysSinceWhen() {
        XCTAssertTrue(DjiSilenceWatch.body(since: clock).contains("since \(MicDeadAlarm.hhmm(clock))"))
        XCTAssertEqual(DjiSilenceWatch.title, "DJI connected, but no sound")
    }
}
