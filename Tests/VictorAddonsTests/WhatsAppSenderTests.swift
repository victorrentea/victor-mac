import XCTest
@testable import VictorAddons

final class WhatsAppSenderTests: XCTestCase {
    func testRoutes() {
        XCTAssertEqual(TabletHttpServer.route(forPath: "/whatsapp/send?phone=40720019564"), .whatsAppSend(phone: "40720019564"))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/whatsapp/send"), .unknown, "no number, no send")
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/whatsapp/ax"), .testWhatsAppAX)
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/whatsapp/later"), .testWhatsAppLater(at: nil))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/whatsapp/later?at=17:30"), .testWhatsAppLater(at: "17:30"))
    }

    /// A message sent under Victor's name is for this Mac alone to ask for: not the tablet
    /// on the LAN, not the relay from the internet.
    func testOnlyLoopbackMaySend() {
        for path in ["/whatsapp/send?phone=40720019564", "/test/whatsapp/ax", "/test/whatsapp/later?at=17:30",
                     "/test/whatsapp/press?id=x", "/test/whatsapp/cancel-voice"] {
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
        XCTAssertEqual(WhatsAppSender.normalise("\u{200E}\u{2068}+40 720 019 564\u{2069} (You)"), "+40 720 019 564 (You)")
    }

    // MARK: - ⏰ WhatsAppLaterButton

    /// A chat that is not a saved contact is titled by its number; a name is not a number.
    func testNumberInTitle() {
        XCTAssertEqual(WhatsAppLaterButton.digits(ofTitle: "\u{200E}+40 750 472 072"), "40750472072")
        XCTAssertNil(WhatsAppLaterButton.digits(ofTitle: "Rita"))
        XCTAssertNil(WhatsAppLaterButton.digits(ofTitle: "Bloc 91-95 scara 1"))
        XCTAssertNil(WhatsAppLaterButton.digits(ofTitle: "My notes (You)"))
    }

    /// The menu offers only times that are still ahead, earliest presets first.
    func testChoicesAreAllInTheFuture() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Bucharest")!
        let afternoon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 16, minute: 50))!
        let titles = WhatsAppLaterButton.choices(now: afternoon, calendar: calendar).map(\.title)
        XCTAssertEqual(titles, ["in 15 minutes", "in 1 hour", "today at 18:30", "today at 21:00", "tomorrow at 8:00", "tomorrow at 9:00"])
        for choice in WhatsAppLaterButton.choices(now: afternoon, calendar: calendar) { XCTAssertGreaterThan(choice.at, afternoon) }

        let night = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 23, minute: 30))!
        XCTAssertEqual(WhatsAppLaterButton.choices(now: night, calendar: calendar).map(\.title),
                       ["in 15 minutes", "in 1 hour", "tomorrow at 8:00", "tomorrow at 9:00"])
    }

    /// The ⏰ sits above Send, and moves left of WhatsApp's own "most recent message" button.
    /// Left of the 😊 (which starts at the text area's right end), on the text's bottom line,
    /// and below the box's top: nothing above it, where the last bubble's ✓✓ ticks are.
    func testSlotSitsLeftOfTheEmojiButtonInsideTheBox() {
        let window = CGRect(x: 0, y: 50, width: 1365, height: 1050), box = CGRect(x: 580.5, y: 1064, width: 699.5, height: 22)
        let slot = WhatsAppLaterButton.slot(for: .init(title: "x", text: "y", composer: box, window: window, scrollDown: nil))
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let ax = CGRect(x: slot.minX, y: primaryHeight - slot.maxY, width: slot.width, height: slot.height)
        XCTAssertLessThanOrEqual(ax.maxX, box.maxX - 2, "clear of the 😊")
        XCTAssertEqual(ax.midY, box.maxY - 12, accuracy: 0.5, "level with the 😊")
        XCTAssertGreaterThanOrEqual(ax.minY, box.minY - 2, "nothing above the box")
    }
}
