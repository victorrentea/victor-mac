import AppKit
import CoreAudio
import CoreGraphics

/// 🔊 The pre-Tahoe volume HUD, back at the bottom centre of the screen. macOS 26 moved
/// the volume indicator to a small pill in the top-right corner, which Victor could
/// barely see (2026-10-29: *"abia îl văd în colțul sus"*).
///
/// **How: the volume keys never reach macOS.** Reverse-engineered from
/// [volumeHUD](https://github.com/dannystewart/volumeHUD) (MIT): an HID tap on
/// `NX_SYSDEFINED` (type 14) events, subtype 8 (aux control buttons), takes the
/// volume-up / volume-down / mute key-downs, **swallows** them, moves the default output's
/// volume itself and draws its own HUD. The system never sees the key, so its corner
/// pill never shows. There is no public way to hide that pill and still let the key through.
///
/// **When the output has no volume we can set** (HDMI to the room TV, some aggregates),
/// the key goes through untouched, and macOS shows its own "can't change" indicator.
///
/// Steps are 1/16, the macOS default; ⌥⇧ gives 1/64, as it always did. Changes made
/// elsewhere (the menu bar slider, a headset's buttons) show no HUD. A CoreAudio
/// listener would also catch `CoreAudioManager` ducking the output for every dictation.
///
/// **While a meeting shares the computer's sound, the keys move the speaker, not the share.**
/// Zoom's *Share sound* (ticked on every share by `ZoomSharePrep`) makes the virtual
/// `ZoomAudioDevice` the default output and plays the call itself to the real speaker
/// that was the default before. Moving the default's volume then changed only what the
/// room hears of the desktop, and the call stayed as loud as before (Victor, 2026-11-25:
/// *"apăs pe tasta de volum și Zoom-ul a rămas la fel"*). So the last real default is
/// remembered (a CoreAudio listener, no polling) and the keys go there while a meeting
/// loopback holds the default. See `VolumeKeyPolicy.target`.
///
/// Off with `defaults write ro.victorrentea.macos-addons VolumeHUDEnabled -bool NO`
/// plus a restart. Test hook: `GET /test/volume-hud?level=0.5&muted=0`.
final class VolumeHUD {

    static let enabledKey = "VolumeHUDEnabled"

    private var tapPort: CFMachPort?
    /// The last target this class set and what the device read back; some devices
    /// round 1/16 to their own hardware steps, and continuing from the read-back would
    /// get stuck on them. Touched only on the tap thread.
    private var lastSet: (device: AudioDeviceID, wanted: Float, readBack: Float)?
    private var panel: VolumeHUDPanel?
    private var hideWork: DispatchWorkItem?
    /// The last default output that was a real device, not a meeting loopback. Guarded by `realLock`.
    private var lastRealOutput: AudioDeviceID?
    private let realLock = NSLock()
    private let defaultWatchQueue = DispatchQueue(label: "ro.victorrentea.macos-addons.volume-hud", qos: .utility)

    func start() {
        let stored = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool
        guard stored ?? true else {
            overlayInfo("🔊 Volume HUD off (\(Self.enabledKey) = NO)")
            return
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << VolumeKeyPolicy.systemDefinedType),
            callback: { _, type, event, userInfo in
                let me = Unmanaged<VolumeHUD>.fromOpaque(userInfo!).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            overlayError("VolumeHUD: could not create HID tap — check Accessibility")
            return
        }
        tapPort = tap
        watchDefaultOutput()
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "VolumeHUD"
        thread.start()
        overlayInfo("🔊 Volume HUD on: volume keys taken over, HUD at the bottom centre")
    }

    // MARK: - Real output, remembered

    private func watchDefaultOutput() {
        noteDefaultOutput()
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &addr, defaultWatchQueue) { [weak self] _, _ in
                self?.noteDefaultOutput()
            }
        if status != noErr { overlayError("VolumeHUD: could not watch the default output (OSStatus \(status))") }
    }

    private func noteDefaultOutput() {
        guard let id = SystemOutputVolume.defaultOutputDevice(),
              !VolumeKeyPolicy.isMeetingLoopback(BluetoothOutput.deviceName(id)) else { return }
        realLock.lock(); lastRealOutput = id; realLock.unlock()
    }

    /// The device the keys should move: the default output, unless a meeting loopback holds it.
    private func targetDevice() -> AudioDeviceID? {
        guard let def = SystemOutputVolume.defaultOutputDevice() else { return nil }
        let defName = BluetoothOutput.deviceName(def)
        guard VolumeKeyPolicy.isMeetingLoopback(defName) else { return def }
        realLock.lock(); let remembered = lastRealOutput; realLock.unlock()
        let present = BluetoothOutput.outputDevices().map { (id: $0.id, name: $0.name) }
        return VolumeKeyPolicy.target(defaultDevice: def, defaultName: defName,
                                      remembered: remembered, present: present)
    }

    // MARK: - Tap thread

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = tapPort { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == VolumeKeyPolicy.systemDefinedType,
              let ns = NSEvent(cgEvent: event), ns.type == .systemDefined,
              let key = VolumeKeyPolicy.key(subtype: Int(ns.subtype.rawValue), data1: ns.data1)
        else { return Unmanaged.passUnretained(event) }

        // The key-up of a key whose key-down we swallowed: macOS does nothing with it alone.
        guard key.isDown else { return Unmanaged.passUnretained(event) }

        let flags = event.flags.union(CGEventSource.flagsState(.combinedSessionState))
        let fine = flags.contains(.maskAlternate) && flags.contains(.maskShift)
        guard let shown = apply(key.kind, fine: fine) else {
            return Unmanaged.passUnretained(event)   // let macOS deal with it
        }
        DispatchQueue.main.async { [weak self] in self?.show(level: shown.level, muted: shown.muted) }
        return nil
    }

    /// Moves the output the call is heard on; nil when it has no volume we can set.
    private func apply(_ kind: VolumeKeyPolicy.Kind, fine: Bool) -> (level: Float, muted: Bool)? {
        guard let device = targetDevice(),
              let current = SystemOutputVolume.get(device: device) else { return nil }
        let muted = SystemOutputVolume.isMuted(device: device) ?? false

        if kind == .mute {
            // A device with no mute switch is muted by macOS at volume 0; leave that to macOS.
            guard SystemOutputVolume.setMuted(!muted, device: device) else { return nil }
            return (VolumeKeyPolicy.quantize(current, steps: 16), !muted)
        }

        let base: Float
        if let last = lastSet, last.device == device, abs(last.readBack - current) <= 0.001 {
            base = last.wanted
        } else {
            base = current
        }
        let wanted = VolumeKeyPolicy.next(from: base, up: kind == .up, fine: fine)
        guard SystemOutputVolume.set(wanted, device: device) else { lastSet = nil; return nil }
        lastSet = (device, wanted, SystemOutputVolume.get(device: device) ?? wanted)

        // macOS mutes at 0 and unmutes on the way back up; so does this.
        let shouldMute = wanted <= 0.001
        if shouldMute != muted { SystemOutputVolume.setMuted(shouldMute, device: device) }
        return (wanted, shouldMute || (muted && SystemOutputVolume.isMuted(device: device) == true))
    }

    // MARK: - Main thread

    /// Shows the HUD at `level` (0…1), restarting its 1.5 s on screen. Also the test hook.
    func show(level: Float, muted: Bool) {
        let screen = Self.screenUnderPointer()
        let hud = panel ?? VolumeHUDPanel()
        panel = hud
        hud.update(level: level, muted: muted)
        hud.place(on: screen)
        hideWork?.cancel()
        hud.alphaValue = 1
        hud.orderFrontRegardless()
        let work = DispatchWorkItem { [weak hud] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                hud?.animator().alphaValue = 0
            }, completionHandler: { hud?.orderOut(nil) })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func stateJSON() -> String {
        let level = SystemOutputVolume.get().map { String(format: "%.4f", $0) } ?? "null"
        let muted = SystemOutputVolume.isMuted().map { $0 ? "true" : "false" } ?? "null"
        let visible = (panel?.isVisible ?? false) && (panel?.alphaValue ?? 0) > 0
        return "{\"tap\":\(tapPort != nil),\"level\":\(level),\"muted\":\(muted),\"visible\":\(visible),"
            + "\"frame\":\"\(panel.map { NSStringFromRect($0.frame) } ?? "")\"}"
    }

    private static func screenUnderPointer() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.physical.first { NSMouseInRect(p, $0.frame, false) }
            ?? NSScreen.main ?? AppDelegate.findRetinaScreen()
    }
}

/// The decisions, without a tap or a device.
enum VolumeKeyPolicy {

    /// `NX_SYSDEFINED`: media keys come as this event type, not as keyDown.
    static let systemDefinedType: UInt32 = 14
    /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS`.
    static let auxControlButtons = 8

    enum Kind { case up, down, mute }

    /// data1 = key code in the high 16 bits, state in bits 8–15 (0x0A down, 0x0B up).
    static func key(subtype: Int, data1: Int) -> (kind: Kind, isDown: Bool)? {
        guard subtype == auxControlButtons else { return nil }
        let kind: Kind
        switch (data1 & 0xFFFF_0000) >> 16 {
        case 0: kind = .up        // NX_KEYTYPE_SOUND_UP
        case 1: kind = .down      // NX_KEYTYPE_SOUND_DOWN
        case 7: kind = .mute      // NX_KEYTYPE_MUTE
        default: return nil
        }
        switch (data1 & 0xFF00) >> 8 {
        case 0x0A: return (kind, true)
        case 0x0B: return (kind, false)
        default: return nil
        }
    }

    /// Virtual devices a meeting app makes the default output to capture the computer's
    /// sound for a share; the call itself plays elsewhere.
    static let meetingLoopbacks = ["ZoomAudioDevice", "Microsoft Teams Audio"]

    static func isMeetingLoopback(_ name: String) -> Bool {
        meetingLoopbacks.contains { name.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// Where a volume key goes. A real default output: itself. A meeting loopback: the
    /// last real default if it is still connected, else the best device on the router's
    /// ladder (JBL, Bose…), else the built-in speakers, else the loopback as before.
    static func target(defaultDevice: AudioDeviceID, defaultName: String,
                       remembered: AudioDeviceID?,
                       present: [(id: AudioDeviceID, name: String)]) -> AudioDeviceID {
        guard isMeetingLoopback(defaultName) else { return defaultDevice }
        let real = present.filter { !isMeetingLoopback($0.name) && !OutputRouterPolicy.isBlocked($0.name) }
        if let r = remembered, real.contains(where: { $0.id == r }) { return r }
        if let best = OutputRouterPolicy.best(of: real.map(\.name)),
           let hit = real.first(where: { $0.name == best }) { return hit.id }
        if let builtIn = real.first(where: { $0.name.localizedCaseInsensitiveContains("MacBook") }) { return builtIn.id }
        return defaultDevice
    }

    static func quantize(_ v: Float, steps: Float) -> Float {
        min(1, max(0, (v * steps).rounded() / steps))
    }

    /// One step from `level`, snapped to the grid, so a volume set elsewhere to 0.53
    /// lands on 9/16 rather than drifting as 0.5925.
    static func next(from level: Float, up: Bool, fine: Bool) -> Float {
        let steps: Float = fine ? 64 : 16
        return quantize(level + (up ? 1 : -1) / steps, steps: steps)
    }

    /// The classic speaker glyph for a level.
    static func symbol(level: Float, muted: Bool) -> String {
        if muted || level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.08 { return "speaker.fill" }
        if level < 0.33 { return "speaker.wave.1.fill" }
        if level < 0.66 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}

/// The 200 × 200 rounded square of macOS 10.x–15 (speaker glyph and 16 blocks, 140 pt
/// above the bottom edge), dressed in the Liquid Glass of macOS 26: the material of
/// ⌘⇥ and of the system's brightness HUD (Victor, 2026-12-06: *"în același stil ca
/// cmd-tab… e cumva cu glass pe sub"*), tuned against that HUD itself. Before Tahoe,
/// the old dark frosted glass.
final class VolumeHUDPanel: NSPanel {

    private static let side: CGFloat = 200
    /// Tahoe's rounder corners, as on the ⌘⇥ switcher.
    private static let radius: CGFloat = 32
    private let icon = NSImageView()
    private let blocks = VolumeBlocksView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.side, height: Self.side),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        // Above a full-screen PowerPoint slide show, like the original.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]

        let frame = NSRect(x: 0, y: 0, width: Self.side, height: Self.side)
        let content = NSView(frame: frame)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: frame)
            glass.style = .clear
            Self.dressLikeSystemHUD(glass)
            glass.cornerRadius = Self.radius
            glass.contentView = content
            contentView = glass
            // Glass floats on a soft shadow, as the system's own HUDs do.
            hasShadow = true
        } else {
            let glass = NSVisualEffectView(frame: frame)
            glass.material = .hudWindow
            glass.appearance = NSAppearance(named: .vibrantDark)
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 18
            glass.layer?.masksToBounds = true
            glass.addSubview(content)
            contentView = glass
            hasShadow = false
        }

        // The speaker stays put and keeps one size whatever the level (Victor,
        // 2026-11-03): every glyph is drawn at its natural size (no scaling) on
        // one fixed canvas, the speaker body always at the same x — where the
        // three-wave glyph, centred, puts it, so all three arcs fit and fewer
        // waves only leave the right empty. See `canvasGlyph`.
        let c = Self.canvas
        icon.frame = NSRect(x: ((Self.side - c.size.width) / 2 - c.bodyX / 2).rounded(),
                            y: (Self.iconCentreY - c.size.height / 2).rounded(),
                            width: c.size.width, height: c.size.height)
        icon.imageScaling = .scaleNone
        // Label colours follow the glass: white on dark, black on light, like ⌘⇥.
        icon.contentTintColor = .labelColor
        content.addSubview(icon)

        blocks.frame = NSRect(x: 20, y: 36, width: Self.side - 40, height: 8)
        content.addSubview(blocks)
    }

    /// The glass of the system brightness HUD, matched on the same striped backdrop
    /// (2026-12-06): neither public style comes close, both blur the background into a
    /// smear. Private variant 6 has its light blur and the lensing at the rim, but lifts
    /// the blacks to mid grey; a solid grey tint sets that floor (its alpha is ignored),
    /// and white 0.28 gives what the system HUD gives: blacks 30 → 34, whites 255 → 206.
    /// The variant is private, so it is set only while AppKit still answers to it.
    @available(macOS 26.0, *)
    private static func dressLikeSystemHUD(_ glass: NSGlassEffectView) {
        guard glass.responds(to: NSSelectorFromString("set_variant:")) else { return }
        glass.setValue(6, forKey: "_variant")
        glass.tintColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 0.28, alpha: 1) : NSColor(white: 0.96, alpha: 1)
        }
    }

    /// Centre of the glyph's box: the middle of the area above the blocks.
    private static let iconCentreY: CGFloat = 122

    private static func glyph(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: "volume")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 80, weight: .medium))
    }

    /// The shared canvas: as wide as the three-wave glyph plus `bodyX`, the
    /// room the mute slash needs left of the speaker body (it sticks out on
    /// both sides; drawn from the left like the others, the body would jump).
    private static let canvas: (size: NSSize, bodyX: CGFloat) = {
        let names = ["speaker.fill", "speaker.wave.3.fill", "speaker.slash.fill"]
        let sizes = names.map { glyph($0)?.size ?? .zero }
        let bodyX = max(0, ceil((sizes[2].width - sizes[0].width) / 2))
        let w = ceil(bodyX + max(sizes[1].width, sizes[2].width - bodyX))
        return (NSSize(width: w, height: ceil(sizes.map(\.height).max() ?? 100)), bodyX)
    }()

    /// `name` drawn on the canvas: body at `bodyX`, vertically centred; the
    /// slash centred on the plain speaker's body.
    private static func canvasGlyph(_ name: String) -> NSImage? {
        guard let g = glyph(name) else { return nil }
        let c = canvas
        var x = c.bodyX
        if name == "speaker.slash.fill", let plain = glyph("speaker.fill") {
            x += ((plain.size.width - g.size.width) / 2).rounded()
        }
        let out = NSImage(size: c.size, flipped: false) { _ in
            g.draw(at: NSPoint(x: x, y: ((c.size.height - g.size.height) / 2).rounded()),
                   from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        out.isTemplate = true
        return out
    }

    func update(level: Float, muted: Bool) {
        icon.image = Self.canvasGlyph(VolumeKeyPolicy.symbol(level: level, muted: muted))
        blocks.level = muted ? 0 : CGFloat(level)
    }

    func place(on screen: NSScreen) {
        let f = screen.frame
        setFrameOrigin(NSPoint(x: f.midX - Self.side / 2, y: f.minY + 140))
    }
}

/// 16 blocks with 2 pt gaps; a block partly lit in quarters, for the ⌥⇧ 1/64 steps.
final class VolumeBlocksView: NSView {

    var level: CGFloat = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let n = 16, gap: CGFloat = 2
        let w = (bounds.width - gap * CGFloat(n - 1)) / CGFloat(n)
        for i in 0..<n {
            let r = NSRect(x: CGFloat(i) * (w + gap), y: 0, width: w, height: bounds.height)
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
            let lit = min(1, max(0, level * CGFloat(n) - CGFloat(i)))
            let quarters = (lit * 4).rounded() / 4
            guard quarters > 0 else { continue }
            NSColor.labelColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: w * quarters, height: r.height),
                         xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}
