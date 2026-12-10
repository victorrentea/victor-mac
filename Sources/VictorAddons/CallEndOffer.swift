import Cocoa

/// 📞 The rules of the "call ended — write the recap?" pill, pure.
///
/// Asked for on 2026-12-10 (Victor: *"când am avut un call de Zoom și l-am
/// închis, să-mi deschizi un dialog mic … dacă vreau să pornesc call summary"*,
/// and *"la fel și pentru call-urile de Teams"*). The signal is
/// `MeetingDetector`'s: a call app holding the microphone, then letting go.
enum CallEndOfferPolicy {
    /// How long the pill stays up untouched (paused while hovered), then it
    /// dismisses itself.
    static let visibleFor: TimeInterval = 10
    /// A call shorter than this is a mic test, a wrong join or a "can you hear
    /// me" that went nowhere: nothing to write up.
    static let minCall: TimeInterval = 2 * 60
    /// How long the mic must stay released before the call counts as over.
    /// Zoom and Teams let go of the mic for a tick when the input device
    /// changes mid-call (DJI plugged in, AirPods on); two 3 s ticks ride it out.
    static let settle: TimeInterval = 7

    /// The desktop Zoom and Teams apps (helpers included). Browsers are left
    /// out on purpose: Chrome holding the mic is also Meet, a recording site,
    /// a Walkie test — not reliably a call worth an email.
    static func callApp(_ bundle: String?) -> String? {
        guard let bundle else { return nil }
        if bundle.hasPrefix("us.zoom.xos") { return "us.zoom.xos" }
        if bundle.hasPrefix("com.microsoft.teams") { return "com.microsoft.teams" }
        return nil
    }

    static func appName(_ app: String) -> String {
        app.hasPrefix("us.zoom") ? "Zoom" : "Teams"
    }

    /// Whether a call that held the mic for `duration` deserves the offer.
    static func shouldOffer(app: String?, duration: TimeInterval) -> Bool {
        callApp(app) != nil && duration >= minCall
    }

    static func text(app: String) -> String {
        "\(appName(app)) call ended · write the recap?"
    }

    /// The installed app's own icon, for the pill (new Teams first, then classic).
    static func icon(app: String) -> NSImage? {
        let ids = app.hasPrefix("us.zoom") ? ["us.zoom.xos"] : ["com.microsoft.teams2", "com.microsoft.teams"]
        for id in ids {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return nil
    }
}

/// 📞 When a Zoom or Teams call ends, a small pill off the projected Retina
/// asks whether to write the recap: **Start** (top) opens a Terminal with an
/// interactive `claude` running `/victor-private:call-summary` in
/// `~/workspace/assistant` (client mails run from there, so what it learns
/// lands in that memory); **Dismiss** (below, filled by the countdown) goes by
/// itself after `visibleFor` seconds. A new call starting takes it down.
final class CallEndOffer {
    static let prompt = "/victor-private:call-summary"
    static let fontSize: CGFloat = 24

    private let screensProvider: () -> [NSScreen]
    private let now: () -> Date
    private var banner: BottomLeftBanner?
    /// When the current call first took the mic; survives a settle-window blip.
    private var callStart: Date?
    /// The Zoom/Teams app seen holding the mic during this call.
    private var seenApp: String?
    private var pending: DispatchWorkItem?
    private var lastEvent = "none yet"

    init(screensProvider: @escaping () -> [NSScreen] = { NSScreen.offRetinaScreens },
         now: @escaping () -> Date = Date.init) {
        self.screensProvider = screensProvider
        self.now = now
    }

    /// From `MeetingDetector.onMeetingChanged`, on the main thread. `app` is
    /// the Zoom/Teams bundle seen during the meeting, if any.
    func meetingChanged(active: Bool, app: String?) {
        if let a = CallEndOfferPolicy.callApp(app) { seenApp = a }
        if active {
            if pending != nil { overlayInfo("📞 call-end offer: mic back within the settle window — same call") }
            pending?.cancel()
            pending = nil
            if callStart == nil { callStart = now() }
            if banner != nil { takeDown(reason: "a new call started") }
            return
        }
        guard let start = callStart else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            let app = self.seenApp
            let duration = self.now().timeIntervalSince(start)
            self.callStart = nil
            self.seenApp = nil
            self.lastEvent = "call ended after \(Int(duration)) s, app \(app ?? "none")"
            guard CallEndOfferPolicy.shouldOffer(app: app, duration: duration), let app else {
                overlayInfo("📞 call-end offer: skipped (\(self.lastEvent))")
                return
            }
            self.offer(app: app)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + CallEndOfferPolicy.settle, execute: work)
    }

    func offer(app: String) {
        banner?.dismiss(animated: false)
        let text = CallEndOfferPolicy.text(app: app)
        overlayInfo("📞 call-end offer up: \(text)")
        let b = BottomLeftBanner(screensProvider: screensProvider, hoverable: true)
        banner = b
        b.icon = CallEndOfferPolicy.icon(app: app)
        // The corner is on the way to the Dock: only a click decides.
        b.clickOnly = true
        b.onHover = { [weak self] in self?.start() }
        b.onHoverCountdownExpired = { [weak self] in self?.takeDown(reason: "Dismiss / 10 s passed") }
        b.show(text: text,
               font: NSFont.boldSystemFont(ofSize: Self.fontSize),
               hoverCountdown: CallEndOfferPolicy.visibleFor,
               autoAction: .dismiss,
               clickAction: .start)
        StatusBannerSound.start?.play()
    }

    /// `Start`: the recap session, in its own Terminal window.
    func start() {
        guard let b = banner else { return }
        banner = nil
        b.dismissRisingFade()
        InteractiveClaude.launch(cwd: "\(NSHomeDirectory())/workspace/assistant",
                                 arguments: [Self.prompt], logTag: "📞 call-end offer")
    }

    func takeDown(reason: String) {
        guard let b = banner else { return }
        overlayInfo("📞 call-end offer down: \(reason)")
        banner = nil
        b.dismissSinking()
    }

    // MARK: - Test hooks

    func stateJSON() -> String {
        let q = CheckInAlarm.quote
        let start = callStart.map { "\(Int(now().timeIntervalSince($0)))" } ?? "null"
        return "{\"in_call_for_s\":\(start),\"seen_app\":\(seenApp.map(q) ?? "null"),"
            + "\"settling\":\(pending != nil),\"visible\":\(banner?.isVisible ?? false),"
            + "\"last_event\":\(q(lastEvent))}"
    }
}

/// Opens a NEW Terminal window with an interactive `claude` in `cwd`.
///
/// `env -u ANTHROPIC_API_KEY`: the key in the environment is a depleted API
/// account; Victor's subscription is the one that should pay. Nothing waits on
/// the window — it is his session.
///
/// Every argument is single-quoted for the shell, inside an AppleScript string,
/// so none may contain a quote of either kind or a backslash.
enum InteractiveClaude {
    static func launch(cwd: String, arguments: [String], logTag: String) {
        let bad = (arguments + [cwd]).first { $0.contains("'") || $0.contains("\"") || $0.contains("\\") }
        if let bad {
            overlayError("\(logTag): refusing to launch claude, unsafe argument \(bad)")
            return
        }
        let quoted = arguments.map { "'\($0)'" }.joined(separator: " ")
        let command = "cd '\(cwd)' && env -u ANTHROPIC_API_KEY claude \(quoted)"
        let osa = """
        tell application "Terminal"
            activate
            do script "\(command)"
        end tell
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", osa]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            overlayInfo("\(logTag): launched interactive claude in \(cwd)")
        } catch {
            overlayError("\(logTag): failed to open Terminal — \(error.localizedDescription)")
        }
    }
}
