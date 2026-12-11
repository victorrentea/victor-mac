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

    /// The keys of the daemon's `abcd` dict.
    static let letters = ["A", "B", "C", "D"]
    /// What the pill shows for them: the same regional-indicator letters the participants tap
    /// in Interact (🇦 🇧 🇨 🇩, a letter in a rounded box — Victor, 2026-12-11: *"the exact same
    /// emojis … not A the letter, but that cornered box"*). Two of them side by side would fuse
    /// into a flag (🇨🇩), which `text` never does: a count always sits between them.
    static let glyphs = ["🇦", "🇧", "🇨", "🇩"]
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

    /// The pill's line: "🗳️ Vote:  ✅7 · 🇦3 · ❌2 · 🇨1" — only what someone picked
    /// (Victor, 2026-12-11: *"you only display the X in case someone votes for X … same for the
    /// options"*), emoji then count with nothing between, so it reads at a glance, and the most
    /// voted first (*"mereu prima opțiune să fie cea care are cel mai multe voturi"*); a tie
    /// keeps ✅ ❌ 🇦 🇧 🇨 🇩 order. Empty when nobody answered anything. A person who ticked
    /// several letters counts once under each of them (the daemon keeps one set per person).
    var text: String {
        let all = [("✅", yes), ("❌", no)] + Array(zip(Self.glyphs, abcd))
        let picked = all.enumerated()
            .filter { $0.element.1 > 0 }
            .sorted { ($0.element.1, -$0.offset) > ($1.element.1, -$1.offset) }
            .map { "\($0.element.0)\($0.element.1)" }
        return picked.isEmpty ? "" : "🗳️ Vote:  " + picked.joined(separator: " · ")
    }
}

/// The tallies as one bottom-left pill, in the stack with the others (Victor, 2026-12-11:
/// *"better be an overlay in the left, like the others … you just update the value … with the
/// dismiss button that stays on the screen so that I can kick it out whenever it's irrelevant …
/// we don't need more such displays"*). It replaced a row of click-through bubbles at the
/// bottom centre of every screen the same day.
///
/// A count that moves re-shows it in place (same slot). It never leaves by itself — only its
/// **Dismiss** button sends it away (Victor, 2026-12-11: *"the dismiss stays persistent … it never
/// gets off screen, I need to cancel that myself"*). Repeats of the same tally (the daemon
/// re-sends) change nothing, so a dismissed pill stays down until someone answers again.
final class QuickVotesPill {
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
        b.show(text: text, autoAction: .dismiss)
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
        // No countdown fills the Dismiss button, so this fires only on its click.
        b.onHoverCountdownExpired = { [weak self] in self?.dismiss() }
        b.onEvicted = { [weak self, weak b] in if self?.banner === b { self?.banner = nil } }
        return b
    }
}
