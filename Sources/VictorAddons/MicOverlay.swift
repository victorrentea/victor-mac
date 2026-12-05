import AppKit

/// What the 🎙️ menu-bar item shows for the transcription choice: **the colour of the
/// microphone itself** (2026-11-25, Victor: *"vreau să colorezi iconița microfonului din
/// menu bar în roșu+blink sau portocaliu, în loc de pătrat și cerc"*). Before that the
/// state was a 🟥/🟠 emoji in a column beside the mic, and before that strokes over it.
/// The icon is the mic's own width again in every state, so nothing right of it shifts.
///
/// - `none`: 🟢 transcribing — the bar's own ink, white or black.
/// - `recording`: 🟠 recording or listening for voice — orange, steady.
/// - `pause`: 🟥 stopped — red that blinks slowly; `lit: false` is the dark half of the
///   beat, drawn in the bar's ink.
/// - `idle`: transcribing, but no words for a while — the mic **blinks slowly between grey
///   and the bar's ink** (2026-12-05, Victor: *"în cazul în care nu vorbesc o perioadă, fă
///   iconița gri, nu albă … în loc să pui fața aceea"*, then *"blinking lent între gri și alb,
///   ca să nu stea chiar nemișcat"*). Replaces the 🤐 badge, which looked like an alarm for
///   what is usually just quiet. **The grey is the one macOS gives every icon on an inactive
///   screen's menu bar** (*"același fel de gri … pe ecranele secundare"*): not a colour but
///   the bar's own ink at `idleOpacity`, measured on 2026-12-05 by screenshotting the same
///   bar active and inactive (the clock: R 230 → 138 over a 0 background, G and B agreeing),
///   so it matches over any wallpaper and in both appearances.
enum MicOverlay: Equatable {
    case none
    case idle(lit: Bool)
    case recording
    case pause(lit: Bool)

    /// Opacity of the grey half of the `idle` blink: what an inactive screen's menu bar
    /// leaves of an icon (138 / 230 ≈ 0.6, see above).
    static let idleOpacity: CGFloat = 0.6

    /// How opaque the microphone is drawn; below 1 only in the grey half of `idle`.
    static func opacity(_ overlay: MicOverlay) -> CGFloat {
        overlay == .idle(lit: false) ? idleOpacity : 1
    }

    /// The microphone's own square.
    static let micSide: CGFloat = 18

    /// The whole icon: just the mic. `micWidth`: a wide symbol (the laptop) takes more.
    static func canvas(_ overlay: MicOverlay, micWidth: CGFloat = micSide) -> NSSize {
        NSSize(width: micWidth, height: micSide)
    }

    /// The colour the microphone is drawn in.
    static func ink(_ overlay: MicOverlay, dark: Bool) -> NSColor {
        switch overlay {
        case .none, .idle, .pause(lit: false): return dark ? .white : .black
        case .recording: return .systemOrange
        case .pause(lit: true): return .systemRed
        }
    }

    /// True when the state recolours the mic (a colour emoji fallback is then flattened
    /// into that colour, or it would not show the state at all).
    static func tints(_ overlay: MicOverlay) -> Bool {
        switch overlay { case .none, .idle: return false; default: return true }
    }
}
