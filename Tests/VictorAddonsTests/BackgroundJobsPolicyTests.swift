import XCTest
@testable import VictorAddons

/// ⏰ Background jobs — plist reading, health, and when a dated job is spent.
final class BackgroundJobsPolicyTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Bucharest")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func job(_ schedule: JobSchedule, modified: Date = Date(timeIntervalSince1970: 0),
                     loaded: Bool = true, pid: Int? = nil, exit: Int = 0) -> BackgroundJob {
        BackgroundJob(label: "ro.victorrentea.x", plistPath: "/tmp/x.plist", program: "x", schedule: schedule,
                      logPaths: [], plistModified: modified, loaded: loaded, pid: pid, lastExit: exit)
    }

    // MARK: schedule

    func testScheduleKinds() {
        XCTAssertEqual(BackgroundJobsPolicy.schedule(["KeepAlive": true]), .keepAlive)
        XCTAssertEqual(BackgroundJobsPolicy.schedule(["KeepAlive": ["SuccessfulExit": false]]), .keepAlive)
        XCTAssertEqual(BackgroundJobsPolicy.schedule(["RunAtLoad": true]), .atLogin)
        XCTAssertEqual(BackgroundJobsPolicy.schedule(["StartInterval": 300, "RunAtLoad": true]), .every(300))
        XCTAssertEqual(BackgroundJobsPolicy.schedule(["StartCalendarInterval": ["Hour": 10, "Minute": 0]]),
                       .calendar([JobCalendarEntry(hour: 10, minute: 0)]))
        XCTAssertEqual(BackgroundJobsPolicy.schedule([:]), .onDemand)
    }

    func testDatedEntriesMakeAOneShot() {
        let dated = BackgroundJobsPolicy.schedule(["StartCalendarInterval": [
            ["Month": 12, "Day": 17, "Hour": 9, "Minute": 0], ["Month": 12, "Day": 18, "Hour": 9, "Minute": 0]]])
        XCTAssertTrue(dated.isOneShot)
        XCTAssertFalse(JobSchedule.calendar([JobCalendarEntry(hour: 4, minute: 15)]).isOneShot)
    }

    func testProgramSkipsTheInterpreter() {
        XCTAssertEqual(BackgroundJobsPolicy.program(["ProgramArguments": ["/usr/bin/python3", "/opt/a/watch.py"]]), "/opt/a/watch.py")
        XCTAssertEqual(BackgroundJobsPolicy.program(["ProgramArguments": ["/bin/zsh", "-l", "-c", "cd x && ./run"]]), "cd x && ./run")
        XCTAssertEqual(BackgroundJobsPolicy.program(["Program": "/opt/b/server"]), "/opt/b/server")
    }

    // MARK: launchctl list

    func testParseLaunchctlList() {
        let text = "PID\tStatus\tLabel\n-\t0\tro.victorrentea.a\n123\t0\tro.victorrentea.b\n-\t1\tro.victorrentea.c\n-\t-15\tro.victorrentea.d\n"
        let m = BackgroundJobsPolicy.parseLaunchctlList(text)
        XCTAssertNil(m["ro.victorrentea.a"]!.pid)
        XCTAssertEqual(m["ro.victorrentea.b"]!.pid, 123)
        XCTAssertEqual(m["ro.victorrentea.c"]!.status, 1)
        XCTAssertEqual(m["ro.victorrentea.d"]!.status, -15)
    }

    // MARK: health

    /// whatsapp-keepalive on 2026-12-07: a daily job whose last run exited 1, seen by no one.
    func testNonZeroExitIsFailing() {
        XCTAssertEqual(BackgroundJobsPolicy.health(job(.every(86400), exit: 1)), .failing)
    }

    func testKilledBySignalIsNotFailing() {
        XCTAssertEqual(BackgroundJobsPolicy.health(job(.every(300), exit: -15)), .ok)
        XCTAssertEqual(BackgroundJobsPolicy.health(job(.atLogin, exit: -9)), .ok)
    }

    func testKeepAliveDownIsFailing() {
        XCTAssertEqual(BackgroundJobsPolicy.health(job(.keepAlive, pid: nil)), .failing)
        XCTAssertEqual(BackgroundJobsPolicy.health(job(.keepAlive, pid: 42, exit: 1)), .ok)
    }

    func testOtherStates() {
        XCTAssertEqual(BackgroundJobsPolicy.health(job(.every(300), loaded: false)), .notLoaded)
        XCTAssertEqual(BackgroundJobsPolicy.health(job(.every(300), pid: 7)), .running)
        XCTAssertEqual(BackgroundJobsPolicy.health(job(.calendar([JobCalendarEntry(month: 12, day: 9, hour: 10, minute: 0)]))), .upcoming)
    }

    // MARK: spent dated jobs

    /// wa-simona-facturi: written 31 Oct 01:13, due 31 Oct 10:30 — spent by December.
    func testDatedJobThatRanIsSpent() {
        let j = job(.calendar([JobCalendarEntry(month: 10, day: 31, hour: 10, minute: 30)]), modified: date(2026, 10, 31, 1, 13))
        XCTAssertTrue(BackgroundJobsPolicy.isSpent(j, now: date(2026, 12, 7, 23, 0), calendar: cal))
    }

    func testDatedJobNotYetDueIsKept() {
        let j = job(.calendar([JobCalendarEntry(month: 12, day: 9, hour: 10, minute: 0)]), modified: date(2026, 12, 5))
        XCTAssertFalse(BackgroundJobsPolicy.isSpent(j, now: date(2026, 12, 7), calendar: cal))
    }

    func testOneDayOfGraceAfterTheDate() {
        let j = job(.calendar([JobCalendarEntry(month: 12, day: 9, hour: 10, minute: 0)]), modified: date(2026, 12, 5))
        XCTAssertFalse(BackgroundJobsPolicy.isSpent(j, now: date(2026, 12, 9, 22, 0), calendar: cal))
        XCTAssertTrue(BackgroundJobsPolicy.isSpent(j, now: date(2026, 12, 10, 10, 1), calendar: cal))
    }

    /// Written in December for a January date: last January's date predates the plist, so it has not run.
    func testDatedJobForNextYearIsKept() {
        let j = job(.calendar([JobCalendarEntry(month: 1, day: 15, hour: 9, minute: 0)]), modified: date(2026, 12, 7))
        XCTAssertFalse(BackgroundJobsPolicy.isSpent(j, now: date(2026, 12, 20), calendar: cal))
        XCTAssertTrue(BackgroundJobsPolicy.isSpent(j, now: date(2027, 1, 17), calendar: cal))
    }

    /// Dated in December, still installed in January: last year's date counts, it must not wait for next December.
    func testSpentAcrossNewYear() {
        let j = job(.calendar([JobCalendarEntry(month: 12, day: 9, hour: 10, minute: 0)]), modified: date(2026, 12, 5))
        XCTAssertTrue(BackgroundJobsPolicy.isSpent(j, now: date(2027, 1, 3), calendar: cal))
    }

    /// disable-invoice-forward-task: 17 and 18 Dec — spent only after both.
    func testEveryDateMustHaveRun() {
        let j = job(.calendar([JobCalendarEntry(month: 12, day: 17, hour: 9, minute: 0),
                               JobCalendarEntry(month: 12, day: 18, hour: 9, minute: 0)]), modified: date(2026, 12, 2))
        XCTAssertFalse(BackgroundJobsPolicy.isSpent(j, now: date(2026, 12, 18, 12, 0), calendar: cal))
        XCTAssertTrue(BackgroundJobsPolicy.isSpent(j, now: date(2026, 12, 19, 10, 0), calendar: cal))
    }

    func testRecurringAndRunningJobsAreNeverSpent() {
        XCTAssertFalse(BackgroundJobsPolicy.isSpent(job(.calendar([JobCalendarEntry(hour: 10, minute: 0)])), now: date(2026, 12, 7), calendar: cal))
        let running = job(.calendar([JobCalendarEntry(month: 10, day: 31, hour: 10, minute: 30)]), modified: date(2026, 10, 1), pid: 9)
        XCTAssertFalse(BackgroundJobsPolicy.isSpent(running, now: date(2026, 12, 7), calendar: cal))
    }

    // MARK: text

    func testScheduleText() {
        XCTAssertEqual(BackgroundJobsPolicy.scheduleText(.every(300)), "every 5 min")
        XCTAssertEqual(BackgroundJobsPolicy.scheduleText(.every(21600)), "every 6 h")
        XCTAssertEqual(BackgroundJobsPolicy.scheduleText(.every(86400)), "daily")
        XCTAssertEqual(BackgroundJobsPolicy.scheduleText(.calendar([JobCalendarEntry(hour: 4, minute: 15)])), "daily 04:15")
        XCTAssertEqual(BackgroundJobsPolicy.scheduleText(.calendar([JobCalendarEntry(weekday: 6, hour: 3, minute: 30)])), "weekly Sat 03:30")
        XCTAssertEqual(BackgroundJobsPolicy.scheduleText(.calendar([JobCalendarEntry(month: 12, day: 9, hour: 10, minute: 0)])), "once, 9 Dec 10:00")
        XCTAssertEqual(BackgroundJobsPolicy.scheduleText(.calendar((9...13).map { JobCalendarEntry(hour: $0, minute: 15) })),
                       "daily 09:15, 10:15 +3")
    }

    func testTitles() {
        XCTAssertEqual(BackgroundJobsPolicy.parentTitle(total: 30, failing: 0), "⏰ Background jobs (30)")
        XCTAssertEqual(BackgroundJobsPolicy.parentTitle(total: 30, failing: 1), "⏰ Background jobs · ❌ 1 failing")
        XCTAssertEqual(BackgroundJobsPolicy.statusTitle(failing: 0), "")
        XCTAssertEqual(BackgroundJobsPolicy.rowTitle(job(.every(86400), exit: 1)), "❌ x — daily · exit 1")
    }

    func testFailingJobsFirstInTheirGroup() {
        let a = BackgroundJob(label: "ro.victorrentea.a", plistPath: "", program: "", schedule: .every(60), logPaths: [], plistModified: Date(), loaded: true)
        let z = BackgroundJob(label: "ro.victorrentea.z", plistPath: "", program: "", schedule: .every(60), logPaths: [], plistModified: Date(), loaded: true, lastExit: 1)
        let d = BackgroundJob(label: "ro.victorrentea.d", plistPath: "", program: "", schedule: .atLogin, logPaths: [], plistModified: Date(), loaded: true)
        let groups = BackgroundJobsPolicy.groups([a, d, z])
        XCTAssertEqual(groups.map { $0.map(\.label) }, [["ro.victorrentea.z", "ro.victorrentea.a"], ["ro.victorrentea.d"]])
    }
}
