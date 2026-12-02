import CoreAudio
import XCTest
@testable import VictorAddons

/// The tap runs only during a call: outside one, Zoom being open is not a reason
/// to capture its output (and every capture lights the orange indicator).
@available(macOS 14.2, *)
final class CallAudioTapTests: XCTestCase {
    func testNoCallMeansNoTapEvenWithZoomOpen() {
        XCTAssertEqual(CallAudioTap.desiredTargets(ids: [42, 7], inCall: false), [])
    }

    func testInACallEveryZoomTeamsProcessIsTappedInAStableOrder() {
        XCTAssertEqual(CallAudioTap.desiredTargets(ids: [42, 7], inCall: true), [7, 42])
    }

    func testBrowsersAreNotAmongTheTargets() {
        XCTAssertFalse(CallAudioTap.bundlePrefixes.contains { $0.contains("Chrome") || $0.contains("Safari") })
    }
}
