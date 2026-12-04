import AppKit
import ApplicationServices

/// The pure half of the ☕ stand-in: which screens lost their menu bar, which of
/// them the room sees, and where on them the badge goes.
enum MenuBarStandInPolicy {
    struct Display: Equatable {
        let id: CGDirectDisplayID
        /// The display's menu bar is drawn right now.
        let menuBarShown: Bool
        /// What is on it goes to the room: a projector, a mirror set, the shared Retina.
        let projected: Bool
    }

    /// The screens that get the stand-in: those without a menu bar, **minus the
    /// ones the room sees**. Victor reads the countdown on Presenter View, not on
    /// the slides; the slides are the Retina, mirrored to the projector (or shared
    /// in Zoom/Teams). Only when every bar-less screen is projected — a show on
    /// the Retina alone, no second screen — does it go there anyway: it is the
    /// spot where the menu bar's own `→☕ 9:42` would be, which the room sees on
    /// that screen whenever the bar is up, and without it the countdown cannot be
    /// paused at all.
    static func screens(_ displays: [Display], systemHidesMenuBar: Bool) -> [CGDirectDisplayID] {
        let barless = displays.filter { systemHidesMenuBar || !$0.menuBarShown }
        let unseen = barless.filter { !$0.projected }
        return (unseen.isEmpty ? barless : unseen).map(\.id)
    }

    /// Whether one of WindowServer's `Menubar` windows (layer
    /// `kCGMainMenuWindowLevel`, one per display with "Displays have separate
    /// Spaces") sits **on** this display's top edge. A full-screen Space or an app
    /// that hides the menu bar takes it off screen or slides it above the edge.
    /// Rects in CoreGraphics coordinates (top-left origin).
    static func menuBarShown(menuBarWindows: [CGRect], display: CGRect) -> Bool {
        menuBarWindows.contains { w in
            abs(w.minY - display.minY) <= 2 && w.height > 0
                && w.midX >= display.minX && w.midX <= display.maxX
        }
    }

    /// What the room sees: a display in a mirror set (the Retina + projector
    /// pair), an external that is not one of Victor's own (a venue projector
    /// broken out of the mirror by PowerPoint), or the Retina while Zoom/Teams
    /// shares (the share is always the whole Retina).
    static func projected(builtin: Bool, inMirrorSet: Bool, knownExternal: Bool, sharing: Bool) -> Bool {
        if inMirrorSet { return true }
        if builtin { return sharing }
        return !knownExternal
    }

    /// The menu-bar slot copied onto `screen`: the same distance from the right
    /// edge as on its home screen (status items are right-aligned on every bar),
    /// vertically centred in the bar's height. AppKit coordinates.
    static func frame(size: NSSize, fromRight: CGFloat, screen: NSRect, barHeight: CGFloat) -> NSRect {
        let x = min(max(screen.maxX - fromRight - size.width, screen.minX), screen.maxX - size.width)
        return NSRect(x: x, y: screen.maxY - barHeight / 2 - size.height / 2,
                      width: size.width, height: size.height)
    }
}

/// ☕ **The countdown to the break where the menu bar would be, when it is not
/// there** (2026-12-05, Victor: *"când nu e afișat meniul … PowerPoint-ul în
/// prezentare pe Retina și Presenter View pe celălalt … să fie totuși desenat în
/// zona aceea unde ar fi meniul. Countdown timer-ul, cu butoanele lui, ca să-l poți
/// controla chiar dacă nu e vizibil meniul"*).
///
/// A slide show takes the menu bar off every screen, and the `→☕ 9:42 │ ⏸` badge
/// in the 🧠 slot (`BrainBatteryIndicator.showCountdown`) goes with it. While
/// `UntilBreakCountdown` runs, each screen without a menu bar that the room does
/// not see (`MenuBarStandInPolicy.screens`) gets a small panel at the slot's own
/// x, drawing the same badge (`BreakSlotIcon`, white on a dark plate) with the
/// same hit areas: ⏸/▶ toggles at once, the badge opens the countdown's menu
/// (Pause / Cancel). No state of its own: it is fed the countdown's `Face` on each
/// of its once-a-second renders, and acts through the countdown's callbacks.
///
/// "No menu bar" is read per display, once a second, from two signals, either
/// enough: WindowServer's `Menubar` window for that display is not on its top
/// edge, or the frontmost app asks the system to hide the menu bar
/// (`NSApp.currentSystemPresentationOptions` has `.hideMenuBar` — presentation
/// apps; it hides every screen's bar). Each change is logged with both, because
/// neither has been watched against a live PowerPoint show yet.
final class UntilBreakMenuBarStandIn {
    /// ⏸/▶ — `UntilBreakCountdown.togglePause`.
    var onTogglePause: (() -> Void)?
    /// The countdown's own menu (Pause/Resume, Cancel), popped by the badge.
    var menu: (() -> NSMenu?)?
    /// The 🧠 slot's window frame while it is on a bar, for the x to copy.
    var slotFrame: (() -> NSRect?)?
    /// Whether Zoom/Teams shares the Retina now (`MeetingShareWatch.isSharing`).
    var isSharing: (() -> Bool)?

    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var face: UntilBreakCountdown.Face?
    /// The slot's distance from its screen's right edge, kept from the last time it was on a bar.
    private var fromRight: CGFloat = 200
    private var lastDecision = ""
    private let known = KnownDisplays()
    /// `/test/break/until/standin?force=<displayID>|off`: pretend that display lost its bar.
    var forcedBarless: CGDirectDisplayID?

    /// From the countdown's render: a face while it counts, nil when it ends.
    func render(_ face: UntilBreakCountdown.Face?) {
        self.face = face
        guard let face, !Self.screenLocked() else { return removeAll() }
        let displays = currentDisplays()
        let hides = Self.systemHidesMenuBar()
        let wanted = MenuBarStandInPolicy.screens(displays, systemHidesMenuBar: hides)
        logIfChanged(displays: displays, hides: hides, wanted: wanted)
        rememberSlot()

        for (id, p) in panels where !wanted.contains(id) {
            p.orderOut(nil)
            panels[id] = nil
        }
        let size = Self.panelSize(face)
        for id in wanted {
            guard let screen = Self.screen(for: id) else { continue }
            let panel = panels[id] ?? makePanel()
            panels[id] = panel
            (panel.contentView as? BadgeView)?.face = face
            let bar = Self.barHeight(screen)
            panel.setFrame(MenuBarStandInPolicy.frame(size: size, fromRight: fromRight,
                                                      screen: screen.frame, barHeight: bar), display: true)
            panel.orderFrontRegardless()
        }
    }

    /// `GET /test/break/until/standin` — what it decides, per display.
    var snapshot: [String: Any] {
        let displays = currentDisplays()
        let hides = Self.systemHidesMenuBar()
        return [
            "counting": face != nil,
            "systemHidesMenuBar": hides,
            "forcedBarless": forcedBarless.map { Int($0) } ?? 0,
            "fromRight": Int(fromRight),
            "displays": displays.map { d in
                ["id": Int(d.id), "name": KnownDisplays.name(for: d.id) ?? "?",
                 "menuBarShown": d.menuBarShown, "projected": d.projected] as [String: Any]
            },
            "wouldShowOn": face == nil ? [] : MenuBarStandInPolicy.screens(displays, systemHidesMenuBar: hides).map { Int($0) },
            "panelsOn": panels.keys.map { Int($0) },
        ]
    }

    private func removeAll() {
        for p in panels.values { p.orderOut(nil) }
        panels = [:]
        if !lastDecision.isEmpty, face == nil { lastDecision = "" }
    }

    // MARK: - Reading the screens

    private func currentDisplays() -> [MenuBarStandInPolicy.Display] {
        let bars = Self.menuBarWindows()
        let sharing = isSharing?() ?? false
        return NSScreen.physical.compactMap { screen in
            guard let id = Self.displayID(screen) else { return nil }
            let builtin = CGDisplayIsBuiltin(id) != 0
            let shown = forcedBarless == id ? false
                : MenuBarStandInPolicy.menuBarShown(menuBarWindows: bars, display: CGDisplayBounds(id))
            return .init(id: id, menuBarShown: shown,
                         projected: MenuBarStandInPolicy.projected(
                            builtin: builtin, inMirrorSet: CGDisplayIsInMirrorSet(id) != 0,
                            knownExternal: !builtin && known.isKnown(id), sharing: sharing))
        }
    }

    /// WindowServer's on-screen `Menubar` windows. Matched by owner and layer, not
    /// by title: a title needs Screen Recording, owner and layer do not.
    private static func menuBarWindows() -> [CGRect] {
        let level = Int(CGWindowLevelForKey(.mainMenuWindow))
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == level,
                  (w[kCGWindowOwnerName as String] as? String) == "Window Server",
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return r
        }
    }

    /// The frontmost app asked for no menu bar at all (a slide show does).
    /// `.autoHideMenuBar` alone is not enough: a native full-screen window on one
    /// display sets it while the other displays keep their bar — the `Menubar`
    /// window answers for those, per display.
    private static func systemHidesMenuBar() -> Bool {
        NSApp.currentSystemPresentationOptions.contains(.hideMenuBar)
    }

    private static func screenLocked() -> Bool {
        guard let s = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (s["CGSSessionScreenIsLocked"] as? Bool) ?? ((s["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false)
    }

    /// Keeps the slot's distance from the right edge while it is on a visible bar.
    private func rememberSlot() {
        guard let slot = slotFrame?(), slot.width > 0,
              let home = NSScreen.physical.first(where: {
                  $0.frame.minX <= slot.midX && slot.midX <= $0.frame.maxX
                      && abs($0.frame.maxY - slot.maxY) <= 2
              })
        else { return }
        fromRight = home.frame.maxX - slot.maxX
    }

    private func logIfChanged(displays: [MenuBarStandInPolicy.Display], hides: Bool, wanted: [CGDirectDisplayID]) {
        let parts = displays.map { d in
            "\(KnownDisplays.name(for: d.id) ?? "\(d.id)"): bar=\(d.menuBarShown ? "yes" : "no")\(d.projected ? " projected" : "")"
        }
        let line = "\(parts.joined(separator: ", ")); hideMenuBar=\(hides) → stand-in on \(wanted.isEmpty ? "none" : wanted.map { KnownDisplays.name(for: $0) ?? "\($0)" }.joined(separator: ", "))"
        guard line != lastDecision else { return }
        lastDecision = line
        overlayInfo("☕ UNTIL BREAK stand-in: \(line)")
    }

    // MARK: - The panel

    private static let plate: CGFloat = 3

    private static func panelSize(_ face: UntilBreakCountdown.Face) -> NSSize {
        let s = BreakSlotIcon.size(title: face.badge, stop: false)
        return NSSize(width: s.width + 2 * plate, height: s.height + 2 * plate)
    }

    /// The bar the screen would have: its own when visible, else the notch's height
    /// (the Retina's 33 pt bar) or the system's 24 pt.
    private static func barHeight(_ screen: NSScreen) -> CGFloat {
        let visible = screen.frame.maxY - screen.visibleFrame.maxY
        if visible > 0 { return visible }
        return max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.appearance = NSAppearance(named: .darkAqua)     // BreakSlotIcon.ink → white on the plate
        // Above a slide show's windows, below the lock screen's shield.
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = BadgeView()
        view.onPart = { [weak self, weak view] part in
            switch part {
            case .pause: self?.onTogglePause?()
            case .badge:
                guard let view, let menu = self?.menu?() else { return }
                menu.popUp(positioning: nil, at: NSPoint(x: Self.plate, y: -4), in: view)
            case .stop: break        // the countdown has no ⏹
            }
        }
        p.contentView = view
        return p
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.physical.first { displayID($0) == id }
    }

    /// The badge on a dark plate, so it reads over any slide; every pixel opaque,
    /// so a click on it never falls through to Presenter View underneath.
    private final class BadgeView: NSView {
        var face: UntilBreakCountdown.Face? { didSet { if face != oldValue { needsDisplay = true } } }
        var onPart: ((BreakSlotIcon.Part) -> Void)?

        override var isFlipped: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let face else { return }
            NSColor.black.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
            NSGraphicsContext.saveGraphicsState()
            let t = NSAffineTransform()
            t.translateX(by: UntilBreakMenuBarStandIn.plate, yBy: UntilBreakMenuBarStandIn.plate)
            t.concat()
            BreakSlotIcon.draw(title: face.badge, paused: face.paused, stop: false, flash: face.flash)
            NSGraphicsContext.restoreGraphicsState()
        }

        override func mouseDown(with event: NSEvent) {
            guard let face else { return }
            let x = convert(event.locationInWindow, from: nil).x - UntilBreakMenuBarStandIn.plate
            onPart?(BreakSlotIcon.layout(title: face.badge, stop: false).part(atX: x))
        }
    }
}
