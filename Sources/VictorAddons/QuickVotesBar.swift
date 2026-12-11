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

    /// The bubbles left to right: the yes/no pair, then all four letters (a 0 is an answer too).
    var bubbles: [String] {
        var out: [String] = []
        if showsYesNo { out += ["✅ \(yes)", "❌ \(no)"] }
        if showsAbcd { out += zip(Self.letters, abcd).map { "\($0) \($1)" } }
        return out
    }
}

/// One click-through panel per physical screen, bottom centre, just above where the
/// 🔔 bell tab (`BottomTabBanner`, 76 pt) rises, so the two never cover each other. Fades
/// out while the pointer is near it, like the participants' clock: it must never sit on
/// what Victor is about to click.
final class QuickVotesBar {
    enum Style {
        static let height: CGFloat = 44
        static let fontSize: CGFloat = 26
        static let padX: CGFloat = 16
        static let spacing: CGFloat = 8
        /// The gap between the yes/no pair and the letters.
        static let groupGap: CGFloat = 22
        /// Above the bell tab's 76 pt.
        static let bottom: CGFloat = 84
        static let fill = NSColor(white: 0.08, alpha: 0.82)
    }

    private var votes = QuickVotes()
    private var yesNoUntil = Date.distantPast
    private var abcdUntil = Date.distantPast
    private var panels: [NSPanel] = []
    private var shown: [String] = []
    private var timer: Timer?

    /// What `/test/quick-votes` reports.
    var snapshot: [String: Any] {
        ["bubbles": shown, "panels": panels.map { [Int($0.frame.minX), Int($0.frame.minY), Int($0.frame.width), Int($0.frame.height)] }]
    }

    func update(_ v: QuickVotes, now: Date = Date()) {
        votes = v
        yesNoUntil = v.showsYesNo ? now.addingTimeInterval(v.yesNoResetsIn) : .distantPast
        abcdUntil = v.showsAbcd ? now.addingTimeInterval(v.abcdResetsIn) : .distantPast
        if timer == nil {
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        tick()
    }

    private func tick() {
        let now = Date()
        var live = votes
        if now >= yesNoUntil { live.yes = 0; live.no = 0 }
        if now >= abcdUntil { live.abcdVoters = 0 }
        let bubbles = live.bubbles
        if bubbles.isEmpty {
            panels.forEach { $0.orderOut(nil) }
            panels = []
            shown = []
            timer?.invalidate(); timer = nil
            return
        }
        if bubbles != shown || panels.count != NSScreen.physical.count {
            let changed = Set(bubbles).subtracting(shown)
            panels.forEach { $0.orderOut(nil) }
            panels = NSScreen.physical.map { build(bubbles, splitAfter: live.showsYesNo ? 2 : 0, pulse: shown.isEmpty ? [] : changed, on: $0) }
            shown = bubbles
        }
        dodgePointer()
    }

    private func dodgePointer() {
        let p = NSEvent.mouseLocation
        for panel in panels {
            let target: CGFloat = panel.frame.insetBy(dx: -12, dy: -12).contains(p) ? 0 : 1
            guard panel.alphaValue != target else { continue }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = target == 0 ? 0.12 : 0.3
                panel.animator().alphaValue = target
            }
        }
    }

    private func build(_ bubbles: [String], splitAfter: Int, pulse: Set<String>, on screen: NSScreen) -> NSPanel {
        let font = NSFont.systemFont(ofSize: Style.fontSize, weight: .bold)
        let widths = bubbles.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + 2 * Style.padX }
        var total = widths.reduce(0, +) + Style.spacing * CGFloat(max(0, bubbles.count - 1))
        if splitAfter > 0 && splitAfter < bubbles.count { total += Style.groupGap - Style.spacing }
        let f = screen.frame
        let frame = NSRect(x: f.minX + ((f.width - total) / 2).rounded(), y: f.minY + Style.bottom,
                           width: total, height: Style.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        var x: CGFloat = 0
        for (i, text) in bubbles.enumerated() {
            if i > 0 { x += (i == splitAfter) ? Style.groupGap : Style.spacing }
            let pill = NSView(frame: NSRect(x: x, y: 0, width: widths[i], height: Style.height))
            pill.wantsLayer = true
            pill.layer?.backgroundColor = Style.fill.cgColor
            pill.layer?.cornerRadius = Style.height / 2
            let label = NSTextField(labelWithString: text)
            label.font = font
            label.textColor = text.hasSuffix(" 0") ? NSColor(white: 1, alpha: 0.45) : .white
            label.sizeToFit()
            label.frame.origin = NSPoint(x: ((widths[i] - label.frame.width) / 2).rounded(),
                                         y: ((Style.height - label.frame.height) / 2).rounded())
            pill.addSubview(label)
            root.addSubview(pill)
            if pulse.contains(text) { Self.pulse(pill) }
            x += widths[i]
        }
        panel.contentView = root
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        return panel
    }

    /// A count that just moved swells once, so the eye catches which one.
    private static func pulse(_ view: NSView) {
        guard let layer = view.layer else { return }
        layer.backgroundColor = NSColor(calibratedRed: 0.15, green: 0.45, blue: 0.95, alpha: 0.9).cgColor
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = layer.backgroundColor
        fade.toValue = Style.fill.cgColor
        fade.duration = 0.9
        layer.backgroundColor = Style.fill.cgColor
        layer.add(fade, forKey: "pulse")
    }
}
