import CoreBluetooth
import Foundation

/// 🔊📡 Hears Victor's JBL boxes **advertise** over Bluetooth LE — passively: a
/// scan, never a connection, never a pairing (2026-12-14). It is the cheap
/// trigger `SpeakerReconnectPolicy.decide` pages on while another box is
/// connected, instead of the 3-min timer that broke a Teams call.
///
/// Measured on 2026-12-14 with both Go 4s: every box that is on advertises
/// (Harman company id `0x0057`, service data `FDDF`, local name "Victor's JB" —
/// its name cut to 11 characters), linked or not, connected or not; an
/// Auracast party member's advert is non-connectable, a standalone box's is
/// connectable; a box switched off goes silent within seconds. The advert
/// carries no MAC and its CoreBluetooth identifier is not the Classic one, so
/// this cannot say *which* box appeared — only that one did. That is enough:
/// the policy pages the absent box once, and `partnerLinked` already keeps a
/// linked partner out.
///
/// The scan runs only in short windows `SpeakerReconnect` asks for (never in a
/// call or on the phone hotspot), on its own queue.
final class SpeakerAdverts: NSObject, CBCentralManagerDelegate {
    private let queue = DispatchQueue(label: "ro.victorrentea.macos-addons.speaker-adverts", qos: .utility)
    private var central: CBCentralManager?
    private var pendingWindow: TimeInterval?
    private var names: [String] = []

    // Touched only on `queue`.
    private var lastHeard: [UUID: Date] = [:]
    private var lastAppearance: Date?
    private var lastParty: Date?
    private var lastWindowEnd: Date?
    /// The current window only records who is there: the first one, and any
    /// after a pause in scanning (a call, no box missing) long enough for
    /// every advertiser to look new. A box already on is the policy's
    /// once-per-change page, not an appearance.
    private var baseline = true

    /// Scan for `seconds`, matching adverts whose name starts like one of
    /// `knownNames` (the paired JBL entries, LE twin included).
    func scan(seconds: TimeInterval, knownNames: [String]) {
        queue.async { [self] in
            names = knownNames
            guard let c = central else {
                pendingWindow = seconds
                central = CBCentralManager(delegate: self, queue: queue)
                return
            }
            startWindow(c, seconds)
        }
    }

    /// When an advert last appeared (a box heard for the first time, or again
    /// after `SpeakerAdvertPolicy.silenceForNew` of silence); nil if never.
    var lastAppearanceAt: Date? { queue.sync { lastAppearance } }

    /// When one of Victor's boxes was last heard advertising as an **Auracast
    /// party member** (a non-connectable advert; a standalone box's is
    /// connectable — measured 2026-12-14). Independent of victor-effects,
    /// which cannot always read the connected box (its GATT goes missing over
    /// the Classic link until a re-link).
    var lastPartyAt: Date? { queue.sync { lastParty } }

    private func startWindow(_ c: CBCentralManager, _ seconds: TimeInterval) {
        guard c.state == .poweredOn, !c.isScanning else { return }
        baseline = SpeakerAdvertPolicy.isBaseline(lastWindowEnd: lastWindowEnd, now: Date())
        c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            c.stopScan()
            self?.lastWindowEnd = Date()
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn, let w = pendingWindow {
            pendingWindow = nil
            startWindow(c, w)
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi: NSNumber) {
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        guard SpeakerAdvertPolicy.isOurs(manufacturer: ad[CBAdvertisementDataManufacturerDataKey] as? Data,
                                         name: name, knownNames: names) else { return }
        let now = Date()
        if (ad[CBAdvertisementDataIsConnectable] as? Bool) == false { lastParty = now }
        if !baseline, SpeakerAdvertPolicy.isAppearance(lastHeard: lastHeard[p.identifier], now: now) {
            lastAppearance = now
            overlayInfo("🔊📡 JBL advert appeared: '\(name)' \(p.identifier.uuidString.prefix(8))"
                + ((ad[CBAdvertisementDataIsConnectable] as? Bool) == false ? " (Auracast party)" : " (standalone)"))
        }
        lastHeard[p.identifier] = now
    }
}

/// The pure half of `SpeakerAdverts`, pinned by `SpeakerAdvertsTests`.
enum SpeakerAdvertPolicy {
    /// Harman International's Bluetooth company id (`57 00` little-endian).
    static let harmanCompanyId: UInt16 = 0x0057
    /// An advertiser not heard for this long counts as new when it is heard
    /// again: the box was switched off and on. Longer than the scan cadence.
    static let silenceForNew: TimeInterval = 120

    /// A Harman advert whose name begins like a paired JBL's ("Victor's JB" is
    /// "Victor's JBL Go 4" cut short): somebody else's JBL at a venue is not.
    static func isOurs(manufacturer: Data?, name: String, knownNames: [String]) -> Bool {
        guard let m = manufacturer, m.count >= 2,
              UInt16(m[m.startIndex]) | UInt16(m[m.startIndex + 1]) << 8 == harmanCompanyId,
              name.count >= 3 else { return false }
        return knownNames.contains { $0 == name || ($0.hasPrefix(name) && name.count >= 6) }
    }

    /// A party advert this recent means the boxes are linked right now: longer
    /// than two scan cadences, shorter than a box being switched off and on.
    static let partyFresh: TimeInterval = 100

    static func partyNow(lastPartyAt: Date?, now: Date) -> Bool {
        guard let at = lastPartyAt else { return false }
        return now.timeIntervalSince(at) < partyFresh
    }

    static func isBaseline(lastWindowEnd: Date?, now: Date) -> Bool {
        guard let end = lastWindowEnd else { return true }
        return now.timeIntervalSince(end) >= silenceForNew
    }

    static func isAppearance(lastHeard: Date?, now: Date) -> Bool {
        guard let last = lastHeard else { return true }
        return now.timeIntervalSince(last) >= silenceForNew
    }
}
