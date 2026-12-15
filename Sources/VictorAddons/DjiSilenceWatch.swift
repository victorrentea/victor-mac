import Foundation
import UserNotifications

/// 🎤🔇 **A transmitter is linked, the DJI is the microphone, and nothing has
/// been heard on it for 5 minutes** → one macOS notification, *"DJI connected,
/// but no sound"*, that stays in Notification Center until the sound is back.
///
/// 2026-12-15, Victor: two transmitters paired to the receiver, the one still
/// in its case switched on, the one on his collar off. The receiver reported
/// a TX linked (so none of the red pills fired: not `linkLost`, not unplugged,
/// and a closed case is quiet but never bit-exact zeros, so not
/// `dead_input.py` either) and for about an hour nothing he said reached the
/// transcript or the dictation. *"Aș vrea să-mi arăți o notificare macOS …
/// persistentă. O dată, la începutul intervalului … DJI connected, but no
/// sound. Dacă e o liniște mai mult de cinci minute de vorbă."*
///
/// **"Heard" is whisper's own speech gate** — the `VICTOR_VOICE:Victor` pulse
/// (`_report_voice`, the same per-device threshold that decides what is
/// transcribed), so the app keeps one definition of silence. Only the mic
/// channel counts: the room coming back from Zoom says nothing about the DJI.
///
/// **Watched only while all three hold** — the gate says `linked`, whisper runs,
/// and its mic channel is the DJI (`🎤`). Each time they all start holding the
/// clock starts over: a silence before the DJI was the mic, or while whisper
/// was off, proves nothing. Whisper runs on battery too (record/listen), so the
/// watch does; with recording switched off from the menu nothing meters the
/// mic and it stays quiet.
///
/// **Once per silent run**: the next notification needs a voice in between (or
/// the conditions dropping and coming back). The voice coming back removes the
/// delivered one — like the red pills, a warning that is no longer true leaves.
/// No Walkie Talkie alarm: Victor asked for one, then took it back (*"o să văd
/// că nu curge nimic"*).
final class DjiSilenceWatch {
    static let silenceLimit: TimeInterval = 5 * 60
    static let micChannel = "Victor"
    static let djiGlyph = "🎤"
    static let notificationId = "dji-silence"
    static let title = "DJI connected, but no sound"

    static func body(since: Date) -> String {
        "Nothing heard on the DJI since \(MicDeadAlarm.hhmm(since)) — is the TX on you, or still in its case?"
    }

    private let now: () -> Date
    private let post: (Date) -> Void
    private let withdraw: () -> Void

    private var linked = false
    private var whisperRunning = false
    private var sourceIsDji = false
    /// Start of the current silent run: the last voice, or the moment the
    /// conditions began to hold, whichever is later. Nil while not watched.
    private(set) var quietSince: Date?
    private(set) var isNotified = false

    init(now: @escaping () -> Date = Date.init,
         post: @escaping (Date) -> Void = DjiSilenceWatch.postNotification,
         withdraw: @escaping () -> Void = DjiSilenceWatch.withdrawNotification) {
        self.now = now
        self.post = post
        self.withdraw = withdraw
    }

    var isWatching: Bool { linked && whisperRunning && sourceIsDji }

    func gateChanged(_ state: DjiSourceGate.State) { set(\.linked, state == .linked) }
    func whisperRunningChanged(_ running: Bool) { set(\.whisperRunning, running) }
    func sourceChanged(_ glyph: String) { set(\.sourceIsDji, glyph == Self.djiGlyph) }

    /// Every `VICTOR_VOICE:<label>` pulse.
    func voice(_ label: String) {
        guard label == Self.micChannel, isWatching else { return }
        quietSince = now()
        if isNotified {
            isNotified = false
            overlayInfo("🎤🔇 DJI heard again — taking the no-sound notification down")
            withdraw()
        }
    }

    /// Called every few seconds; fires once a run passes the limit.
    func tick() {
        guard isWatching, !isNotified, let since = quietSince,
              now().timeIntervalSince(since) >= Self.silenceLimit else { return }
        isNotified = true
        overlayError("🎤🔇 DJI linked and the mic, but nothing heard since \(MicDeadAlarm.hhmm(since))")
        post(since)
    }

    private func set(_ key: ReferenceWritableKeyPath<DjiSilenceWatch, Bool>, _ value: Bool) {
        let was = isWatching
        self[keyPath: key] = value
        if isWatching && !was {
            quietSince = now()
        } else if !isWatching && was {
            quietSince = nil
            // A notification already up stays: whatever stopped the watch
            // (unplugged, whisper restarting) has not proved the sound is back.
            // It only re-arms the next run.
            isNotified = false
        }
    }

    func stateJSON() -> String {
        let since = quietSince.map { String(Int($0.timeIntervalSince1970)) } ?? "null"
        return "{\"watching\":\(isWatching),\"linked\":\(linked),\"whisper\":\(whisperRunning)," +
            "\"dji_source\":\(sourceIsDji),\"quiet_since\":\(since),\"notified\":\(isNotified)}"
    }

    /// Persistent as far as the API allows: no auto-removal, time-sensitive,
    /// a sound. Whether the banner stays on screen is the app's *Persistent*
    /// alert style in System Settings › Notifications › Victor Mac.
    static func postNotification(since: Date) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body(since: since)
        content.sound = .default
        content.userInfo = ["purpose": notificationId]
        if #available(macOS 12.0, *) { content.interruptionLevel = .timeSensitive }
        let req = UNNotificationRequest(identifier: notificationId, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { err in
            if let err { overlayInfo("DJI no-sound notification error: \(err)") }
        }
    }

    static func withdrawNotification() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [notificationId])
        center.removePendingNotificationRequests(withIdentifiers: [notificationId])
    }
}
