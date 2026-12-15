import XCTest
@testable import VictorAddons

final class ZoomShareWindowsTests: XCTestCase {
    func testAnnotationWindowMeansSharing() {
        XCTAssertTrue(ZoomShareWindows.isSharing(windowNames: ["Zoom Meeting", "Annotation - Zoom"]))
    }

    func testShareToolbarMeansSharing() {
        XCTAssertTrue(ZoomShareWindows.isSharing(windowNames: ["zoom share toolbar window"]))
    }

    func testMeetingWithoutShareIsNotSharing() {
        XCTAssertFalse(ZoomShareWindows.isSharing(windowNames: ["Zoom Meeting", "Zoom Workplace", ""]))
    }

    // 👤 The face shadow's trigger: Zoom's annotation layer over the Retina itself.
    private let retina = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    private func annotation(_ b: CGRect, pid: pid_t = 7, onScreen: Bool = true) -> ShareWindowInfo {
        ShareWindowInfo(ownerPID: pid, name: "Annotation - Zoom", bounds: b, onScreen: onScreen)
    }

    func testAnnotationOverTheRetinaSharesIt() {
        XCTAssertTrue(ZoomShareWindows.sharesDisplay(windows: [annotation(retina)], zoomPID: 7, display: retina))
    }

    func testAnnotationOverAnotherScreenDoesNot() {
        let asus = CGRect(x: 1728, y: 0, width: 1920, height: 1080)
        XCTAssertFalse(ZoomShareWindows.sharesDisplay(windows: [annotation(asus)], zoomPID: 7, display: retina))
    }

    func testCallWithoutShareDoesNot() {
        let call = [ShareWindowInfo(ownerPID: 7, name: "Zoom Meeting", bounds: retina, onScreen: true),
                    annotation(retina, onScreen: false),
                    annotation(retina, pid: 9)]
        XCTAssertFalse(ZoomShareWindows.sharesDisplay(windows: call, zoomPID: 7, display: retina))
    }
}
