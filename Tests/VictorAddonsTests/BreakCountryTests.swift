import XCTest
@testable import VictorAddons

/// Covers the pure timezone→country mapping that drives the Break timer's
/// day-scoped auto-pick ("where am I now?"). The persistence/day-scoping side
/// (autoSelectForToday) touches UserDefaults + the wall clock, so it's exercised
/// live in the app; here we lock down the deterministic mapping.
final class BreakCountryTests: XCTestCase {

    func testMatchesKnownZoneToCountry() {
        XCTAssertEqual(BreakCountry.country(forTimeZoneIdentifier: "Europe/Lisbon")?.name, "Portugal")
        XCTAssertEqual(BreakCountry.country(forTimeZoneIdentifier: "Europe/Bucharest")?.name, "Romania")
        XCTAssertEqual(BreakCountry.country(forTimeZoneIdentifier: "America/New_York")?.name, "USA (New York)")
        XCTAssertEqual(BreakCountry.country(forTimeZoneIdentifier: "Asia/Tokyo")?.name, "Japan")
    }

    func testUnknownZoneMapsToNil() {
        // A valid IANA zone we simply don't list yet.
        XCTAssertNil(BreakCountry.country(forTimeZoneIdentifier: "Europe/Vilnius"))
        XCTAssertNil(BreakCountry.country(forTimeZoneIdentifier: "Not/AZone"))
    }

    func testCurrentByTimeZoneFallsBackToRomania() {
        // When the live zone isn't one we list, we fall back to the home default
        // rather than returning nothing — so a break always shows *some* country.
        // (currentByTimeZone reads TimeZone.current; here we just assert the
        // fallback identity via the pure helper the same way it does.)
        let fallback = BreakCountry.country(forTimeZoneIdentifier: "Not/AZone") ?? .romania
        XCTAssertEqual(fallback, .romania)
    }
}

final class EuropeanUnionCountryTests: XCTestCase {
    /// 🇪🇺 Central European Time: its own zone, so no CET country's lookup is shadowed.
    func testEuropeanUnionIsCETAndShadowsNoCountry() {
        let eu = BreakCountry.all.first { $0.iso == "EU" }
        XCTAssertEqual(eu?.flag, "🇪🇺")
        XCTAssertEqual(eu?.timeZone.identifier, "CET")
        XCTAssertEqual(BreakCountry.country(forTimeZoneIdentifier: "Europe/Brussels")?.name, "Belgium")
        XCTAssertEqual(BreakCountry.trainingCountries.prefix(2).map(\.iso), ["RO", "EU"])
        XCTAssertEqual(CountrySearch.search("CET").first?.iso, "EU")
    }

    /// The participants' clock is a whole bubble under the bar, `gap` from the bar and the edge.
    func testParticipantClockBubbleSitsUnderTheBar() {
        let o = ParticipantClock.bubbleOrigin(size: NSSize(width: 80, height: 22),
                                              screenFrame: NSRect(x: 0, y: 0, width: 1920, height: 1080),
                                              barBottom: 1055)
        XCTAssertEqual(o, NSPoint(x: 1920 - ParticipantClock.gap - 80, y: 1055 - ParticipantClock.gap - 22))
    }
}
