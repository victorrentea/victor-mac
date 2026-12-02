import XCTest
@testable import VictorAddons

/// 🎥 Auto Layout Zoom on share: only the start of a Zoom share, only while ticked.
final class ZoomAutoLayoutSettingsTests: XCTestCase {
    func testRunsWhenAZoomShareStartsAndTheRowIsTicked() {
        XCTAssertTrue(ZoomAutoLayoutSettings.shouldRun(sharingNow: true, zoomSharing: true, enabled: true))
    }

    func testDoesNothingWhenTheShareEnds() {
        XCTAssertFalse(ZoomAutoLayoutSettings.shouldRun(sharingNow: false, zoomSharing: false, enabled: true))
    }

    func testDoesNothingForATeamsShare() {
        XCTAssertFalse(ZoomAutoLayoutSettings.shouldRun(sharingNow: true, zoomSharing: false, enabled: true))
    }

    func testDoesNothingWhenUnticked() {
        XCTAssertFalse(ZoomAutoLayoutSettings.shouldRun(sharingNow: true, zoomSharing: true, enabled: false))
    }
}
