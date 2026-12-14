import CoreWLAN
import Foundation
import IOBluetooth

/// **Keeps every JBL box that is switched on connected to the Mac**, so the
/// second one is a real spare and not a speaker quietly timing itself out in
/// standby — **without ever paging blind** (2026-12-14). The reasoning and the
/// rules are in `SpeakerReconnectPolicy.decide`.
///
/// A 30 s check reads the paired-device list (no radio — just IOBluetooth's
/// cached state), publishes which known boxes are missing (`SpeakerPresence`,
/// the tablet's grey chip) and pages the ones the policy says to. A page is
/// `openConnection()`, the same call `blueutil --connect` makes: on a box that
/// is on and standalone it brings up the link and macOS adds the A2DP output on
/// its own; on a box that is off, or linked to the other one by Auracast, it
/// fails after an HCI page timeout that holds the 2.4 GHz radio for 15–25 s —
/// the reason every page is now logged with its outcome.
///
/// IOBluetooth work runs on its own `RunLoopThread` (see there for why), and
/// the synchronous page blocks only that thread.
final class SpeakerReconnect {
    private static let checkEvery: TimeInterval = 30
    /// The advert scan window run by a check that may need it.
    private static let scanSeconds: TimeInterval = 8

    private let bt = RunLoopThread(name: "ro.victorrentea.macos-addons.speaker-reconnect")
    private var timer: DispatchSourceTimer?
    private let adverts = SpeakerAdverts()

    // Touched only on `bt`.
    private var lastSeenConnected: Date?
    private var lastAttempt: [String: Date] = [:]
    private var lastConnected: Set<String>?
    private var connectedSetChangedAt: Date?
    private var inCall = false
    /// victor-effects' last word on an Auracast partner, and when it last
    /// went from linked to not: a link broken by hand is an event to page on.
    private var lastPartnerLinked = false
    private var linkBrokeAt: Date?
    /// The last decision logged per box, so a state held for hours logs once.
    private var lastLoggedDecision: [String: String] = [:]

    /// 🔊 The last check's picture of the known boxes (`SpeakerPresence`),
    /// nil until the first one ran. Written on `bt`, read by `/ping` on main.
    private let presenceLock = NSLock()
    private var presence: (missing: [SpeakerPresence.Box], markedMac: String)?
    private var presenceLinked = false

    private static let effectsConfig = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".victor-effects/config.json")
    private static let victorNetConfig = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".victor-net/config.env")

    /// `,"speakersMissing":[…]` for the tablet's grey chips; "" before the first check.
    var missingPingField: String {
        presenceLock.lock(); defer { presenceLock.unlock() }
        guard let p = presence else { return "" }
        return SpeakerPresence.pingField(missing: p.missing, markedMac: p.markedMac, partnerLinked: presenceLinked)
    }

    /// `MeetingDetector`'s edge: no page at all while a call holds the mic.
    func setInCall(_ active: Bool) {
        bt.async { [weak self] in self?.inCall = active }
    }

    func start() {
        bt.start()
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now() + 5, repeating: Self.checkEvery, leeway: .seconds(5))
        t.setEventHandler { [weak self] in self?.bt.async { self?.check() } }
        timer = t
        t.resume()
        overlayInfo("🔊 Speaker reconnect armed (checked every \(Int(Self.checkEvery))s; while a box plays, an absent one is paged only on an event, never in a call or on the hotspot)")
    }

    private func check() {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let speakers = paired.filter {
            SpeakerReconnectPolicy.isSpeaker(name: $0.name ?? "", major: $0.deviceClassMajor,
                                             minor: $0.deviceClassMinor)
        }
        let connected = speakers.filter { $0.isConnected() }
        let now = Date()
        if !connected.isEmpty { lastSeenConnected = now }
        publishPresence(paired)

        let names = Set(connected.compactMap(\.name))
        if names != lastConnected {
            let lost = (lastConnected ?? []).subtracting(names)
            if !lost.isEmpty {
                overlayInfo("🔇 JBL box gone: \(lost.sorted().joined(separator: ", "))"
                    + (names.isEmpty
                        ? " — none left, looking for one every \(Int(SpeakerReconnectPolicy.whileUncovered))s for \(Int(SpeakerReconnectPolicy.graceAfterLoss / 60)) min"
                        : " — still on \(names.sorted().joined(separator: ", "))"))
                // The search after a loss starts now, not at the next slot.
                if names.isEmpty { lastAttempt = [:] }
            }
            lastConnected = names
            connectedSetChangedAt = now
        }

        let absent = speakers.filter { !$0.isConnected() }
        // In a call or on the hotspot the last word on the link stands; with
        // no box connected there is no partner to speak of.
        if absent.isEmpty || connected.isEmpty {
            presenceLock.lock(); presenceLinked = false; presenceLock.unlock()
            lastPartnerLinked = false
        }
        guard !absent.isEmpty else { return }

        var base = SpeakerReconnectPolicy.Situation()
        base.inCall = inCall
        base.onPhoneHotspot = onPhoneHotspot()
        base.anyConnected = !connected.isEmpty
        base.lastSeenConnected = lastSeenConnected
        base.connectedSetChangedAt = connectedSetChangedAt
        if base.anyConnected && !base.inCall && !base.onPhoneHotspot {
            // Two witnesses: victor-effects (through the connected box's GATT,
            // which it cannot always reach) and the boxes' own adverts.
            let byEffects = SpeakerReconnectPolicy.partnerLinked(
                effectsPing: EffectsProxy.fetch("/ping", timeout: 1), connectedCount: connected.count)
            let byAdvert = connected.count == 1
                && SpeakerAdvertPolicy.partyNow(lastPartyAt: adverts.lastPartyAt, now: now)
            base.partnerLinked = byEffects || byAdvert
            if lastPartnerLinked && !base.partnerLinked { linkBrokeAt = now }
            lastPartnerLinked = base.partnerLinked
            presenceLock.lock(); presenceLinked = base.partnerLinked; presenceLock.unlock()
            // Scanning goes on while linked: the party adverts are what keep
            // saying so, and what stop saying so when the link breaks.
            adverts.scan(seconds: Self.scanSeconds,
                         knownNames: paired.compactMap(\.name).filter { $0.localizedCaseInsensitiveContains("JB") })
        }
        let eventAt = [adverts.lastAppearanceAt, linkBrokeAt].compactMap { $0 }.max()

        for speaker in absent {
            let address = speaker.addressString ?? ""
            let label = speaker.name ?? address
            var s = base
            s.lastAttempt = lastAttempt[address]
            s.advertAppeared = eventAt.map { at in s.lastAttempt.map { at > $0 } ?? true } ?? false
            let decision = SpeakerReconnectPolicy.decide(s, now: now)
            guard case .page(let why) = decision else {
                if case .veto(let why) = decision, lastLoggedDecision[address] != why {
                    lastLoggedDecision[address] = why
                    overlayInfo("🔊 not paging '\(label)': \(why)")
                }
                continue
            }
            lastLoggedDecision[address] = nil
            lastAttempt[address] = now
            let started = Date()
            let status = speaker.openConnection()
            let took = String(format: "%.1f", Date().timeIntervalSince(started))
            if status == kIOReturnSuccess {
                overlayInfo("🔊 paged '\(label)' (\(why)) — connected in \(took)s")
                // The room has sound again: the other absent boxes are now
                // "covered" and wait for the settle, instead of being paged
                // in this same pass (seen 2026-12-14 22:08: box 2 connected,
                // then box 1, switched off, was paged for nothing).
                base.anyConnected = true
                base.connectedSetChangedAt = Date()
            } else if base.anyConnected {
                overlayInfo("🔊 paged '\(label)' (\(why)) — no answer (status \(status), \(took)s); next page only when a JBL advert appears")
            }
            // A failed page while searching after a loss stays quiet: at 30 s
            // that would be a line per box per half-minute.
        }
    }

    /// The Mac is on Victor's phone hotspot (Victor Net's `HOTSPOT_SSID`).
    private func onPhoneHotspot() -> Bool {
        let env = (try? String(contentsOf: Self.victorNetConfig, encoding: .utf8)) ?? ""
        return SpeakerReconnectPolicy.onPhoneHotspot(
            ssid: CWWiFiClient.shared().interface()?.ssid(),
            hotspotSSID: SpeakerReconnectPolicy.hotspotSSID(configEnv: env))
    }

    private func publishPresence(_ paired: [IOBluetoothDevice]) {
        let boxes = SpeakerPresence.boxes(paired.map {
            SpeakerPresence.Paired(name: $0.name ?? "", address: $0.addressString ?? "",
                                   major: $0.deviceClassMajor, minor: $0.deviceClassMinor,
                                   connected: $0.isConnected())
        })
        let missing = SpeakerPresence.missing(boxes)
        let marked = SpeakerPresence.markedMac(configJSON: try? Data(contentsOf: Self.effectsConfig))
        presenceLock.lock()
        let changed = presence.map { $0.missing != missing } ?? true
        presence = (missing, marked)
        presenceLock.unlock()
        if changed {
            overlayInfo("🔊 JBL boxes not connected: "
                + (missing.isEmpty ? "none" : missing.map { "\($0.name) \($0.address)" }.joined(separator: ", ")))
        }
    }
}
