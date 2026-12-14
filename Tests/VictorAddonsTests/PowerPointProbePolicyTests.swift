import XCTest
@testable import VictorAddons

/// When the PowerPoint poll may spawn `osascript` (see `PowerPointProbePolicy`).
final class PowerPointProbePolicyTests: XCTestCase {
    private let policy = PowerPointProbePolicy()

    private func decide(running: Bool = true, frontmost: Bool = false, wasFrontmost: Bool = false,
                        presenting: Bool = false, since: TimeInterval? = 2) -> PowerPointProbePolicy.Decision {
        policy.decide(running: running, frontmost: frontmost, wasFrontmost: wasFrontmost,
                      presenting: presenting, sinceLastProbe: since)
    }

    func testPowerPointClosedNeverSpawns() {
        XCTAssertEqual(decide(running: false, frontmost: true, presenting: true, since: 60), .gone)
    }

    func testFrontmostProbesEveryTick() {
        XCTAssertEqual(decide(frontmost: true, since: 2), .probe)
    }

    func testLeavingTheFrontProbesOnceMoreToCloseTheSlideTiming() {
        XCTAssertEqual(decide(wasFrontmost: true, since: 2), .probe)
    }

    func testSlideShowProbesEveryTickEvenInTheBackground() {
        XCTAssertEqual(decide(presenting: true, since: 2), .probe)
    }

    func testBackgroundSlowsToTenSeconds() {
        XCTAssertEqual(decide(since: 2), .skip)
        XCTAssertEqual(decide(since: 8), .skip)
        // The 2 s timer drifts a little; the 5th tick must not slip to the 6th.
        XCTAssertEqual(decide(since: 9.96), .probe)
        XCTAssertEqual(decide(since: 9.5), .probe)
        XCTAssertEqual(decide(since: 9.49), .skip)
        XCTAssertEqual(decide(since: 12), .probe)
    }

    func testFirstSightOfPowerPointProbesAtOnce() {
        XCTAssertEqual(decide(since: nil), .probe)
    }
}
