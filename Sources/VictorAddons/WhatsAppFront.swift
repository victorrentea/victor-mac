import AppKit
import ApplicationServices

/// 💬 ⌘⌃W — WhatsApp to the front, on the screen the mouse is on.
///
/// The window is moved **before** the app is activated, so it does not flash on
/// the screen it was left on. It keeps its size and place in proportion
/// (`WindowScreenMovePolicy.relocate`): a filled window fills the new screen too.
/// Already on that screen → only brought forward. With no window to move (app
/// closed, window closed with ⌘W, or minimized) macOS opens it first and the
/// move follows as soon as the window exists.
enum WhatsAppFront {
    static let bundleId = WhatsAppSender.bundleId

    /// Where the window goes, or nil when it is already on the mouse's screen.
    /// All in top-left-origin global coordinates. The mouse is looked up in the
    /// **whole** frames: in the menu bar it is outside every visible area, and
    /// near a shared edge the closest one can be the neighbour's.
    static func target(window: CGRect, mouse: CGPoint, visible: [CGRect], full: [CGRect]) -> CGRect? {
        guard let src = WindowScreenMovePolicy.screenIndex(containing: window, in: visible),
              let dst = full.firstIndex(where: { $0.contains(mouse) }), src != dst else { return nil }
        return WindowScreenMovePolicy.relocate(window, from: visible[src], to: visible[dst])
    }

    /// Runs off the main thread: AX round trips, and a wait for a cold start.
    static func bringToFront() {
        // Sampled at the key press: a cold start takes seconds and the hand moves on.
        guard let mouse = CGEvent(source: nil)?.location else { return }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            overlayInfo("💬 ⌘⌃W: WhatsApp is not installed")
            NSSound.beep()
            return
        }

        let ready = window()
        if let ready { place(ready, mouse: mouse) }

        // `open`, not `activate()`: it also launches the app, and brings back a
        // window that was closed or minimized (the Dock-icon click).
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, error in
            if let error { overlayInfo("💬 ⌘⌃W: WhatsApp did not open: \(error.localizedDescription)") }
        }
        guard ready == nil else { return }

        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            if let win = window() { place(win, mouse: mouse); return }
        }
        overlayInfo("💬 ⌘⌃W: no WhatsApp window after 20 s")
    }

    private static func place(_ win: AXUIElement, mouse: CGPoint) {
        guard !flag(win, "AXFullScreen"), let frame = AXWindows.frame(of: win) else {
            overlayInfo("💬 ⌘⌃W: WhatsApp → front, not moved (full screen or no frame)")
            return
        }
        let screens = WindowScreenMove.screens()
        guard let to = target(window: frame, mouse: mouse, visible: screens.visible, full: screens.full) else {
            overlayInfo("💬 ⌘⌃W: WhatsApp → front, already on the mouse's screen")
            return
        }
        AXWindows.setFrame(win, to)
        let landed = AXWindows.frame(of: win).map { "\($0)" } ?? "?"
        overlayInfo("💬 ⌘⌃W: WhatsApp → front, \(frame) → \(to), landed \(landed)")
    }

    /// WhatsApp's window, if there is one on a screen (a minimized one is not).
    private static func window() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first else { return nil }
        let pid = app.processIdentifier
        guard let win = AXWindows.mainWindow(pid: pid) ?? AXWindows.windows(pid: pid).first,
              !flag(win, kAXMinimizedAttribute) else { return nil }
        return win
    }

    private static func flag(_ win: AXUIElement, _ attribute: String) -> Bool {
        var raw: CFTypeRef?
        return AXUIElementCopyAttributeValue(win, attribute as CFString, &raw) == .success && (raw as? Bool) == true
    }
}
