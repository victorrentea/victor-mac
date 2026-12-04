import AppKit
import Foundation

/// ☕ **The time until the voted break, in the menu bar** (2026-11-23, Victor:
/// *"timpul până la pauză să fie în locul bateriei de sus … o cafea și un
/// countdown … de la zece minute inițial și minusurile să se ducă acolo … până
/// ajunge la zero și apoi să apară timerul, ca de obicei, de pauză, ca să nu se
/// confunde cele două"*).
///
/// Until then the first ☕ opened a floating "UNTIL BREAK" watch that looked
/// like the break watch itself. Now the floating watch is only ever the break;
/// the countdown to it is `☕ 9:42`, drawn in the 🧠 Brain Battery's own
/// menu-bar slot (`BrainBatteryIndicator.showCountdown`), so it sits exactly
/// where the battery was. Each ☕'s red −1 flies up to it and takes a minute
/// off on landing. At zero the slot goes back to the battery, a gong strikes,
/// and the ☕️ Break menu opens to pick the break's length — the usual watch.
///
/// The deadline is persisted, so a redeploy mid-vote keeps counting.
///
/// Since 2026-12-04 the slot draws it as a framed badge, `→☕ 9:42 │ ⏸`, the
/// break badge's sibling without ⏹ (cancelling stays in the menu). ⏸ freezes
/// the countdown and ▶ lets it run on; the time left while frozen is persisted
/// too.
final class UntilBreakCountdown {
    static let startMinutes = 10
    private static let kDeadline = "UntilBreak.deadline"
    private static let kPausedLeft = "UntilBreak.pausedLeft"
    private static let flashSeconds: TimeInterval = 0.7

    /// What the slot shows while counting.
    struct Face: Equatable {
        let remaining: Int
        let paused: Bool
        /// A ☕ −1 just landed: the time is red for a moment.
        let flash: Bool
        /// The time alone, `9:42`, for the hover card.
        var time: String { UntilBreakCountdown.time(remaining: remaining) }
        /// `→☕ 9:42` — the arrow says "until", so it never reads as the break itself.
        var badge: String { "→☕ " + time }
    }

    /// Draws the slot: the face while counting, nil to give it back to the battery.
    var render: ((Face?) -> Void)?
    /// Zero reached by the clock or by the last −1.
    var onExpired: (() -> Void)?

    private var tick: Timer?
    private var flashUntil: Date?
    let menu = NSMenu()
    private let pauseRow = NSMenuItem(title: "", action: #selector(togglePauseAction), keyEquivalent: "")

    init() {
        pauseRow.target = self
        menu.addItem(pauseRow)
        let cancel = NSMenuItem(title: "Cancel the countdown to the break", action: #selector(cancelAction), keyEquivalent: "")
        cancel.target = self
        cancel.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        menu.addItem(cancel)
        syncPauseRow()
    }

    private(set) var deadline: Date? {
        get { UserDefaults.standard.object(forKey: Self.kDeadline) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Self.kDeadline) }
    }

    /// Seconds left at the moment ⏸ froze it; nil while it runs.
    private(set) var pausedLeft: Int? {
        get { UserDefaults.standard.object(forKey: Self.kPausedLeft) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: Self.kPausedLeft) }
    }

    var isRunning: Bool { tick != nil }
    var isPaused: Bool { pausedLeft != nil }

    /// Whole seconds left, rounded up so the slot never reads 0:00 while counting.
    var remaining: Int {
        if let p = pausedLeft { return max(0, p) }
        return Self.remaining(deadline: deadline, now: Date())
    }

    static func remaining(deadline: Date?, now: Date) -> Int {
        guard let deadline else { return 0 }
        return max(0, Int(ceil(deadline.timeIntervalSince(now))))
    }

    /// `☕ 9:42` — minutes without a leading zero: the menu bar is narrow.
    static func title(remaining: Int) -> String { "☕ " + time(remaining: remaining) }

    static func time(remaining: Int) -> String {
        let s = max(0, remaining)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func start(minutes: Int = UntilBreakCountdown.startMinutes) {
        deadline = Date().addingTimeInterval(TimeInterval(minutes * 60))
        pausedLeft = nil
        overlayInfo("☕ UNTIL BREAK in the menu bar: \(minutes) min")
        run()
    }

    /// At launch: pick up a countdown a redeploy interrupted; one that ran out
    /// while the app was down is dropped silently — the moment for it is gone.
    func resumeIfPersisted() {
        guard deadline != nil || pausedLeft != nil else { return }
        if remaining > 0 { run() } else { deadline = nil; pausedLeft = nil }
    }

    /// What a ☕'s −1 landing now does (same rules the floating watch had).
    var coffeeMinute: BreakTimerModel.CoffeeMinute {
        BreakTimerModel.coffeeMinute(title: BreakTimerModel.untilBreakTitle, remaining: remaining)
    }

    func coffeePopWins(minutesInFlight: Int) -> Bool {
        BreakTimerModel.coffeePopWins(title: BreakTimerModel.untilBreakTitle,
                                      remaining: remaining, minutesInFlight: minutesInFlight)
    }

    /// A −1 landed: a minute off, the slot flashes red. Silent on purpose: the
    /// "yes!" tried on 2026-11-24 was dropped the same day (*"sună ca o cizmă"*).
    func subtractMinute() {
        guard isRunning else { return }
        if let p = pausedLeft {
            pausedLeft = p - 60
        } else if let d = deadline {
            deadline = d.addingTimeInterval(-60)
        } else { return }
        flashUntil = Date().addingTimeInterval(Self.flashSeconds)
        update()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.flashSeconds + 0.05) { [weak self] in self?.update() }
    }

    func cancel() {
        guard isRunning else { return }
        overlayInfo("☕ UNTIL BREAK cancelled")
        stop()
    }

    @objc private func cancelAction() { cancel() }

    /// ⏸ freezes the time left, ▶ lets it run on from there.
    func togglePause() {
        guard isRunning else { return }
        if let p = pausedLeft {
            deadline = Date().addingTimeInterval(TimeInterval(p))
            pausedLeft = nil
            overlayInfo("☕ UNTIL BREAK resumed at \(Self.time(remaining: p))")
        } else {
            pausedLeft = remaining
            overlayInfo("☕ UNTIL BREAK paused at \(Self.time(remaining: remaining))")
        }
        update()
    }

    @objc private func togglePauseAction() { togglePause() }

    private func syncPauseRow() {
        pauseRow.title = isPaused ? "Resume the countdown" : "Pause the countdown"
        pauseRow.image = NSImage(systemSymbolName: isPaused ? "play.fill" : "pause.fill", accessibilityDescription: nil)
    }

    private func run() {
        tick?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(t, forMode: .common)   // keeps counting while a menu is open
        tick = t
        update()
    }

    private func update() {
        guard isRunning else { return }
        let left = remaining
        if left <= 0 {
            overlayInfo("☕ UNTIL BREAK reached zero → the break is due")
            stop()
            onExpired?()
            return
        }
        syncPauseRow()
        render?(Face(remaining: left, paused: isPaused, flash: (flashUntil ?? .distantPast) > Date()))
    }

    private func stop() {
        tick?.invalidate(); tick = nil
        deadline = nil
        pausedLeft = nil
        flashUntil = nil
        syncPauseRow()
        render?(nil)
    }
}
