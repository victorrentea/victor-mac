import XCTest
@testable import VictorAddons

final class WhatsAppFrontTests: XCTestCase {
    private let retina = CGRect(x: 0, y: 40, width: 1800, height: 1100)
    private let asus = CGRect(x: 1800, y: 25, width: 1920, height: 1055)
    private lazy var visible = [retina, asus]
    private let full = [CGRect(x: 0, y: 0, width: 1800, height: 1169), CGRect(x: 1800, y: 0, width: 1920, height: 1080)]

    func testFilledWindowFillsTheMouseScreen() {
        XCTAssertEqual(WhatsAppFront.target(window: retina, mouse: CGPoint(x: 2500, y: 500), visible: visible, full: full), asus)
    }

    func testStaysPutWhenAlreadyOnTheMouseScreen() {
        XCTAssertNil(WhatsAppFront.target(window: CGRect(x: 100, y: 100, width: 800, height: 600),
                                          mouse: CGPoint(x: 1700, y: 900), visible: visible, full: full))
    }

    /// The menu bar is outside every visible frame, and 10 pt from the edge the
    /// neighbour's visible frame is the closer one.
    func testMouseInTheMenuBarPicksThatScreen() {
        XCTAssertEqual(WhatsAppFront.target(window: retina, mouse: CGPoint(x: 1810, y: 3), visible: visible, full: full), asus)
        XCTAssertNil(WhatsAppFront.target(window: retina, mouse: CGPoint(x: 1790, y: 3), visible: visible, full: full))
    }
}
