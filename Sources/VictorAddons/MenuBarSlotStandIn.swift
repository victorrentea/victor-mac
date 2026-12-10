import AppKit
import ApplicationServices

/// The pure half of the 🧠 slot's stand-in: which screens lost their menu bar,
/// which of them get the copy, and where on them it goes.
enum MenuBarStandInPolicy {
    struct Display: Equatable {
        let id: CGDirectDisplayID
        /// The display's menu bar is drawn right now.
        let menuBarShown: Bool
        /// What is on it goes to the room: a projector, a mirror set, the shared Retina.
        let projected: Bool
        /// The laptop's own screen — the one Victor looks at.
        var builtin: Bool = false
    }

    /// The screens that get the stand-in: those without a menu bar, **the Retina
    /// always included** (2026-12-10, Victor: *"când nu e afișat meniul … să fie
    /// afișat subtil peste full screen … și asta să fie pe Retina"* — even mirrored
    /// to the projector or shared in Zoom/Teams: what he sees there is the bar's
    /// own slot, which the room sees anyway whenever the bar is up). An external
    /// the room sees — a venue projector PowerPoint broke out of the mirror — is
    /// left out, unless no screen has a bar and no other screen would carry it
    /// (clamshell on a projector alone), or the countdown could not be paused.
    static func screens(_ displays: [Display], systemHidesMenuBar: Bool) -> [CGDirectDisplayID] {
        let barless = displays.filter { systemHidesMenuBar || !$0.menuBarShown }
        let mine = barless.filter { $0.builtin || !$0.projected }
        let anyBar = !systemHidesMenuBar && displays.contains { $0.menuBarShown }
        return (mine.isEmpty && !anyBar ? barless : mine).map(\.id)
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

    /// The menu-bar slot copied onto `screen`: centred where the slot's centre is
    /// on its home bar, counted from the right edge (status items are
    /// right-aligned on every bar) — so the drawing lands on the very pixels the
    /// slot's own image takes when the bar comes back — and vertically centred
    /// in the bar's height. AppKit coordinates.
    static func frame(size: NSSize, centerFromRight: CGFloat, screen: NSRect, barHeight: CGFloat) -> NSRect {
        let x = min(max(screen.maxX - centerFromRight - size.width / 2, screen.minX), screen.maxX - size.width)
        return NSRect(x: x, y: screen.maxY - barHeight / 2 - size.height / 2,
                      width: size.width, height: size.height)
    }
}

/// 🧠 **The menu bar's 🧠 slot where the menu bar would be, when it is not there.**
///
/// Born 2026-12-05 for the ☕ countdown alone (Victor: *"când nu e afișat meniul …
/// PowerPoint-ul în prezentare … să fie totuși desenat în zona aceea unde ar fi
/// meniul. Countdown timer-ul, cu butoanele lui"*); since 2026-12-10 it copies
/// **whatever the slot shows** (Victor: *"brain battery … când nu e afișat
/// meniul, de exemplu când share-uiesc PowerPoint-ul sau sunt în full screen …
/// să fie afișat subtil peste … să văd dacă e roșu, clipește … dacă sunt în
/// pauză, sau timpul până la pauză … exact în poziția în care e în bară … pe
/// Retina"*):
/// - the 🧠 battery, with its colours and its red blink, on a faint plate —
///   a click opens the 🧠 menu;
/// - the red-framed `☕ 04:15 │ ⏸ │ ⏹` of a running break — ⏸/▶ and ⏹ act at
///   once, the badge opens the 🧠 menu;
/// - the `→☕ 9:42 │ ⏸` countdown to the break — ⏸/▶ at once, the badge opens
///   the countdown's menu (Pause / Cancel).
///
/// No state of its own: `BrainBatteryIndicator.slotContent` is read on each of
/// the slot's draws (`onSlotDrawn` — the battery's blink, the break's and the
/// countdown's 1 s ticks) and on its own 1 s scan of the screens, and every
/// click goes back through the indicator's own actions.
///
/// "No menu bar" is read per display, once a second, from two signals, either
/// enough: WindowServer's `Menubar` window for that display is not on its top
/// edge, or the frontmost app asks the system to hide the menu bar
/// (`NSApp.currentSystemPresentationOptions` has `.hideMenuBar` — presentation
/// apps; it hides every screen's bar). Each change is logged with both.
final class MenuBarSlotStandIn {
    /// What the 🧠 slot shows now; nil while it is off the bar.
    var content: (() -> BrainSlotContent?)?
    /// ⏸/▶ or ⏹ pressed on the copy — `BrainBatteryIndicator.pressFromStandIn`.
    var onPart: ((BreakSlotIcon.Part) -> Void)?
    /// The menu a click on the badge (or the battery) pops — the slot's own.
    var menu: (() -> NSMenu?)?
    /// The 🧠 slot's window frame while it is on a bar, for the x to copy.
    var slotFrame: (() -> NSRect?)?
    /// Whether Zoom/Teams shares the Retina now (`MeetingShareWatch.isSharing`).
    var isSharing: (() -> Bool)?

    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var shown: BrainSlotContent?
    private var wanted: [CGDirectDisplayID] = []
    /// The slot's centre from its screen's right edge, kept from the last time it was on a bar.
    private var centerFromRight: CGFloat = 200
    private var lastDecision = ""
    private var timer: Timer?
    private let known = KnownDisplays()
    /// `/test/break/until/standin?force=<displayID>|off`: pretend that display lost its bar.
    var forcedBarless: CGDirectDisplayID?

    /// The 1 s scan: a full-screen Space entered while the battery sits still
    /// (it redraws only every 10 s) still gets its copy within a second.
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.rescan() }
        rescan()
    }

    /// The slot just redrew: the same picture on the copies, without a new scan.
    func slotChanged() {
        let c = content?()
        guard c != shown else { return }
        if c == nil || panels.isEmpty { return rescan() }
        layout(c)
    }

    private func rescan() {
        let c = content?()
        guard c != nil, !Self.screenLocked() else {
            shown = c
            wanted = []
            return removeAll()
        }
        let displays = currentDisplays()
        let hides = Self.systemHidesMenuBar()
        wanted = MenuBarStandInPolicy.screens(displays, systemHidesMenuBar: hides)
        logIfChanged(displays: displays, hides: hides, wanted: wanted)
        rememberSlot()
        layout(c)
    }

    private func layout(_ c: BrainSlotContent?) {
        shown = c
        for (id, p) in panels where !wanted.contains(id) {
            p.orderOut(nil)
            panels[id] = nil
        }
        guard let c else { return removeAll() }
        let size = SlotView.size(c)
        for id in wanted {
            guard let screen = Self.screen(for: id) else { continue }
            let panel = panels[id] ?? makePanel()
            panels[id] = panel
            (panel.contentView as? SlotView)?.content = c
            let frame = MenuBarStandInPolicy.frame(size: size, centerFromRight: centerFromRight,
                                                   screen: screen.frame, barHeight: Self.barHeight(screen))
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    /// `GET /test/break/until/standin` — what it decides, per display.
    var snapshot: [String: Any] {
        let displays = currentDisplays()
        let hides = Self.systemHidesMenuBar()
        let c = content?()
        return [
            "content": c.map(Self.describe) ?? "",
            "counting": { if case let .badge(_, _, stop, _)? = c { return !stop }; return false }(),
            "systemHidesMenuBar": hides,
            "forcedBarless": forcedBarless.map { Int($0) } ?? 0,
            "centerFromRight": Int(centerFromRight),
            "displays": displays.map { d in
                ["id": Int(d.id), "name": KnownDisplays.name(for: d.id) ?? "?",
                 "menuBarShown": d.menuBarShown, "projected": d.projected, "builtin": d.builtin] as [String: Any]
            },
            "wouldShowOn": c == nil ? [] : MenuBarStandInPolicy.screens(displays, systemHidesMenuBar: hides).map { Int($0) },
            "panelsOn": panels.keys.map { Int($0) },
            "panelFrames": panels.map { id, p in
                ["id": Int(id), "x": Int(p.frame.minX), "y": Int(p.frame.minY),
                 "w": Int(p.frame.width), "h": Int(p.frame.height)] as [String: Any]
            },
        ]
    }

    private static func describe(_ c: BrainSlotContent) -> String {
        switch c {
        case let .battery(state, _): return "battery " + BrainEnergy.describe(state)
        case let .badge(title, paused, _, _): return title + (paused ? " (paused)" : "")
        }
    }

    private func removeAll() {
        for p in panels.values { p.orderOut(nil) }
        panels = [:]
        if shown == nil { lastDecision = "" }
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
                            knownExternal: !builtin && known.isKnown(id), sharing: sharing),
                         builtin: builtin)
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

    /// Keeps the slot's centre, from the right edge, while it is on a visible bar.
    private func rememberSlot() {
        guard let slot = slotFrame?(), slot.width > 0,
              let home = NSScreen.physical.first(where: {
                  $0.frame.minX <= slot.midX && slot.midX <= $0.frame.maxX
                      && abs($0.frame.maxY - slot.maxY) <= 2
              })
        else { return }
        centerFromRight = home.frame.maxX - slot.midX
    }

    private func logIfChanged(displays: [MenuBarStandInPolicy.Display], hides: Bool, wanted: [CGDirectDisplayID]) {
        let parts = displays.map { d in
            "\(KnownDisplays.name(for: d.id) ?? "\(d.id)"): bar=\(d.menuBarShown ? "yes" : "no")\(d.projected ? " projected" : "")"
        }
        let line = "\(parts.joined(separator: ", ")); hideMenuBar=\(hides) → stand-in on \(wanted.isEmpty ? "none" : wanted.map { KnownDisplays.name(for: $0) ?? "\($0)" }.joined(separator: ", "))"
        guard line != lastDecision else { return }
        lastDecision = line
        overlayInfo("🧠 slot stand-in: \(line)")
    }

    // MARK: - The panel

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
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.appearance = NSAppearance(named: .darkAqua)     // white ink on the dark plate
        // Above a slide show's windows, below the lock screen's shield.
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = SlotView()
        view.onPart = { [weak self, weak view] part in
            switch part {
            case .pause, .stop: self?.onPart?(part)
            case .badge:
                guard let view, let menu = self?.menu?() else { return }
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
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

    /// The slot's picture on a dark plate, so it reads over any slide — faint
    /// under the battery (it should stay out of the way), darker under a framed
    /// badge (white digits over a white slide). Every pixel is the panel's, so a
    /// click never falls through to the window underneath.
    private final class SlotView: NSView {
        var content: BrainSlotContent? { didSet { if content != oldValue { needsDisplay = true } } }
        var onPart: ((BreakSlotIcon.Part) -> Void)?

        static let badgePlate: CGFloat = 3
        static let batteryPlate = NSSize(width: 5, height: 3)

        static func inset(_ c: BrainSlotContent) -> NSSize {
            if case .battery = c { return batteryPlate }
            return NSSize(width: badgePlate, height: badgePlate)
        }

        static func size(_ c: BrainSlotContent) -> NSSize {
            let inner: NSSize
            switch c {
            case .battery: inner = BrainBatteryIcon.size
            case let .badge(title, _, stop, _): inner = BreakSlotIcon.size(title: title, stop: stop)
            }
            let i = inset(c)
            return NSSize(width: inner.width + 2 * i.width, height: inner.height + 2 * i.height)
        }

        override var isFlipped: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let content else { return }
            let i = Self.inset(content)
            let faint: Bool = { if case .battery = content { return true }; return false }()
            NSColor.black.withAlphaComponent(faint ? 0.45 : 0.85).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: faint ? 6 : 8, yRadius: faint ? 6 : 8).fill()
            NSGraphicsContext.saveGraphicsState()
            let t = NSAffineTransform()
            t.translateX(by: i.width, yBy: i.height)
            t.concat()
            switch content {
            case let .battery(state, blinkOn):
                BrainBatteryIcon.draw(state: state, blinkOn: blinkOn)
            case let .badge(title, paused, stop, flash):
                BreakSlotIcon.draw(title: title, paused: paused, stop: stop, flash: flash)
            }
            NSGraphicsContext.restoreGraphicsState()
        }

        override func mouseDown(with event: NSEvent) {
            guard let content else { return }
            switch content {
            case .battery: onPart?(.badge)
            case let .badge(title, _, stop, _):
                let x = convert(event.locationInWindow, from: nil).x - Self.badgePlate
                onPart?(BreakSlotIcon.layout(title: title, stop: stop).part(atX: x))
            }
        }
    }
}
