import Foundation

/// 🖱️ Right button held + wheel → `ShareZoom`, no keyboard (Victor, 2026-11-24:
/// *"zoom ținând butonul din dreapta apăsat și dând scroll"*). Only while
/// `ZoomEngine.share` is chosen; with the macOS magnifier the right button is
/// left alone.
///
/// The catch is the context menu: most apps open it on the **press**, so a
/// press that went out would leave a menu over the zoom. So the press is
/// withheld at the session tap and decided at the release:
/// - a scroll came meanwhile → it was a zoom; press and release are both
///   swallowed and no menu opens;
/// - no scroll → press + release are replayed there and then (`replayClick`),
///   and the menu opens at button-up instead of button-down.
///
/// A right-**drag** is let through (Victor, 2026-12-04: the mouse gestures of
/// victor-chrome, ← back, ↓ reload…, were dead since this landed): once the
/// pointer is more than `dragSlop` points from the press with no scroll yet, it
/// is a drag, not a zoom — the withheld press goes out at its own spot
/// (`releasePress`) and the press, its drags and its release reach the app as
/// they were. A zoom therefore starts with the wheel before the hand travels;
/// a scroll after that is an ordinary scroll. The left button was ruled out:
/// its press cannot be withheld without delaying every selection and drag on
/// the Mac.
///
/// A value type so the rules are tested without a tap; lives on the tap thread.
struct RightScrollZoom {
    enum Verdict: Equatable {
        /// Not this gesture's — the event goes on untouched.
        case pass
        /// Ours — the app underneath never sees it.
        case swallow
        /// The release of a press that zoomed nothing: send the withheld press,
        /// then this release.
        case replayClick
        /// A drag went past the slop before any scroll: send the withheld press
        /// now, then this drag as it is.
        case releasePress
        /// Still undecided: this drag goes on as a plain move.
        case asMove
    }

    /// How far, in points, the pointer may wander from the press before a held
    /// right button counts as a drag. Small enough for a gesture's first stroke,
    /// large enough for a hand resting on the button while it finds the wheel.
    static let dragSlop: Double = 6

    /// A press is withheld and its release has not come yet.
    private(set) var held = false
    /// A scroll was taken since that press.
    private(set) var zoomed = false
    /// Where the withheld press happened, to measure a drag from.
    private var pressAt: (x: Double, y: Double) = (0, 0)

    mutating func down(enabled: Bool, x: Double = 0, y: Double = 0) -> Verdict {
        held = enabled
        zoomed = false
        pressAt = (x, y)
        return enabled ? .swallow : .pass
    }

    /// A right-drag while the press is withheld. Past the slop and before any
    /// scroll, the press is handed over and the gesture is no longer ours.
    mutating func drag(x: Double, y: Double) -> Verdict {
        guard held else { return .pass }
        if zoomed { return .asMove }
        guard hypot(x - pressAt.x, y - pressAt.y) > Self.dragSlop else { return .asMove }
        held = false
        return .releasePress
    }

    /// Whether this scroll is a zoom step. `buttonDown` is the hardware's word:
    /// a release lost to a tap timeout must not leave every later scroll zooming.
    mutating func scroll(buttonDown: Bool) -> Bool {
        guard held else { return false }
        guard buttonDown else {
            held = false
            zoomed = false
            return false
        }
        zoomed = true
        return true
    }

    mutating func up() -> Verdict {
        guard held else { return .pass }
        let wasZoom = zoomed
        held = false
        zoomed = false
        return wasZoom ? .swallow : .replayClick
    }
}
