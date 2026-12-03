import CoreGraphics

/// Who may change the built-in Retina's display mode. While a venue projector / room TV
/// is attached, **only** `DisplayArrangementManager` may: it puts the Retina on
/// 1920×1080 so the projector mirroring it is filled edge to edge, with the ASUS as the
/// main display. Every other mode switch — 🔻 `RetinaShareResolution`, 🎞️
/// `RetinaRefreshCap` — stands down, and drops the mode it meant to give back later
/// instead of putting it over the arrangement's.
///
/// **Why (2026-12-03):** a Zoom share switched the mirrored Retina to 1728×1117, the
/// Retina+TV mirror set came back as the main display, and the next PowerPoint show
/// broke the mirror and put Presenter View on the room's screen until 🖥️ Arrange
/// Monitors. A mirror check alone was not enough (Claude Fable review, same day):
/// PowerPoint, the arrangement's own un-mirror probe and the hot-plug debounce each
/// leave the projector attached but un-mirrored for a moment, so the projector's
/// presence counts too.
enum RetinaModeGuard {
    /// Set by `DisplayArrangementManager` (main queue) every time it reads the displays:
    /// an unknown external — a venue projector, a room TV, an anonymous mirror slave.
    static var projectorAttached = false

    /// Pure: `projectorAttached` or the Retina sitting in a mirror set.
    static func projectorOwnsRetina(projectorAttached: Bool, retinaMirrored: Bool) -> Bool {
        projectorAttached || retinaMirrored
    }

    /// Live: whether the Retina `id` belongs to the projector arrangement right now.
    static func projectorOwnsRetina(_ id: CGDirectDisplayID) -> Bool {
        projectorOwnsRetina(projectorAttached: projectorAttached, retinaMirrored: CGDisplayIsInMirrorSet(id) != 0)
    }

    /// Pure: a mode worth giving back after a share — only a HiDPI (2×) one. A 1× mode on
    /// the Retina is the projector's 1080p left behind, never what Victor works in.
    static func isRestorable(width: Int, pixelWidth: Int) -> Bool {
        pixelWidth > width
    }
}
