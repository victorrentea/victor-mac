import XCTest
@testable import VictorAddons

/// 🎥 Auto Layout Zoom on share: only the start of Zoom sending the Retina out,
/// only while ticked.
final class ZoomAutoLayoutSettingsTests: XCTestCase {
    func testRunsWhenZoomStartsSharingTheRetinaAndTheRowIsTicked() {
        XCTAssertTrue(ZoomAutoLayoutSettings.shouldRun(zoomSharesRetinaNow: true, enabled: true))
    }

    func testDoesNothingWhenTheShareEnds() {
        XCTAssertFalse(ZoomAutoLayoutSettings.shouldRun(zoomSharesRetinaNow: false, enabled: true))
    }

    func testDoesNothingWhenUnticked() {
        XCTAssertFalse(ZoomAutoLayoutSettings.shouldRun(zoomSharesRetinaNow: true, enabled: false))
    }
}
