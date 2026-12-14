import XCTest
@testable import VictorAddons

/// Class-of-device values are the ones IOBluetooth reports for this Mac's
/// paired devices: both JBL boxes are major 4 / minor 5, the JBL TUNE500BT
/// headphones and the Bose are major 4 / minor 1.
///
/// The paging rules (2026-12-14): never while a box is connected (box 2 is
/// Auracast-linked to it or off; Victor never runs a spare), never in a call
/// or on the phone hotspot; only the 15-min search after the last box is lost.
final class SpeakerReconnectPolicyTests: XCTestCase {
    typealias P = SpeakerReconnectPolicy

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func covered(lastAttemptAgo: TimeInterval? = nil) -> P.Situation {
        var s = P.Situation()
        s.anyConnected = true
        s.lastSeenConnected = t0
        s.lastAttempt = lastAttemptAgo.map { t0 - $0 }
        return s
    }

    private func isPage(_ d: P.Decision) -> Bool { if case .page = d { return true }; return false }

    func testBothJBLBoxesAreSpeakers() {
        XCTAssertTrue(P.isSpeaker(name: "Victor's JBL Go 4", major: 4, minor: 5))
        XCTAssertTrue(P.isSpeaker(name: "JBL", major: 4, minor: 5))
    }

    func testJBLHeadphonesAreNot() {
        XCTAssertFalse(P.isSpeaker(name: "JBL TUNE500BT", major: 4, minor: 1))
    }

    func testAnotherBrandOfSpeakerIsNot() {
        XCTAssertFalse(P.isSpeaker(name: "Sony SRS", major: 4, minor: 5))
    }

    // MARK: 1./2. A box connected — nothing is ever paged (Victor never runs a spare)

    /// Today's bug was a page every 3 min to a box Auracast-linked to the
    /// connected one. Now nothing at all while a box is connected, at any age.
    func testNeverPagesWhileABoxIsConnected() {
        for ago: TimeInterval? in [nil, 30, 180, 600, 3600, 6 * 3600] {
            XCTAssertEqual(P.decide(covered(lastAttemptAgo: ago), now: t0), .veto("a box is connected"), "\(String(describing: ago))")
        }
    }

    // MARK: Vetoes above everything

    func testNeverInACall() {
        var s = covered(); s.inCall = true
        XCTAssertEqual(P.decide(s, now: t0), .veto("in a call"))
        var u = P.Situation(); u.inCall = true; u.lastSeenConnected = t0
        XCTAssertEqual(P.decide(u, now: t0), .veto("in a call"))
    }

    func testNeverOnThePhoneHotspot() {
        var s = covered(); s.onPhoneHotspot = true
        XCTAssertEqual(P.decide(s, now: t0), .veto("on the phone's hotspot"))
    }

    /// State 5: the boxes just switched off, a coaching call on the phone
    /// hotspot — the 15-min search after a loss pages nothing either.
    func testTheSearchAfterALossStopsForACallOrTheHotspot() {
        var s = P.Situation(); s.lastSeenConnected = t0
        s.onPhoneHotspot = true
        XCTAssertEqual(P.decide(s, now: t0 + 30), .veto("on the phone's hotspot"))
        s.onPhoneHotspot = false; s.inCall = true
        XCTAssertEqual(P.decide(s, now: t0 + 30), .veto("in a call"))
    }

    // MARK: 3./4. No box connected — the search after a loss, as before

    func testNeverHuntsForSpeakersNotUsedSinceLaunch() {
        XCTAssertFalse(isPage(P.decide(P.Situation(), now: t0)))
    }

    func testLooksHardRightAfterTheLastBoxDied() {
        var s = P.Situation(); s.lastSeenConnected = t0
        XCTAssertTrue(isPage(P.decide(s, now: t0)))
        s.lastAttempt = t0
        XCTAssertEqual(P.decide(s, now: t0 + 10), .wait)
        XCTAssertTrue(isPage(P.decide(s, now: t0 + 30)))
    }

    func testGivesUpFifteenMinutesAfterTheLastBoxDied() {
        var s = P.Situation(); s.lastSeenConnected = t0
        XCTAssertTrue(isPage(P.decide(s, now: t0 + 15 * 60)))
        XCTAssertFalse(isPage(P.decide(s, now: t0 + 15 * 60 + 1)))
    }

    // MARK: Inputs

    func testPartnerLinkedFromVictorEffectsPing() {
        let linked = Data(#"{"speakerChargePct":75,"speaker2ChargePct":-1,"speaker2Linked":true}"#.utf8)
        let readThroughLink = Data(#"{"speakerChargePct":75,"speaker2ChargePct":75}"#.utf8)
        let alone = Data(#"{"speakerChargePct":75,"speaker2ChargePct":-1,"speaker2Linked":false}"#.utf8)
        XCTAssertTrue(P.partnerLinked(effectsPing: linked, connectedCount: 1))
        XCTAssertTrue(P.partnerLinked(effectsPing: readThroughLink, connectedCount: 1))
        XCTAssertFalse(P.partnerLinked(effectsPing: alone, connectedCount: 1))
        XCTAssertFalse(P.partnerLinked(effectsPing: nil, connectedCount: 1), "effects down")
        XCTAssertFalse(P.partnerLinked(effectsPing: readThroughLink, connectedCount: 2), "two connected: the second level is the other box")
    }

    func testHotspotSSIDFromVictorNetConfig() {
        let env = "# comment\nRELAY_URL=https://x\nHOTSPOT_SSID=\"Victor S24\" # the phone\n"
        XCTAssertEqual(P.hotspotSSID(configEnv: env), "Victor S24")
        XCTAssertEqual(P.hotspotSSID(configEnv: "RELAY_URL=x"), "")
        XCTAssertTrue(P.onPhoneHotspot(ssid: "Victor S24", hotspotSSID: "Victor S24"))
        XCTAssertFalse(P.onPhoneHotspot(ssid: "Hotel", hotspotSSID: "Victor S24"))
        XCTAssertFalse(P.onPhoneHotspot(ssid: nil, hotspotSSID: "Victor S24"))
        XCTAssertFalse(P.onPhoneHotspot(ssid: "x", hotspotSSID: ""))
    }
}
