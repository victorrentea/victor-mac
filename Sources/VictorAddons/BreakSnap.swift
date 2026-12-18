import Foundation

/// ☕️ "until :30" — the ☕️ Break submenu row that ends the break on the next
/// round hour or half hour (Victor, 2026-12-18): *"faci snap la orele fixe sau
/// jumătăți … între 10 și 15, în locul celei de 12"*.
///
/// Worked out once, when the submenu opens (no live update). When the next :00 /
/// :30 is **11–14 minutes** away (rounded to the nearest minute), the 12-minute row
/// becomes `☕️ until :30` (or `until :00`), and clicking it ends the break on that
/// mark to the second. Exactly 10 or 15 minutes away → nothing changes: the 10 / 15
/// row already says it. The clock hour is never written, only `:00` / `:30`: the
/// room sits in several time zones, and a half hour is the same everywhere it
/// matters. The marks are read in today's ☕️ country's zone, the one the break
/// overlay shows its finish time in.
enum BreakSnap {
    /// The minutes that replace the 12-minute row with the snap row.
    static let window = 11...14

    struct Slot: Equatable {
        let target: Date
        /// `:00` or `:30`.
        let mark: String
        var title: String { "☕️ until \(mark)" }
    }

    static func slot(now: Date, timeZone: TimeZone) -> Slot? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.minute, .second, .nanosecond], from: now)
        let intoHalfHour = Double((c.minute ?? 0) % 30 * 60 + (c.second ?? 0))
            + Double(c.nanosecond ?? 0) / 1e9
        let left = 30 * 60 - intoHalfHour
        let target = now.addingTimeInterval(left)
        guard window.contains(Int((left / 60).rounded())) else { return nil }
        let mark = cal.component(.minute, from: target.addingTimeInterval(1)) >= 30 ? ":30" : ":00"
        return Slot(target: target, mark: mark)
    }
}
