import XCTest
@testable import VictorAddons

final class ControlPillTests: XCTestCase {
    func testHidingKeepsWhatOtherAppsPutInTheList() {
        XCTAssertEqual(ControlPill.updated(["x"], hiding: ["a"], hide: true), ["x", "a"])
        XCTAssertEqual(ControlPill.updated(["a", "x"], hiding: ["a"], hide: true), ["x", "a"])
        XCTAssertEqual(ControlPill.updated(["x", "a"], hiding: ["a"], hide: false), ["x"])
    }

    func testRoute() {
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/control-pill?show=1"), .testControlPill(["show": "1"]))
    }
}
