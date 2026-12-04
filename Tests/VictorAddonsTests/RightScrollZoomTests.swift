import XCTest
@testable import VictorAddons

final class RightScrollZoomTests: XCTestCase {

    func testAPlainRightClickIsReplayedAtTheRelease() {
        var gesture = RightScrollZoom()
        XCTAssertEqual(gesture.down(enabled: true), .swallow)
        XCTAssertEqual(gesture.up(), .replayClick)
    }

    func testAScrollWhileHeldIsAZoomAndTheClickNeverGoesOut() {
        var gesture = RightScrollZoom()
        _ = gesture.down(enabled: true)
        XCTAssertTrue(gesture.scroll(buttonDown: true))
        XCTAssertTrue(gesture.scroll(buttonDown: true))
        XCTAssertEqual(gesture.up(), .swallow)
        // The next click is a click again.
        _ = gesture.down(enabled: true)
        XCTAssertEqual(gesture.up(), .replayClick)
    }

    func testDisabledLeavesTheButtonAlone() {
        var gesture = RightScrollZoom()
        XCTAssertEqual(gesture.down(enabled: false), .pass)
        XCTAssertFalse(gesture.scroll(buttonDown: true))
        XCTAssertEqual(gesture.up(), .pass)
    }

    func testAScrollWithNoPressScrolls() {
        var gesture = RightScrollZoom()
        XCTAssertFalse(gesture.scroll(buttonDown: false))
        XCTAssertFalse(gesture.scroll(buttonDown: true))
    }

    func testALostReleaseDoesNotLeaveScrollsZooming() {
        var gesture = RightScrollZoom()
        _ = gesture.down(enabled: true)
        XCTAssertFalse(gesture.scroll(buttonDown: false))
        XCTAssertFalse(gesture.scroll(buttonDown: true))
        XCTAssertEqual(gesture.up(), .pass)
    }

    func testADragPastTheSlopHandsThePressOverAndTheReleasePasses() {
        var gesture = RightScrollZoom()
        XCTAssertEqual(gesture.down(enabled: true, x: 100, y: 100), .swallow)
        XCTAssertEqual(gesture.drag(x: 103, y: 102), .asMove)      // a hand resting on the button
        XCTAssertEqual(gesture.drag(x: 90, y: 100), .releasePress)  // ← a gesture stroke
        XCTAssertEqual(gesture.drag(x: 60, y: 100), .pass)
        XCTAssertFalse(gesture.scroll(buttonDown: true))            // a scroll now is a scroll
        XCTAssertEqual(gesture.up(), .pass)
    }

    func testOnceZoomingTheHandMayTravel() {
        var gesture = RightScrollZoom()
        _ = gesture.down(enabled: true, x: 100, y: 100)
        XCTAssertTrue(gesture.scroll(buttonDown: true))
        XCTAssertEqual(gesture.drag(x: 300, y: 100), .asMove)
        XCTAssertEqual(gesture.up(), .swallow)
    }

    func testADragWithTheZoomOffIsNotOurs() {
        var gesture = RightScrollZoom()
        _ = gesture.down(enabled: false, x: 100, y: 100)
        XCTAssertEqual(gesture.drag(x: 300, y: 100), .pass)
    }
}
