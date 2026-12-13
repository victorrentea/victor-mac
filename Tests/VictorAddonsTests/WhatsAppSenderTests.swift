import XCTest
@testable import VictorAddons

final class WhatsAppSenderTests: XCTestCase {
    func testRoutes() {
        XCTAssertEqual(TabletHttpServer.route(forPath: "/whatsapp/send?phone=40720019564"), .whatsAppSend(phone: "40720019564"))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/whatsapp/send"), .unknown, "no number, no send")
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/whatsapp/ax"), .testWhatsAppAX)
    }

    /// A message sent under Victor's name is for this Mac alone to ask for: not the tablet
    /// on the LAN, not the relay from the internet.
    func testOnlyLoopbackMaySend() {
        for path in ["/whatsapp/send?phone=40720019564", "/test/whatsapp/ax"] {
            XCTAssertFalse(HttpAccessPolicy.tabletMayCall(path), path)
            XCTAssertFalse(HttpAccessPolicy.relayMayCall(path), path)
            XCTAssertEqual(HttpAccessPolicy.decide(path: path, local: false, tokenValid: true, armed: true), .routeRefused, path)
        }
    }

    /// The text typed and the text WhatsApp shows differ in direction marks and line
    /// breaks; the comparison that decides "is this my draft / my bubble" ignores both.
    func testNormaliseIgnoresDirectionMarksAndReflow() {
        XCTAssertEqual(WhatsAppSender.normalise("\u{200E}My notes (You)"), "My notes (You)")
        XCTAssertEqual(WhatsAppSender.normalise("Bună ziua!\n\nAm un  laptop "), "Bună ziua! Am un laptop")
    }
}
