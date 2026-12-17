import AppKit
import Foundation

/// 🧠 How much attention the room has left, as a pure function of the clock.
///
/// An audience lasts about an hour and a quarter between breaks (the same rhythm
/// that turns ⏱️ Resumed yellow), so the battery is full when a break ends and
/// drains linearly to empty over `span`. Past empty it stays at zero and counts
/// how long the room has been running on nothing — that is when it blinks red.
enum BrainEnergy {
    static let defaultSpan: TimeInterval = 75 * 60
    /// After lunch the room fades faster — an hour, not an hour and a quarter
    /// (Victor, 2026-11-17: *"după pauza de masă la doar o oră, că mereu eu mor"*).
    static let afterLunchSpan: TimeInterval = 60 * 60
    /// A break that really lasted this long was lunch: the 🍽️ rows of the break
    /// menu start at 30 min, every ☕ row stops at 15.
    static let lunchMinLength: TimeInterval = 30 * 60

    static func isLunch(breakStartedAt: Date?, endedAt: Date) -> Bool {
        guard let breakStartedAt else { return false }
        return endedAt.timeIntervalSince(breakStartedAt) >= lunchMinLength
    }

    /// How long the battery lasts from `reference`: an hour when it was filled
    /// by the end of lunch, 75 min otherwise — a **Refill now** after lunch
    /// counts as a normal refill.
    static func span(reference: Date?, lunchEndedAt: Date?) -> TimeInterval {
        guard let reference, let lunchEndedAt,
              abs(reference.timeIntervalSince(lunchEndedAt)) < 1 else { return defaultSpan }
        return afterLunchSpan
    }
    /// Three hours after the last break the battery is no longer telling anyone
    /// anything — the day is over, or lunch ran long — so it goes idle, which
    /// **hides** the item, until the next break ends (Victor, 2026-11-12).
    static let staleAfter: TimeInterval = 3 * 3600

    enum State: Equatable {
        /// No break in the last 3 h and no refill: the item is hidden.
        case idle
        /// `level` in 0...1, `remaining` seconds until empty.
        case draining(level: Double, remaining: TimeInterval)
        /// Empty for `overdue` seconds.
        case depleted(overdue: TimeInterval)
    }

    /// The moment the battery was last full: the later of the end of the last
    /// break and a refill. One older than `staleAfter` counts as none, and so
    /// does one in the future (clock change) — except a refill at most
    /// `scheduledAhead` away, which is a session's scheduled start
    /// (`sessionStart`): until then the battery waits full.
    static func reference(breakEndedAt: Date?, refilledAt: Date?, now: Date) -> Date? {
        func recent(_ d: Date, ahead: TimeInterval) -> Bool {
            let age = now.timeIntervalSince(d)
            return age >= -ahead && age <= staleAfter
        }
        return [breakEndedAt.flatMap { recent($0, ahead: 0) ? $0 : nil },
                refilledAt.flatMap { recent($0, ahead: scheduledAhead) ? $0 : nil }]
            .compactMap { $0 }.max()
    }

    /// How far ahead a scheduled refill may sit: the longest wait `sessionStart` gives.
    static let scheduledAhead: TimeInterval = 30 * 60

    /// When a session started at `startedAt` really starts draining the room: the
    /// next xx:00 or xx:30 on the local clock — or `startedAt` itself if it is
    /// exactly one. The trainer presses Start a few minutes early, while people
    /// are still walking in (Victor, 2026-11-18).
    static func sessionStart(startedAt: Date, calendar: Calendar = .current) -> Date {
        let c = calendar.dateComponents([.minute, .second, .nanosecond], from: startedAt)
        let into = TimeInterval((c.minute ?? 0) % 30 * 60 + (c.second ?? 0)) + Double(c.nanosecond ?? 0) / 1e9
        return into < 0.001 ? startedAt : startedAt + (30 * 60 - into)
    }

    /// Whether the item is on the menu bar: not when idle, and not after **Hide**
    /// until something refills it again — the next break's end or a refill
    /// (Victor, 2026-11-12: *"besides Refill now, another option to hide"*).
    static func isShown(_ state: State, reference: Date?, hiddenAt: Date?) -> Bool {
        if state == .idle { return false }
        guard let hiddenAt, let reference else { return true }
        return reference > hiddenAt
    }

    /// The moment the room runs out: the battery was draining and now it is empty.
    /// Only that edge counts — not a launch that finds it already empty, nor idle → empty.
    static func ranOut(from old: State, to new: State) -> Bool {
        if case .draining = old, case .depleted = new { return true }
        return false
    }

    static func state(reference: Date?, now: Date, span: TimeInterval = defaultSpan) -> State {
        guard let reference, span > 0 else { return .idle }
        let elapsed = max(0, now.timeIntervalSince(reference))
        if elapsed >= span { return .depleted(overdue: elapsed - span) }
        let remaining = span - elapsed
        return .draining(level: remaining / span, remaining: remaining)
    }

    /// The fill's colour, the way a phone reads its own battery (Victor,
    /// 2026-11-13): green down to half, yellow down to 15%, then red — and at 5%
    /// or less, empty included, the red blinks.
    enum Charge: Equatable { case green, yellow, red, blinkingRed }

    static func charge(_ state: State) -> Charge {
        switch state {
        case .idle: return .green
        case .depleted: return .blinkingRed
        case let .draining(level, _):
            if level >= 0.5 { return .green }
            if level > 0.15 { return .yellow }
            return level > 0.05 ? .red : .blinkingRed
        }
    }

    /// The minutes are a guess about a room, not a measurement — hence "about"
    /// (Victor, 2026-11-12: *"înainte de timpul rămas spune aproximativ"*).
    static func describe(_ state: State) -> String {
        switch state {
        case .idle:
            return "no break yet today"
        case let .draining(level, remaining):
            // 🔋 while there is charge to spend, 🪫 once it is in the red (Victor, 2026-11-23).
            let icon = level > 0.15 ? "🔋" : "🪫"   // the red zone of `charge`
            return "\(icon) left: ~\(spoken(remaining)) (\(Int((level * 100).rounded()))%)"
        case let .depleted(overdue):
            return "☢️ depleted: \(ago(overdue))"
        }
    }

    /// The three lines of the tooltip and the grey menu rows: the title, how much
    /// is left (or how long it has been empty), and when the battery was last full.
    static func lines(_ state: State, reference: Date?, now: Date) -> [String] {
        let started: String
        if let reference, reference > now {
            started = "🕒 starts in ~\(spoken(reference.timeIntervalSince(now)))"
        } else if let reference {
            started = "🕒 started: \(ago(max(0, now.timeIntervalSince(reference))))"
        } else {
            started = "🕒 started: —"
        }
        return ["🧠 Brain Stamina", describe(state), started]
    }

    /// "40 min ago", "1h 5m ago", "just now" — for how long ago something was.
    static func ago(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "just now" }
        let m = Int(seconds / 60)
        return m < 60 ? "\(m) min ago" : minutes(seconds) + " ago"
    }

    /// "~10 minutes" / "1 minute" — a spoken length, rounded up: "about" is implied.
    static func spoken(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded(.up))
        if m >= 60 { return minutes(seconds) }
        return "\(m) minute\(m == 1 ? "" : "s")"
    }

    /// 📱 The `/ping` fragment that puts the battery on the tablet (2026-11-27,
    /// Victor: *"nivelul bateriei … să fie arătat pe tabletă"*): seconds left,
    /// **negative** once depleted (minus how long it has been empty), plus the
    /// level. Absent whenever the menu bar shows no battery (`shown` false: idle,
    /// hidden, unticked, a break on) — the tablet then hides its chip.
    static func tabletField(_ state: State, shown: Bool) -> String {
        guard shown else { return "" }
        switch state {
        case .idle: return ""
        case let .draining(level, remaining):
            return ",\"brainLeftS\":\(Int(remaining.rounded(.up))),\"brainPct\":\(Int((level * 100).rounded()))"
        case let .depleted(overdue):
            return ",\"brainLeftS\":\(-max(1, Int(overdue))),\"brainPct\":0"
        }
    }

    static func minutes(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded(.up))
        if m < 60 { return "\(m)m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }
}

enum BrainBatterySettings {
    static let enabledKey = "BrainBattery.enabled"
    static let refilledAtKey = "BrainBattery.refilledAt"
    static let hiddenAtKey = "BrainBattery.hiddenAt"
    static let lunchEndedAtKey = "BrainBattery.lunchEndedAt"

    /// The end of the last break if it was lunch, else nil (`BrainEnergy.span`).
    static var lunchEndedAt: Date? {
        get {
            let t = UserDefaults.standard.double(forKey: lunchEndedAtKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set { UserDefaults.standard.set(newValue?.timeIntervalSince1970 ?? 0, forKey: lunchEndedAtKey) }
    }

    /// 👩🏻‍💻 Extras › 🧠 Show Brain Battery — on by default.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// When **Hide** was clicked; the item stays off until a later refill.
    static var hiddenAt: Date? {
        get {
            let t = UserDefaults.standard.double(forKey: hiddenAtKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set { UserDefaults.standard.set(newValue?.timeIntervalSince1970 ?? 0, forKey: hiddenAtKey) }
    }

    static var refilledAt: Date? {
        get {
            let t = UserDefaults.standard.double(forKey: refilledAtKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set { UserDefaults.standard.set(newValue?.timeIntervalSince1970 ?? 0, forKey: refilledAtKey) }
    }
}

/// The picture: drawn to read as **the macOS battery** sitting next to it — a
/// thin translucent rounded outline, a faint nub, a rounded fill inset from it —
/// with the fill in the system battery's own colours (`BrainEnergy.charge`:
/// green, yellow, red) — just the battery, no brain drawn (Victor, 2026-11-17).
/// The outline never changes colour, like
/// the system's; at 5% or less only a thin red sliver at the left blinks — the
/// way macOS shows a battery about to die (`blinkOn`, toggled by the caller).
enum BrainBatteryIcon {
    static let green = NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1)
    static let yellow = NSColor(srgbRed: 1.0, green: 0.80, blue: 0.0, alpha: 1)
    static let alarmRed = NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)
    static let size = NSSize(width: 28, height: 16)

    static func fillColor(_ charge: BrainEnergy.Charge) -> NSColor {
        switch charge {
        case .green: return green
        case .yellow: return yellow
        case .red, .blinkingRed: return alarmRed
        }
    }

    static func image(for state: BrainEnergy.State, blinkOn: Bool) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            draw(state: state, blinkOn: blinkOn)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Brain battery: " + BrainEnergy.describe(state)
        return image
    }

    static func draw(state: BrainEnergy.State, blinkOn: Bool) {
        // Measured off the system battery on the 2× menu bar (2026-11-12): a
        // 23×12 pt body, a 1 pt outline of white (black in light mode) at 45%,
        // a 1 pt gap, then the fill — inset 2 pt, so 8 pt tall.
        let body = NSRect(x: 1, y: 2, width: 23, height: 12)
        let nub = NSRect(x: body.maxX + 1, y: body.midY - 2, width: 1.5, height: 4)
        let outline = NSBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
        let inner = body.insetBy(dx: 2, dy: 2)

        var level = 0.0
        if case let .draining(l, _) = state { level = l }
        let charge = BrainEnergy.charge(state)

        let frame = NSColor.labelColor.withAlphaComponent(0.45)
        frame.setStroke()
        outline.lineWidth = 1
        outline.stroke()
        frame.setFill()
        NSBezierPath(roundedRect: nub, xRadius: 0.75, yRadius: 0.75).fill()

        // Never thinner than the sliver, so the last red minutes stay visible;
        // blinking, the sliver is the whole fill and goes fully dark between beats.
        let sliver: CGFloat = 2.5
        var fillWidth: CGFloat = state == .idle ? 0 : max(sliver, inner.width * level)
        if charge == .blinkingRed { fillWidth = blinkOn ? sliver : 0 }
        if fillWidth > 0 {
            fillColor(charge).setFill()
            NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: fillWidth, height: inner.height),
                         xRadius: 1.75, yRadius: 1.75).fill()
        }
    }
}

/// ☕ The break in the 🧠 slot: the cup and the time left **inside one thin rounded
/// frame** (2026-12-04) — a badge, so it reads as one thing and never as the
/// unframed `☕ 9:42`, the countdown *to* the break. Time, frame and dividers are
/// all `ink` (white on a dark bar, black on a light one); the frame was red until
/// Victor asked for it white the same evening.
/// An image, not a title: a status item's title cannot carry a border.
enum BreakSlotIcon {
    static let height: CGFloat = 20
    static let padding: CGFloat = 6
    /// Each bar button's cell — ⏸ and ▶ share one, so the swap moves nothing.
    static let buttonWidth: CGFloat = 20
    static let gap: CGFloat = 5

    enum Part: String { case badge, pause, stop }

    /// Where the three parts sit inside the image: the framed badge, then **⏸ / ▶**
    /// and **⏹** as buttons of their own, in the bar itself (2026-12-04, Victor:
    /// *"vreau pauză și play butoane în bară … butoane separate"*). One status item,
    /// three hit areas: separate items would not stay adjacent or in a fixed order.
    struct Layout: Equatable {
        let badge: NSRect
        let pause: NSRect
        let stop: NSRect
        var size: NSSize { NSSize(width: stop.maxX, height: BreakSlotIcon.height) }
        /// The countdown *to* the break has no ⏹ (cancel is in its menu): a zero-width cell.
        var hasStop: Bool { stop.width > 0 }

        func rect(_ part: Part) -> NSRect {
            switch part {
            case .badge: return badge
            case .pause: return pause
            case .stop: return stop
            }
        }

        /// The part under `x` (image coordinates); the gaps belong to the neighbour
        /// on the left, and anything outside the image to the nearest end.
        func part(atX x: CGFloat) -> Part {
            if hasStop, x >= stop.minX { return .stop }
            if x >= pause.minX { return .pause }
            return .badge
        }
    }

    static func text(_ title: String, paused: Bool = false, flash: Bool = false) -> NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold),
            // The bar's own text colour — white on a dark bar, black on a light one.
            // Red digits were unreadable on Victor's blue, translucent bar (2026-12-04:
            // *"contrastul foarte prost … tot textul pe alb, frumos, bold"*); red is the
            // frame's only. Paused: a moderate step back; the ▶ beside it is the real cue.
            // `flash`: a ☕ −1 just landed on the countdown — red for a moment.
            .foregroundColor: flash ? NSColor.systemRed : paused ? ink.withAlphaComponent(0.6) : ink,
        ])
    }

    /// `stop: false` — the countdown to the break (2026-12-04, Victor picked
    /// `→☕ 9:42 │ ⏸`): the last cell, ⏸, takes the frame's round end instead.
    static func layout(title: String, stop hasStop: Bool = true) -> Layout {
        let badge = NSRect(x: 0, y: 0, width: ceil(text(title).size().width) + 2 * padding, height: height)
        let pause = NSRect(x: badge.maxX, y: 0, width: buttonWidth + (hasStop ? 0 : 2), height: height)
        let stop = NSRect(x: pause.maxX, y: 0, width: hasStop ? buttonWidth + 2 : 0, height: height)   // + the frame's round end
        return Layout(badge: badge, pause: pause, stop: stop)
    }

    static func size(title: String, stop: Bool = true) -> NSSize { layout(title: title, stop: stop).size }

    static func image(title: String, paused: Bool, stop: Bool = true, flash: Bool = false) -> NSImage {
        let image = NSImage(size: size(title: title, stop: stop), flipped: false) { _ in
            draw(title: title, paused: paused, stop: stop, flash: flash)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = (stop ? "Break: " : "Until the break: ") + title + (paused ? ", paused" : "")
        return image
    }

    static let frameWidth: CGFloat = 1.5
    /// The same white as every other icon on the bar.
    static let ink = MenuBarInk.color

    static func draw(title: String, paused: Bool, stop: Bool = true, flash: Bool = false) {
        let l = layout(title: title, stop: stop)
        // **One** frame around the cup, the time and both buttons, so the lot
        // reads as a single control (Victor: *"conturul să înconjoare și butonul de
        // pauză și de stop … să înțeleg că e totul legat de o singură chestie"*).
        // `ink` like the time (white on a dark bar), not red, since 2026-12-04.
        let whole = NSRect(origin: .zero, size: l.size)
        let frame = NSBezierPath(roundedRect: whole.insetBy(dx: frameWidth / 2, dy: frameWidth / 2), xRadius: 6, yRadius: 6)
        ink.setStroke()
        frame.lineWidth = frameWidth
        frame.stroke()
        let s = text(title, paused: paused, flash: flash)
        let ts = s.size()
        s.draw(at: NSPoint(x: l.badge.midX - ts.width / 2, y: l.badge.midY - ts.height / 2))

        // Thin dividers, frame to frame, keep ⏸/▶ and ⏹ apart without cells of their own.
        ink.withAlphaComponent(0.66).setFill()
        for x in l.hasStop ? [l.pause.minX, l.stop.minX] : [l.pause.minX] {
            NSRect(x: x - 0.5, y: frameWidth, width: 1, height: height - 2 * frameWidth).fill()
        }
        ink.setFill()
        let g: CGFloat = 9          // glyph box
        let px = l.pause.minX + buttonWidth / 2      // a last cell's extra 2 pt are the frame's
        let p = NSRect(x: px - g / 2, y: l.pause.midY - g / 2, width: g, height: g)
        if paused {
            let tri = NSBezierPath()               // ▶
            tri.move(to: NSPoint(x: p.minX + 1, y: p.minY))
            tri.line(to: NSPoint(x: p.maxX, y: p.midY))
            tri.line(to: NSPoint(x: p.minX + 1, y: p.maxY))
            tri.close()
            tri.fill()
        } else {
            for x in [p.minX + 0.5, p.maxX - 3.5] {   // ⏸
                NSBezierPath(roundedRect: NSRect(x: x, y: p.minY, width: 3, height: g), xRadius: 0.75, yRadius: 0.75).fill()
            }
        }
        guard l.hasStop else { return }
        let cx = l.stop.minX + buttonWidth / 2      // the cell's extra 2 pt are the frame's
        NSBezierPath(roundedRect: NSRect(x: cx - 4, y: l.stop.midY - 4, width: 8, height: 8), xRadius: 1.5, yRadius: 1.5).fill()   // ⏹
    }
}

/// The two ☕ rows at the top of the slot's menu during a break.
enum BreakSlotMenu {
    static let stopTitle = "Stop the break"
    static func pauseTitle(paused: Bool) -> String { paused ? "Resume the break" : "Pause the break" }
    /// The bar buttons' tooltips.
    static func tip(_ part: BreakSlotIcon.Part, paused: Bool) -> String {
        switch part {
        case .badge: return "Break — the battery refills when it ends. Click for the menu."
        case .pause: return paused ? "Resume the break: the time flows again" : "Pause the break: the time stands still"
        case .stop: return "Stop the break now"
        }
    }
}

/// 🧠 **Brain battery** (2026-11-12) — its own menu bar item beside 💬, so the
/// room's remaining attention is read at a glance, never behind a click.
///
/// Refills by itself when a ☕ break ends (`breakEndedAt`, the same instant
/// ⏱️ Resumed counts from) and when the trainer starts a training-assistant
/// session (`handleSessionStarted`) — draining only from the next xx:00 or
/// xx:30, full until then; **Refill now** in its menu covers a break
/// taken without the timer. Shown while 👩🏻‍💻 Extras ›
/// 🧠 Show Brain Battery is ticked (default on) — and even then only from the
/// end of a break until 3 h after it (`BrainEnergy.staleAfter`); the next
/// break's end brings it back.
/// What the 🧠 slot shows right now — copied by `MenuBarSlotStandIn` when the bar is gone.
enum BrainSlotContent: Equatable {
    case battery(BrainEnergy.State, blinkOn: Bool)
    /// The framed `☕ 04:15` of a break (`stop`) or the `→☕ 9:42` countdown to one.
    case badge(title: String, paused: Bool, stop: Bool, flash: Bool)
}

final class BrainBatteryIndicator: NSObject, NSMenuDelegate {
    private let breakEndedAt: () -> Date?
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private let statusRows = (0..<3).map { _ in NSMenuItem(title: "", action: nil, keyEquivalent: "") }
    /// ☕️ Break, whose submenu is the 💬 menu's (`MenuBarManager.lendBreakSubmenu`).
    private let breakRow = NSMenuItem(title: "☕️ Break", action: nil, keyEquivalent: "")
    /// Set by `AppDelegate`: hands `breakRow` the one ☕️ Break submenu.
    var lendBreakSubmenu: ((NSMenuItem) -> Void)?
    private var summary: [String] = []
    private var tick: Timer?
    private var blinkTimer: Timer?
    private var blinkOn = true
    private(set) var state: BrainEnergy.State = .idle
    /// Set by `AppDelegate`: the battery on the bar just ran empty (`BrainEnergy.ranOut`)
    /// — the "Click ☕ in interact…" pill. Not during a break or the ☕ countdown to one.
    var onDepleted: (() -> Void)?
    /// 📱 `BrainEnergy.tabletField` as of the last `refresh()`; read off the main
    /// thread by the tablet server's `/ping`, hence the lock.
    private let pingLock = NSLock()
    private var _pingField = ""
    var pingField: String {
        pingLock.lock(); defer { pingLock.unlock() }
        return _pingField
    }
    private func setPingField(_ field: String) {
        pingLock.lock(); _pingField = field; pingLock.unlock()
    }
    /// The Extras tick (🧠 Show Brain Battery).
    private var enabled = false
    /// ☕ `UntilBreakCountdown` borrows this slot while it counts: the time to
    /// the break sits exactly where the battery was, and the battery comes back
    /// at zero. Shown even with the battery ticked off.
    /// Drawn as `→☕ 9:42 │ ⏸` since 2026-12-04 (`BreakSlotIcon` with no ⏹).
    private var countdown: UntilBreakCountdown.Face?
    private var countdownMenu: NSMenu?
    /// Set by `AppDelegate`: the countdown's ⏸/▶ (`UntilBreakCountdown.togglePause`).
    var onCountdownTogglePause: (() -> Void)?
    /// ☕ A break is on: the slot shows a coffee and the break's time left instead
    /// of the battery that is about to refill (2026-11-24, Victor: *"în timpul
    /// pauzei, în locul bateriei depleted, o să apară o cafea"*; the time beside
    /// it since 2026-12-04: *"vreau să-mi arăți și aici countdown"*). In **red**,
    /// the watch's colour, so it never reads as `☕ 9:42` in white — the countdown
    /// TO the break. Shown even with the battery ticked off, like that countdown.
    /// **Inside a thin rounded frame** since 2026-12-04 (`BreakSlotIcon`; Victor:
    /// *"înconjurat într-un chenar subțire rotunjit, atât simbolul de cafea, cât și
    /// timpul rămas"*), and the slot's menu opens with ⏸ Pause / ▶ Resume and
    /// ⏹ Stop (`pauseRow`, `stopRow`) — the watch's own two buttons, reachable
    /// when the watch is on the projector and the hand is on the menu bar.
    private var breakTitle: String?
    private var breakPaused = false
    /// The badge's menu is open (popped by hand, `pressBreakPart`): leave `item.menu` alone.
    private var showingSlotMenu = false
    private var breakTipsKey = ""
    private var breakActive: Bool { breakTitle != nil }
    private let pauseRow = NSMenuItem(title: BreakSlotMenu.pauseTitle(paused: false), action: nil, keyEquivalent: "")
    private let stopRow = NSMenuItem(title: BreakSlotMenu.stopTitle, action: nil, keyEquivalent: "")
    private let breakControlsSeparator = NSMenuItem.separator()
    /// Set by `AppDelegate`: ⏸/▶ and ⏹ on the running break (`BreakTimerController`).
    var onBreakTogglePause: (() -> Void)?
    var onBreakStop: (() -> Void)?
    /// ☕ The big hover card while the countdown owns the slot; 🧠 the 1.5× tooltip otherwise.
    private lazy var hoverTip = UntilBreakHoverTip(button: { [weak self] in self?.statusItem?.button })

    init(breakEndedAt: @escaping () -> Date?) {
        self.breakEndedAt = breakEndedAt
        super.init()
        // ☕ Only while a break is on (`syncBreakRows`): pause/resume it, stop it.
        pauseRow.target = self
        pauseRow.action = #selector(breakPauseClicked)
        stopRow.target = self
        stopRow.action = #selector(breakStopClicked)
        for row in [pauseRow, stopRow, breakControlsSeparator] {
            row.isHidden = true
            menu.addItem(row)
        }
        for row in statusRows {
            row.isEnabled = false          // grey: information, not an action
            menu.addItem(row)
        }
        menu.addItem(.separator())
        // ☕️ Break — the 💬 menu's own submenu, lent on open (`lendBreakSubmenu`), so a
        // depleted room is one click from its break (2026-11-25).
        breakRow.isEnabled = true
        menu.addItem(breakRow)
        menu.addItem(.separator())
        let refill = NSMenuItem(title: "Refill now", action: #selector(refillNow), keyEquivalent: "")
        // A full green battery: what the row does (Victor, 2026-12-17). Not a template, or the menu greys it.
        let full = NSImage(systemSymbolName: "battery.100percent", accessibilityDescription: "Refill")
            ?? NSImage(systemSymbolName: "battery.100", accessibilityDescription: "Refill")
        refill.image = full?.withSymbolConfiguration(.init(paletteColors: [.systemGreen]))
        refill.image?.isTemplate = false
        refill.target = self
        menu.addItem(refill)
        let hide = NSMenuItem(title: "Hide until the next break", action: #selector(hideNow), keyEquivalent: "")
        hide.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: "Hide")
        hide.target = self
        menu.addItem(hide)
        menu.delegate = self
    }

    /// Shows or hides the item; called at launch and from the Extras tick.
    func setVisible(_ visible: Bool) {
        enabled = visible
        syncItem()
    }

    /// ☕ Lend the slot to the countdown (`title` non-nil) or take it back (nil).
    func showCountdown(_ face: UntilBreakCountdown.Face?, menu: NSMenu) {
        guard face != countdown || menu !== countdownMenu else { return }
        let modeChanged = (face == nil) != (countdown == nil)
        countdown = face
        countdownMenu = menu
        if face == nil { hoverTip.update(remaining: nil) }   // the item may go away before a draw()
        if modeChanged { syncItem() } else { draw() }
    }

    /// The framed badge in the slot right now — the countdown to the break or the
    /// break itself — with what it is drawn from.
    private var badge: (title: String, paused: Bool, stop: Bool, flash: Bool)? {
        if let c = countdown { return (c.badge, c.paused, false, c.flash) }
        if let t = breakTitle { return (t, breakPaused, true, false) }
        return nil
    }

    /// From `BreakTimeMirror`'s once-a-second tick: the real break's time left, nil when none.
    func setBreak(_ b: (remaining: Int, paused: Bool)?) {
        // No ⏸ suffix here: the ▶ button says "paused", and the badge keeps its width.
        let title = b.map { BreakTimeMirrorPolicy.title(remaining: $0.remaining, paused: false) }
        guard title != breakTitle || (b?.paused ?? false) != breakPaused else { return }
        let modeChanged = (title == nil) != (breakTitle == nil)
        breakTitle = title
        breakPaused = b?.paused ?? false
        syncBreakRows()
        if modeChanged { syncItem() } else { draw() }
    }

    /// `GET /test/break/until/tip`: the hover card for 4 s with nobody's hand on
    /// the mouse, under the slot's own window (the main display, not the projector).
    func showCountdownTipForTest() -> Bool {
        // Whichever card the slot has: ☕ countdown, else the 🧠 1.5× tooltip.
        return hoverTip.pin(seconds: 4)
    }

    /// Where the slot is on screen (global coordinates), for the ☕ −1 to fly at.
    ///
    /// On the **retina's** menu bar, not wherever the item's window lives: the
    /// window sits on one display's menu bar (whichever macOS picked), every
    /// other menu bar draws a copy, and the −1's canvas — like the room's
    /// projector — is the retina only, so a slot homed on the ASUS would have
    /// the −1 fly off its own panel.
    var slotCenterGlobal: CGPoint? {
        guard let item = statusItem, item.isVisible, let w = item.button?.window else { return nil }
        let r = MenuBarSlot.rect(of: w.frame, on: AppDelegate.findRetinaScreen())
        return CGPoint(x: r.midX, y: r.midY)
    }

    /// The slot's own window (global coordinates) while it is on the bar — the
    /// stand-in (`MenuBarSlotStandIn`) copies its x when the bar is gone.
    var slotWindowFrame: NSRect? {
        guard let item = statusItem, item.isVisible else { return nil }
        return item.button?.window?.frame
    }

    /// Called after every draw of the slot, and when it leaves the bar.
    var onSlotDrawn: (() -> Void)?

    /// What the slot shows, nil while it is off the bar (hidden, unticked, stale).
    var slotContent: BrainSlotContent? {
        guard let item = statusItem, item.isVisible else { return nil }
        if let b = badge { return .badge(title: b.title, paused: b.paused, stop: b.stop, flash: b.flash) }
        return .battery(state, blinkOn: blinkOn)
    }

    /// The menu the slot opens now: the countdown's while it counts, else the 🧠 one.
    var currentSlotMenu: NSMenu? { countdown != nil ? countdownMenu : menu }

    /// ⏸/▶ or ⏹ pressed on the stand-in: what the bar's own buttons do.
    func pressFromStandIn(_ part: BreakSlotIcon.Part) {
        guard badge != nil, part != .badge else { return }
        pressBreakPart(part)
    }

    private func syncItem() {
        let visible = enabled || countdown != nil || breakActive
        if visible, statusItem == nil {
            Self.restoreSlot()
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = Self.autosaveName
            item.menu = menu
            statusItem = item
            tick = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
            refresh()
        } else if !visible, let item = statusItem {
            tick?.invalidate(); tick = nil
            blinkTimer?.invalidate(); blinkTimer = nil
            Self.rememberSlot()
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            setPingField("")
            onSlotDrawn?()
        }
        refresh()
    }

    // MARK: - Where Victor ⌘-dragged it

    /// The 🧠 slot comes and goes (hidden 3 h after a break, back at the next one's end).
    /// Unnamed, AppKit called it `Item-<n>` by creation order, and n changed with
    /// whatever else this app had on the bar at that moment, so a ⌘-drag was saved
    /// under one name and the next show read another (Victor, 2026-12-11). Named, the
    /// position lives in `NSStatusItem Preferred Position brain-battery`; macOS may drop
    /// that key when the item leaves the bar, so a copy is kept beside it and put back
    /// before the next show.
    static let autosaveName = "brain-battery"
    private static let positionKey = "NSStatusItem Preferred Position \(autosaveName)"
    private static let backupKey = "BrainBatterySlotPosition"

    private static func rememberSlot() {
        let d = UserDefaults.standard
        if let p = d.object(forKey: positionKey) as? Double { d.set(p, forKey: backupKey) }
    }

    private static func restoreSlot() {
        let d = UserDefaults.standard
        if let p = d.object(forKey: backupKey) as? Double { d.set(p, forKey: positionKey) }
    }

    func menuWillOpen(_ menu: NSMenu) { refresh() }

    /// Before the menu is drawn: borrow the ☕️ Break submenu for `breakRow`. Without it the
    /// row has neither action nor submenu, and AppKit greys it out (lost once on 2026-12-04).
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        lendBreakSubmenu?(breakRow)
    }

    /// The ☕ rows exist only during a break; the first one says what a click does *now*.
    private func syncBreakRows() {
        for row in [pauseRow, stopRow, breakControlsSeparator] { row.isHidden = !breakActive }
        pauseRow.title = BreakSlotMenu.pauseTitle(paused: breakPaused)
        pauseRow.image = NSImage(systemSymbolName: breakPaused ? "play.fill" : "pause.fill",
                                 accessibilityDescription: nil)
        stopRow.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: nil)
    }

    /// A click on the slot during a break (it has no `menu` then, see `draw`): the
    /// part under the pointer acts at once — ⏸/▶, ⏹ — and the badge opens the menu.
    @objc private func slotClicked() {
        guard let b = badge, let button = statusItem?.button else { return }
        let layout = BreakSlotIcon.layout(title: b.title, stop: b.stop)
        let x = NSApp.currentEvent.map { button.convert($0.locationInWindow, from: nil).x } ?? 0
        pressBreakPart(layout.part(atX: x - imageOriginX(in: button, width: layout.size.width)))
    }

    /// The image is centred in the button, which is a little wider than it.
    private func imageOriginX(in button: NSStatusBarButton, width: CGFloat) -> CGFloat {
        (button.bounds.width - width) / 2
    }

    private func pressBreakPart(_ part: BreakSlotIcon.Part) {
        let counting = countdown != nil
        switch part {
        case .pause: if counting { onCountdownTogglePause?() } else { onBreakTogglePause?() }
        case .stop: if !counting { onBreakStop?() }
        case .badge:
            guard let item = statusItem else { return }
            showingSlotMenu = true
            item.menu = counting ? countdownMenu : menu
            item.button?.performClick(nil)     // returns when the menu closes
            showingSlotMenu = false
            draw()
        }
    }

    /// Native tooltips, one per part; re-laid only when the parts move or ⏸ becomes ▶.
    private func syncBreakTips(on button: NSStatusBarButton, title: String) {
        let layout = BreakSlotIcon.layout(title: title)
        let key = "\(layout.size.width)|\(button.bounds.width)|\(breakPaused)"
        guard key != breakTipsKey else { return }
        breakTipsKey = key
        button.removeAllToolTips()
        let x0 = imageOriginX(in: button, width: layout.size.width)
        for part in [BreakSlotIcon.Part.badge, .pause, .stop] {
            var r = layout.rect(part).offsetBy(dx: x0, dy: 0)
            r.origin.y = 0; r.size.height = button.bounds.height
            button.addToolTip(r, owner: BreakSlotMenu.tip(part, paused: breakPaused) as NSString, userData: nil)
        }
    }

    @objc private func breakPauseClicked() { onBreakTogglePause?() }
    @objc private func breakStopClicked() { onBreakStop?() }

    /// `/test/state`-style snapshot of the ☕ slot, so the frame and the rows can be
    /// checked from a script (`GET /test/break/slot`).
    var breakSlotJSON: String {
        let button = statusItem?.button
        let size = button?.image?.size ?? .zero
        let layout = breakTitle.map { BreakSlotIcon.layout(title: $0) }
        func w(_ r: NSRect?) -> Int { Int(r?.width ?? 0) }
        return "{\"break\":\(breakActive),\"title\":\"\(breakTitle ?? "")\",\"paused\":\(breakPaused)," +
            "\"framed\":\(breakActive && button?.image != nil)," +
            "\"imageW\":\(Int(size.width)),\"imageH\":\(Int(size.height))," +
            "\"badgeW\":\(w(layout?.badge)),\"pauseButtonW\":\(w(layout?.pause)),\"stopButtonW\":\(w(layout?.stop))," +
            "\"pauseButton\":\"\(breakActive ? (breakPaused ? "play" : "pause") : "")\"," +
            "\"pauseTip\":\"\(breakActive ? BreakSlotMenu.tip(.pause, paused: breakPaused) : "")\"," +
            "\"stopTip\":\"\(breakActive ? BreakSlotMenu.tip(.stop, paused: breakPaused) : "")\"," +
            "\"itemHasMenu\":\(statusItem?.menu != nil),\"clickGoesToSlot\":\(button?.action == #selector(slotClicked))," +
            "\"pauseRow\":\"\(pauseRow.isHidden ? "" : pauseRow.title)\"," +
            "\"stopRow\":\"\(stopRow.isHidden ? "" : stopRow.title)\"," +
            "\"countdown\":\"\(countdown?.badge ?? "")\",\"countdownPaused\":\(countdown?.paused ?? false)," +
            "\"countdownImageW\":\(countdown != nil ? Int(size.width) : 0)}"
    }

    /// `GET /test/break/slot?click=pause|stop`: a click in the middle of that bar
    /// button, through the same hit test a real click takes (never the badge — its
    /// menu would stay open on the screen).
    func clickBreakRowForTest(_ which: String) -> Bool {
        guard let b = badge, let part = BreakSlotIcon.Part(rawValue: which), part != .badge else { return false }
        let layout = BreakSlotIcon.layout(title: b.title, stop: b.stop)
        guard layout.rect(part).width > 0 else { return false }   // no ⏹ on the countdown
        pressBreakPart(layout.part(atX: layout.rect(part).midX))
        return true
    }

    /// Re-reads the clock; also called the moment a break ends, so the refill
    /// shows at once instead of on the next 10 s tick.
    func refresh() {
        guard statusItem != nil else { return }
        let now = Date()
        let reference = BrainEnergy.reference(breakEndedAt: breakEndedAt(),
                                              refilledAt: BrainBatterySettings.refilledAt, now: now)
        let previous = state
        state = BrainEnergy.state(reference: reference, now: now,
                                  span: BrainEnergy.span(reference: reference,
                                                         lunchEndedAt: BrainBatterySettings.lunchEndedAt))
        if BrainEnergy.charge(state) == .blinkingRed {
            if blinkTimer == nil {
                blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.blinkOn.toggle()
                    self.draw()
                }
            }
        } else {
            blinkTimer?.invalidate()
            blinkTimer = nil
            blinkOn = true
        }
        summary = BrainEnergy.lines(state, reference: reference, now: now)
        for (row, line) in zip(statusRows, summary) { row.title = line }
        let batteryShown = enabled && !breakActive
            && BrainEnergy.isShown(state, reference: reference, hiddenAt: BrainBatterySettings.hiddenAt)
        statusItem?.isVisible = countdown != nil || breakActive || batteryShown
        setPingField(BrainEnergy.tabletField(state, shown: batteryShown))
        draw()
        if batteryShown, countdown == nil, BrainEnergy.ranOut(from: previous, to: state) { onDepleted?() }
    }

    private func draw() {
        drawSlot()
        onSlotDrawn?()
    }

    private func drawSlot() {
        guard let item = statusItem else { return }
        if let countdown, let button = item.button {
            // Like the break below: no menu on the item, so ⏸/▶ acts on the first
            // click; the badge pops the menu (Pause/Resume, Cancel) by hand.
            if !showingSlotMenu { item.menu = nil }
            if !breakTipsKey.isEmpty { breakTipsKey = ""; button.removeAllToolTips() }
            button.target = self
            button.action = #selector(slotClicked)
            button.title = ""
            button.image = BreakSlotIcon.image(title: countdown.badge, paused: countdown.paused,
                                               stop: false, flash: countdown.flash)
            // The big card (`UntilBreakHoverTip`) replaces the native tooltip:
            // both at once would stack a small grey one over it.
            button.toolTip = nil
            hoverTip.update(remaining: countdown.time + (countdown.paused ? " (paused)" : ""))
            return
        }
        if let breakTitle, let button = item.button {
            // No menu on the item during a break: an item with a menu gives it every
            // click, and ⏸/▶ and ⏹ must act on the first one. The badge pops it by hand.
            if !showingSlotMenu { item.menu = nil }
            button.target = self
            button.action = #selector(slotClicked)
            button.title = ""
            button.image = BreakSlotIcon.image(title: breakTitle, paused: breakPaused)
            button.toolTip = nil
            hoverTip.update(lines: nil)          // three native tips instead, one per part
            syncBreakTips(on: button, title: breakTitle)
            return
        }
        if !breakTipsKey.isEmpty {
            breakTipsKey = ""
            item.button?.removeAllToolTips()
        }
        item.button?.action = nil          // the countdown and the break both set it
        item.menu = menu
        item.button?.title = ""
        item.button?.image = BrainBatteryIcon.image(for: state, blinkOn: blinkOn)
        // 🧠 Our own 1.5× card instead of the small native tooltip.
        item.button?.toolTip = nil
        hoverTip.update(lines: summary)
    }

    /// Full again, as of now: **Refill now**.
    @objc func refillNow() {
        BrainBatterySettings.refilledAt = Date()
        refresh()
    }

    /// A training session was just started: full, and starting to drain at the
    /// next xx:00 or xx:30 (`BrainEnergy.sessionStart`); full until then.
    func refillForSessionStart() {
        BrainBatterySettings.refilledAt = BrainEnergy.sessionStart(startedAt: Date())
        refresh()
    }

    /// Off the menu bar until the next break ends; the Extras tick stays on.
    @objc private func hideNow() {
        BrainBatterySettings.hiddenAt = Date()
        refresh()
    }
}
