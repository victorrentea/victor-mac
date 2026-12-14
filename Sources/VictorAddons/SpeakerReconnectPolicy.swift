import Foundation

/// The decisions behind `SpeakerReconnect`, pure so they can be pinned by
/// `SpeakerReconnectPolicyTests` without a radio.
///
/// **Why it exists** (2026-10-01): Victor carries two JBL boxes so that one
/// dying is not the end of the sound. But only one of them was ever connected
/// to the Mac — the other one sat powered on, in standby, waiting for a source
/// that never came, and a JBL left without a source switches itself off after
/// ~20 minutes. So when the connected one died the spare was already gone too,
/// and the soundboard fell through to the laptop speakers. A spare only works
/// if the Mac holds it: connect every JBL box that is on, so `OutputRouter`
/// has a survivor to hand the output to (its "a ranked device vanished" rule)
/// and `victor-effects`' keep-alive has a device to keep awake.
///
/// **Why a page must never be blind** (2026-12-14): Victor's everyday setup
/// became box 1 on the Mac and box 2 linked to it by JBL's Auracast button,
/// both playing — box 2's battery read *through* box 1 by victor-effects. A
/// linked box takes no Classic connection, so every page to it ended in an HCI
/// page timeout, and each one held the Mac's 2.4 GHz radio for 15–25 s. Paged
/// every 3 min all day, that is what broke his 100-person Teams call.
///
/// **No spare any more** (Victor, same evening: *„scena cu backup nu-mi trebuie
/// … zero căutări cât o boxă e conectată"*): he never runs one box playing and
/// one in reserve, so while any box is connected nothing is paged at all — no
/// timer, no event, no exception. A box switched on standalone later is
/// connected by hand. Only the search right after the last box was lost stays.
enum SpeakerReconnectPolicy {
    /// How long after the last box went away the Mac keeps looking for one.
    /// Not forever: at home, with both boxes in a drawer, paging two absent
    /// speakers every 30 s all evening is radio time for nothing.
    static let graceAfterLoss: TimeInterval = 15 * 60
    /// Paging cadence per absent box while none is connected: the room just
    /// went silent, look hard (unchanged since 2026-10-01).
    static let whileUncovered: TimeInterval = 30

    /// A JBL **loudspeaker**, by its Bluetooth class of device: major Audio
    /// (0x04), minor Loudspeaker (0x05). The class is what keeps the
    /// "JBL TUNE500BT" headphones (minor 0x01, headset) off the list — the
    /// name alone would match them, and connecting a headset nobody is wearing
    /// would let `OutputRouter` hand it the room's sound.
    static func isSpeaker(name: String, major: UInt32, minor: UInt32) -> Bool {
        major == 0x04 && minor == 0x05 && OutputRouterPolicy.matches(name, "JBL")
    }

    /// Everything `decide` looks at, for one absent box.
    struct Situation: Equatable {
        /// A Zoom/Teams/Meet call holds the mic (`MeetingDetector`).
        var inCall = false
        /// The Mac is on the phone's hotspot: its Wi-Fi shares the radio.
        var onPhoneHotspot = false
        /// Some other known box is connected right now.
        var anyConnected = false
        /// The last time any box was, nil if never since launch.
        var lastSeenConnected: Date?
        /// The last page of this box, nil if never.
        var lastAttempt: Date?
    }

    enum Decision: Equatable {
        case page(String)
        case wait
        case veto(String)
    }

    /// Page this absent box now? In order:
    ///
    /// 1. **Never in a call or on the phone's hotspot**, whatever else holds.
    /// 2. **Never while any box is connected**: the room has sound, and box 2 is
    ///    either Auracast-linked to it (no Classic connection to take) or off.
    /// 3. **No box connected** (the room just went silent): every 30 s for
    ///    15 min after the last one was lost, never if none was connected
    ///    since launch — as before 2026-12-14.
    static func decide(_ s: Situation, now: Date) -> Decision {
        if s.inCall { return .veto("in a call") }
        if s.onPhoneHotspot { return .veto("on the phone's hotspot") }
        if s.anyConnected { return .veto("a box is connected") }
        guard let seen = s.lastSeenConnected, now.timeIntervalSince(seen) <= graceAfterLoss else {
            return .veto("no box connected in the last \(Int(graceAfterLoss / 60)) min")
        }
        guard let last = s.lastAttempt else { return .page("the last box was lost") }
        return now.timeIntervalSince(last) >= whileUncovered ? .page("the last box was lost") : .wait
    }

    /// Is the absent box the Auracast partner of the one connected box? Only for
    /// the tablet's chip (steady grey = linked), never for paging.
    /// victor-effects' half of `/ping` says so (`speaker2Linked`: box 1's
    /// JBL token 0x4F, measured 01 linked / 00 not on 2026-12-14), or a
    /// `speaker2ChargePct` level while only one box is connected — a second
    /// level then can only come through the link. Pure.
    static func partnerLinked(effectsPing: Data?, connectedCount: Int) -> Bool {
        guard connectedCount == 1, let data = effectsPing,
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        if (o["speaker2Linked"] as? Bool) == true { return true }
        return ((o["speaker2ChargePct"] as? NSNumber)?.intValue ?? -1) >= 0
    }

    /// `HOTSPOT_SSID=` from Victor Net's `~/.victor-net/config.env` (its owner;
    /// read, never written). Empty when absent. Pure.
    static func hotspotSSID(configEnv: String) -> String {
        for line in configEnv.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("HOTSPOT_SSID=") else { continue }
            var v = String(t.dropFirst("HOTSPOT_SSID=".count))
            if let hash = v.range(of: " #") { v = String(v[..<hash.lowerBound]) }
            return v.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        }
        return ""
    }

    static func onPhoneHotspot(ssid: String?, hotspotSSID: String) -> Bool {
        guard let ssid, !hotspotSSID.isEmpty else { return false }
        return ssid == hotspotSSID
    }
}
