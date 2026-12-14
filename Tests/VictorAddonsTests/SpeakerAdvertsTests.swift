import XCTest
@testable import VictorAddons

/// Adverts as measured on 2026-12-14 (both Go 4s on): Harman `57 00`, local
/// name "Victor's JB".
final class SpeakerAdvertsTests: XCTestCase {
    typealias P = SpeakerAdvertPolicy
    private let names = ["JBL", "Victor's JBL Go 4", "Victor's JB"]
    private let harman = Data([0x57, 0x00, 0xE4, 0x20, 0x01, 0xF4, 0x00, 0x00, 0xEE, 0x31, 0x09, 0xE1])
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testVictorsBoxIsOurs() {
        XCTAssertTrue(P.isOurs(manufacturer: harman, name: "Victor's JB", knownNames: names))
    }

    func testSomebodyElsesJBLIsNot() {
        XCTAssertFalse(P.isOurs(manufacturer: harman, name: "Maria's JBL", knownNames: names))
    }

    func testAnotherMakerWithTheNameIsNot() {
        XCTAssertFalse(P.isOurs(manufacturer: Data([0x4C, 0x00, 0x10]), name: "Victor's JB", knownNames: names))
        XCTAssertFalse(P.isOurs(manufacturer: nil, name: "Victor's JB", knownNames: names))
    }

    func testANewOrLongSilentAdvertiserAppears() {
        XCTAssertTrue(P.isAppearance(lastHeard: nil, now: t0))
        XCTAssertFalse(P.isAppearance(lastHeard: t0 - 30, now: t0))
        XCTAssertTrue(P.isAppearance(lastHeard: t0 - P.silenceForNew, now: t0))
    }

    /// After a pause in scanning (a call), the first window only takes stock.
    func testTheFirstWindowAfterAPauseIsABaseline() {
        XCTAssertTrue(P.isBaseline(lastWindowEnd: nil, now: t0))
        XCTAssertFalse(P.isBaseline(lastWindowEnd: t0 - 22, now: t0))
        XCTAssertTrue(P.isBaseline(lastWindowEnd: t0 - 600, now: t0))
    }

    /// A non-connectable advert = an Auracast party member, linked right now.
    func testAPartyAdvertSaysLinkedForAMinuteAndAHalf() {
        XCTAssertFalse(P.partyNow(lastPartyAt: nil, now: t0))
        XCTAssertTrue(P.partyNow(lastPartyAt: t0 - 40, now: t0))
        XCTAssertFalse(P.partyNow(lastPartyAt: t0 - P.partyFresh, now: t0))
    }
}
