import Foundation

/// 🔊 Which of Victor's JBL boxes this Mac can see right now, and which it
/// cannot: the tablet's grey, blinking chip (`speakersMissing` in `/ping`,
/// 2026-12-14). Pure, pinned by `SpeakerPresenceTests`.
///
/// **Why it exists.** On 2026-12-14 the second box played all day linked to
/// the first through JBL's Auracast/party button, and a box in that mode takes
/// no Classic Bluetooth connection from the Mac: every page `SpeakerReconnect`
/// sent it ended in an HCI page timeout. Not connected means not read either,
/// so its charge chip simply was not on the tablet, and nothing said why.
/// Victor: *"arată-mi boxa lipsă cu gri, să înțeleg că nu e detectată"* — a
/// visible absence instead of a missing chip, and no invented level.
///
/// **Known** = one of the JBL loudspeakers paired with this Mac, by the same
/// rule the reconnect uses (`SpeakerReconnectPolicy.isSpeaker`: class of
/// device major 4 / minor 5 and "JBL" in the name). **Missing** = known and
/// not connected. Nothing here pages anything; the snapshot is what
/// `SpeakerReconnect` reads each 30 s, so a later rule about *paging* a box
/// can be built on the same picture.
enum SpeakerPresence {
    /// One row of `IOBluetoothDevice.pairedDevices()`, reduced to what decides.
    struct Paired: Equatable {
        let name: String
        let address: String
        let major: UInt32
        let minor: UInt32
        let connected: Bool
    }

    /// One physical box.
    struct Box: Equatable {
        let name: String
        /// CoreAudio-UID style, `E8-26-CF-C6-F3-69` — how victor-effects writes it.
        let address: String
        let connected: Bool
    }

    /// `e8-26-cf-c6-f3-69` / `E8:26:CF:C6:F3:69` → `E8-26-CF-C6-F3-69`.
    static func normalized(_ address: String) -> String {
        address.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ":", with: "-").uppercased()
    }

    /// The last four bytes, which a box's Bluetooth LE twin shares with its
    /// Classic entry: the second Go 4 is paired as `E8-26-CF-C6-97-0B` ("JBL",
    /// a loudspeaker) and again as `55-26-CF-C6-97-0B` ("Victor's JB", class 0).
    static func identity(_ address: String) -> String {
        normalized(address).split(separator: "-").suffix(4).joined(separator: "-")
    }

    /// The known boxes, one per physical speaker, sorted by address so the
    /// order on the wire never shuffles. IOBluetooth lists some devices twice
    /// (seen 2026-12-14: the Bose and the phone), and an LE twin that ever
    /// reported the loudspeaker class would be the same box again: both
    /// collapse on `identity`, connected if any row of it is. The LE twin seen
    /// so far is class 0, so `isSpeaker` already keeps it out.
    static func boxes(_ paired: [Paired]) -> [Box] {
        var byIdentity: [String: Box] = [:]
        var order: [String] = []
        for p in paired where SpeakerReconnectPolicy.isSpeaker(name: p.name, major: p.major, minor: p.minor) {
            let key = identity(p.address)
            if let seen = byIdentity[key] {
                byIdentity[key] = Box(name: seen.name, address: seen.address,
                                      connected: seen.connected || p.connected)
            } else {
                byIdentity[key] = Box(name: p.name, address: normalized(p.address), connected: p.connected)
                order.append(key)
            }
        }
        return order.compactMap { byIdentity[$0] }.sorted { $0.address < $1.address }
    }

    /// Known and not connected: on, but linked to the other box by Auracast
    /// (it pages out), switched off, or out of range — the Mac cannot tell
    /// those apart, and neither does the tablet's tooltip.
    static func missing(_ boxes: [Box]) -> [Box] { boxes.filter { !$0.connected } }

    /// The physical mark (🎗️) lives in victor-effects' config, where the
    /// present chips get theirs (`markedSpeakerMac`). Read, never written: one
    /// key, one owner. Empty when absent or unreadable.
    static func markedMac(configJSON: Data?) -> String {
        guard let data = configJSON,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let s = obj["markedSpeakerMac"] as? String else { return "" }
        return normalized(s)
    }

    /// The `/ping` fragment: `,"speakersMissing":[{"name":…,"mac":…,"marked":…,"linked":…}]`,
    /// always present once the first check ran (an empty array = every known
    /// box is connected). An older Mac sends no key at all, and the tablet
    /// reads that as "nothing missing" — never as a ghost chip. An older
    /// tablet ignores the key.
    /// `linked`: the box is the Auracast partner of the one connected box
    /// (`partnerLinked`, from victor-effects or the boxes' own party adverts) —
    /// on and playing, its level just not read: the tablet draws it steady.
    /// Only ever said of a single missing box: the partner of one box is one box.
    static func pingField(missing: [Box], markedMac: String, partnerLinked: Bool = false) -> String {
        let items = missing.map { box -> [String: Any] in
            ["name": box.name, "mac": box.address,
             "marked": !markedMac.isEmpty && box.address == markedMac,
             "linked": partnerLinked && missing.count == 1]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return "" }
        return ",\"speakersMissing\":\(json)"
    }
}
