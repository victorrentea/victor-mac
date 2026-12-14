import XCTest
@testable import VictorAddons

/// The rows are the ones `IOBluetoothDevice.pairedDevices()` returned on this
/// Mac on 2026-12-14, with both JBL boxes off: the Bose and the phone listed
/// twice, and the second box's LE twin `55-26-CF-C6-97-0B` (class 0).
final class SpeakerPresenceTests: XCTestCase {

    private func row(_ name: String, _ address: String, _ major: UInt32, _ minor: UInt32,
                     connected: Bool = false) -> SpeakerPresence.Paired {
        SpeakerPresence.Paired(name: name, address: address, major: major, minor: minor, connected: connected)
    }

    private func paired(marked: Bool = false, second: Bool = false) -> [SpeakerPresence.Paired] {
        [row("WH-1000XM3", "38-18-4c-af-00-9e", 4, 1),
         row("Victor Phone", "a8-ba-69-cf-8d-58", 0, 0, connected: true),
         row("Vic Bose", "ac-bf-71-f2-53-18", 4, 1),
         row("JBL", "e8-26-cf-c6-97-0b", 4, 5, connected: second),
         row("Victor's JBL Go 4", "e8-26-cf-c6-f3-69", 4, 5, connected: marked),
         row("Vic Bose", "ac-bf-71-f2-53-18", 4, 1),
         row("Victor's JB", "55-26-cf-c6-97-0b", 0, 0),
         row("JBL TUNE500BT", "11-22-33-44-55-66", 4, 1)]
    }

    func testTheTwoBoxesAreKnownAndNothingElse() {
        XCTAssertEqual(SpeakerPresence.boxes(paired()).map(\.address),
                       ["E8-26-CF-C6-97-0B", "E8-26-CF-C6-F3-69"])
    }

    func testBothOffBothMissing() {
        XCTAssertEqual(SpeakerPresence.missing(SpeakerPresence.boxes(paired())).map(\.name),
                       ["JBL", "Victor's JBL Go 4"])
    }

    func testTheOneThatIsConnectedIsNotMissing() {
        XCTAssertEqual(SpeakerPresence.missing(SpeakerPresence.boxes(paired(marked: true))).map(\.name), ["JBL"])
    }

    func testBothConnectedNothingMissing() {
        XCTAssertTrue(SpeakerPresence.missing(SpeakerPresence.boxes(paired(marked: true, second: true))).isEmpty)
    }

    /// The twin seen so far is class 0 and named "Victor's JB" (no "JBL"), so
    /// `isSpeaker` drops it; one that did look like a loudspeaker is still one box.
    func testAnLETwinWithTheSpeakerClassIsTheSameBox() {
        let rows = [row("JBL", "e8-26-cf-c6-97-0b", 4, 5),
                    row("JBL", "55:26:CF:C6:97:0B", 4, 5, connected: true)]
        let boxes = SpeakerPresence.boxes(rows)
        XCTAssertEqual(boxes.count, 1)
        XCTAssertEqual(boxes.first?.address, "E8-26-CF-C6-97-0B")
        XCTAssertEqual(boxes.first?.connected, true)
    }

    func testAddressesAreWrittenTheWayVictorEffectsWritesThem() {
        XCTAssertEqual(SpeakerPresence.normalized(" e8:26:cf:c6:f3:69"), "E8-26-CF-C6-F3-69")
        XCTAssertEqual(SpeakerPresence.identity("55-26-cf-c6-97-0b"), "CF-C6-97-0B")
    }

    func testTheMarkComesFromVictorEffectsConfig() {
        let json = Data(#"{"port":55124,"markedSpeakerMac": "E8:26:CF:C6:F3:69"}"#.utf8)
        XCTAssertEqual(SpeakerPresence.markedMac(configJSON: json), "E8-26-CF-C6-F3-69")
        XCTAssertEqual(SpeakerPresence.markedMac(configJSON: Data("{}".utf8)), "")
        XCTAssertEqual(SpeakerPresence.markedMac(configJSON: nil), "")
    }

    func testPingFieldNamesEachMissingBoxAndItsMark() {
        let missing = SpeakerPresence.missing(SpeakerPresence.boxes(paired()))
        let field = SpeakerPresence.pingField(missing: missing, markedMac: "E8-26-CF-C6-F3-69")
        XCTAssertTrue(field.hasPrefix(",\"speakersMissing\":["))
        let arr = try! JSONSerialization.jsonObject(with: Data(field.dropFirst(",\"speakersMissing\":".count).utf8))
            as! [[String: Any]]
        XCTAssertEqual(arr.map { $0["name"] as? String }, ["JBL", "Victor's JBL Go 4"])
        XCTAssertEqual(arr.map { $0["marked"] as? Bool }, [false, true])
        XCTAssertEqual(arr.map { $0["mac"] as? String }, ["E8-26-CF-C6-97-0B", "E8-26-CF-C6-F3-69"])
    }

    func testNothingMissingIsAnEmptyListNotAnAbsentKey() {
        XCTAssertEqual(SpeakerPresence.pingField(missing: [], markedMac: ""), ",\"speakersMissing\":[]")
    }

    /// Box 2 linked to box 1 by Auracast, its level not read: steady on the tablet.
    func testTheOneMissingAuracastPartnerIsSaidLinked() {
        let one = [SpeakerPresence.Box(name: "JBL#2", address: "E8-26-CF-C6-97-0B", connected: false)]
        XCTAssertTrue(SpeakerPresence.pingField(missing: one, markedMac: "", partnerLinked: true).contains("\"linked\":true"))
        XCTAssertTrue(SpeakerPresence.pingField(missing: one, markedMac: "").contains("\"linked\":false"))
        let two = one + [SpeakerPresence.Box(name: "JBL#1", address: "E8-26-CF-C6-F3-69", connected: false)]
        XCTAssertFalse(SpeakerPresence.pingField(missing: two, markedMac: "", partnerLinked: true).contains("\"linked\":true"))
    }

    func testNoMarkConfiguredMarksNobody() {
        let missing = [SpeakerPresence.Box(name: "JBL", address: "E8-26-CF-C6-97-0B", connected: false)]
        XCTAssertTrue(SpeakerPresence.pingField(missing: missing, markedMac: "").contains("\"marked\":false"))
    }

    /// The whole merged `/ping` still parses as one object with the fragment in it.
    func testTheFragmentSplicesIntoThePing() {
        let field = SpeakerPresence.pingField(
            missing: [SpeakerPresence.Box(name: "Victor's \"JBL\"", address: "E8-26-CF-C6-F3-69", connected: false)],
            markedMac: "E8-26-CF-C6-F3-69")
        let merged = EffectsProxy.mergedPing(effectsJSON: "{\"ok\":true,\"soundsHash\":\"x\"}", extras: field)
        let obj = try! JSONSerialization.jsonObject(with: Data(merged.utf8)) as! [String: Any]
        let arr = obj["speakersMissing"] as! [[String: Any]]
        XCTAssertEqual(arr.first?["name"] as? String, "Victor's \"JBL\"")
    }
}
