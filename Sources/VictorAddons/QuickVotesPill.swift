import Cocoa

/// The room's quick answers, counted in people (Victor, 2026-12-11: *"when X or the green
/// check emojis come in from the participants, show a counter … the people, not how many
/// occurrences they might have repeated … and the same for ABCD … live on my screen on the
/// bottom, so I quickly see without opening the Interact what they voted"*).
///
/// The tallies are the daemon's (`quick_votes` over the overlay WebSocket, built by
/// training-assistant `daemon/emoji/yes_no_poll.py` + `abcd_poll.py`): ✅ and 👍 are yes, ❌
/// is no, one answer per person, the last one wins; A/B/C/D are the letters ticked (several
/// per person allowed). Each group forgets itself `resetsIn` seconds after its last answer.
struct QuickVotes: Equatable {
    var yes = 0, no = 0
    var yesNoResetsIn: TimeInterval = 0
    var abcd: [Int] = [0, 0, 0, 0]
    var abcdVoters = 0
    var abcdResetsIn: TimeInterval = 0

    static let letters = ["A", "B", "C", "D"]

    init(yes: Int = 0, no: Int = 0, yesNoResetsIn: TimeInterval = 0,
         abcd: [Int] = [0, 0, 0, 0], abcdVoters: Int = 0, abcdResetsIn: TimeInterval = 0) {
        self.yes = yes; self.no = no; self.yesNoResetsIn = yesNoResetsIn
        self.abcd = abcd; self.abcdVoters = abcdVoters; self.abcdResetsIn = abcdResetsIn
    }

    /// From the `quick_votes` message; missing fields read as zero.
    init(json: [String: Any]) {
        yes = json["yes"] as? Int ?? 0
        no = json["no"] as? Int ?? 0
        yesNoResetsIn = TimeInterval(json["yes_no_resets_in_s"] as? Int ?? 0)
        let counts = json["abcd"] as? [String: Any] ?? [:]
        abcd = Self.letters.map { counts[$0] as? Int ?? 0 }
        abcdVoters = json["abcd_voters"] as? Int ?? 0
        abcdResetsIn = TimeInterval(json["abcd_resets_in_s"] as? Int ?? 0)
    }

    var showsYesNo: Bool { yes + no > 0 }
    var showsAbcd: Bool { abcdVoters > 0 }

    /// The pill's line: the yes/no pair, then all four letters (a 0 is an answer too);
    /// empty when nobody answered either.
    var text: String {
        var groups: [String] = []
        if showsYesNo { groups.append("✅ \(yes)  ❌ \(no)") }
        if showsAbcd { groups.append(zip(Self.letters, abcd).map { "\($0) \($1)" }.joined(separator: "  ")) }
        return groups.joined(separator: "   ·   ")
    }
}

/// The tallies as one bottom-left pill, in the stack with the others (Victor, 2026-12-11:
/// *"better be an overlay in the left, like the others … you just update the value … with the
/// dismiss button that stays on the screen so that I can kick it out whenever it's irrelevant …
/// we don't need more such displays"*). It replaced a row of click-through bubbles at the
/// bottom centre of every screen the same day.
///
/// A count that moves re-shows it in place (same slot) and restarts the **Dismiss** countdown:
/// gone 15 s after the last answer, or at once on a click. Repeats of the same tally (the daemon
/// re-sends) change nothing, so a dismissed pill stays down until someone answers again.
final class QuickVotesPill {
    /// Seconds without a new answer before the pill leaves by itself (un-hovered time).
    static let idleFor: TimeInterval = 15

    private let screensProvider: () -> [NSScreen]
    private var banner: BottomLeftBanner?
    private var lastText = ""

    init(screensProvider: @escaping () -> [NSScreen]) {
        self.screensProvider = screensProvider
    }

    func update(_ v: QuickVotes) {
        let text = v.text
        guard text != lastText else { return }
        lastText = text
        guard !text.isEmpty else { dismiss(); return }
        let b = banner ?? makeBanner()
        b.show(text: text, hoverCountdown: Self.idleFor, autoAction: .dismiss)
    }

    func dismiss() {
        guard let b = banner else { return }
        banner = nil
        b.dismissSinking()
    }

    private func makeBanner() -> BottomLeftBanner {
        let b = BottomLeftBanner(screensProvider: screensProvider, hoverable: true)
        banner = b
        // Only a click acts: the corner is on the way to the Dock.
        b.clickOnly = true
        b.onHover = { [weak self] in self?.dismiss() }
        b.onHoverCountdownExpired = { [weak self] in self?.dismiss() }
        b.onEvicted = { [weak self, weak b] in if self?.banner === b { self?.banner = nil } }
        return b
    }
}
