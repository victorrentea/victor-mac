import AppKit

/// 💬 The participants' words at the **bottom of a screen, left of the camera**: faint until
/// the pointer is on them, big and shared only after a click.
///
/// Third shape (2026-12-16). Victor: *"put a break when they stop talking … hit
/// enter, a new line. Otherwise what they said a while ago stays on the screen for
/// too long … the same spirit [as Walkie Talkie's captions] … the lines line up
/// above and they vanish at some point"*, and *"the text would be showing very very
/// transparent on the bottom. If I hover my mouse, it becomes visible, and if I
/// click it, it scales up to take the bottom of the screen, so everyone then sees
/// it. Only when I click it, the others get to see the live subtitles. If I click
/// it again, it goes back small."* (Before: one re-wrapped paragraph that grew, and
/// was shared, on hover.)
///
/// - **The drawing is `LiveCaptionBand.TickerView`**, its `conversation` style:
///   up to two lines rolling up, letters fading in, corrections swapped in. A
///   pause (`SpeechPauses`) starts a line; each line leaves `readTime` after its
///   own last word, even while the talk goes on below it.
/// - **Small**: `faint` opacity, out of the share (`sharingType` `.none`; Zoom
///   honours it, checked for 👤 `FaceShadow` on 2026-12-10). Pointer on it: solid,
///   still small, still private, and nothing leaves while it is being read.
/// - **Big** (a click): the same lines scaled up on solid black, in the
///   share (`.readOnly`). The last line stays up in silence, so there is always
///   something to click to make it small again.
/// - **Where** (same day, boxes Victor drew on the Retina): `smallSpot` ends where
///   👤 his camera begins (measured: 1170 pt of 1728), *"să nu cumva să intri în
///   zona în care e camera"*; `bigSpot` is further left and off the bottom edge.
/// - **Over every overlay**, Victor Effects' included (`level`).
/// - The panel takes clicks only while the pointer is on the text's backdrop;
///   everywhere else they go through.
final class CallCaptionsPill {
    static let style: LiveCaptionBand.Style = {
        var s = LiveCaptionBand.Style()
        s.fontSize = 19.5
        // Room for a correction to lengthen a line before it has to wrap.
        s.maxLineShare = 0.88
        s.maxLines = 2
        s.backdropColour = NSColor(calibratedWhite: 0.08, alpha: 0.65)
        // Twice the time to read it at 4 words a second (Victor, 2026-12-16).
        s.readMin = 2
        s.readPerWord = 0.5
        s.conversation = true
        // The engine's name above the text (2026-12-18).
        s.headroom = 13
        return s
    }()
    static let canvas = NSSize(width: 728, height: style.height.rounded(.up))
    /// Centre and bottom gap as shares of the screen, from Victor's boxes on the
    /// 1728 × 1117 Retina.
    struct Spot {
        let centre: CGFloat
        let bottom: CGFloat
    }
    static let smallSpot = Spot(centre: 805.5 / 1728, bottom: 0)
    static let bigSpot = Spot(centre: 596.0 / 1728, bottom: 94.0 / 1117)
    static let bigWidth: CGFloat = 1076.0 / 1728
    static let bigBackdrop = NSColor(calibratedWhite: 0, alpha: 1)
    /// Victor Effects goes up to + 7 (`EffectsLevel`, its 💬 sound captions).
    static let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)) + 8)
    static let faint: CGFloat = 0.25
    /// Lines stay this long after the pointer leaves them.
    static let afterHover: CFTimeInterval = 2
    /// Time constants of the opacity and of the growing.
    private static let fade: CGFloat = 0.08
    private static let grow: CGFloat = 0.07

    private let panel: NSPanel
    private let view = LiveCaptionBand.TickerView(style: CallCaptionsPill.style)
    /// A `CADisplayLink` (macOS 14; the words need 26 anyway).
    private var link: Any?
    private var lastTick: CFTimeInterval = 0
    private(set) var screen: NSScreen?
    /// `(ElevenLabs)` / `(Local)`, small above the lines, centred on the screen's middle.
    var tag: String? {
        get { view.label }
        set { view.label = newValue; view.needsDisplay = true }
    }
    private var base = 0
    /// 0 small … 1 big, eased.
    private var growth: CGFloat = 0
    private var scale: CGFloat { 1 + (bigScale - 1) * growth }
    private(set) var hovered = false
    private(set) var isBig = false
    /// `/test/call-captions?hover=1|0` stands in for the pointer; nil = the real one.
    var testHover: Bool?
    /// `/test/call-captions?capturable=1`: let `screencapture` see the small one too
    /// (only ever with `screen=ext`).
    var testCapturable = false { didSet { applySharing() } }

    init() {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.canvas),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = Self.level
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
        panel.alphaValue = 0
        panel.sharingType = .none
        view.canvas = Self.canvas
        view.onClick = { [weak self] in
            guard let self else { return }
            self.setBig(!self.isBig)
        }
    }

    // MARK: - State

    var isShown: Bool { link != nil }
    var isShared: Bool { panel.sharingType != .none }
    var frame: NSRect { backdropOnScreen ?? panel.frame }
    var lines: [String] { view.lineTexts }
    var opacity: CGFloat { panel.alphaValue }
    var fontSize: CGFloat { Self.style.fontSize * scale }

    private func applySharing() {
        panel.sharingType = isBig || testCapturable ? .readOnly : .none
    }

    func attach(to screen: NSScreen) { self.screen = screen }

    func detach() {
        stop()
        view.reset()
        base = 0
        setBig(false)
    }

    func setBig(_ big: Bool) {
        isBig = big
        // Made small: out of the share at once, before it has shrunk.
        applySharing()
    }

    func show(_ feed: CallCaptionsText.Feed) {
        // The engine (or a test) started over.
        if feed.base < base { view.reset(); base = 0 }
        view.dropHead(feed.base - base)
        base = feed.base
        // Laid out on the canvas, so the order of this and `start` does not matter.
        view.setWords(feed.words.map(\.text), committed: feed.committed,
                      breaks: feed.words.indices.filter { feed.words[$0].afterPause })
        if view.hasLines { start() }
    }

    // MARK: - The clock

    private func start() {
        guard #available(macOS 14, *), link == nil, screen != nil else { return }
        growth = isBig ? 1 : 0
        place()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        lastTick = 0
        let link = view.displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        if #available(macOS 14, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
        hovered = false
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.orderOut(nil)
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        defer { lastTick = now }
        guard lastTick > 0 else { return }
        let dt = CGFloat(min(now - lastTick, 1.0 / 20))
        let wasHovered = hovered
        hovered = testHover ?? (backdropOnScreen?.contains(NSEvent.mouseLocation) ?? false)
        if wasHovered, !hovered { view.holdUntil = now + Self.afterHover }
        if panel.ignoresMouseEvents == hovered { panel.ignoresMouseEvents = !hovered }
        view.hold = hovered ? .all : isBig ? .last : .none
        view.advance(dt: dt, now: now)
        guard !view.isBlank else { return stop() }

        let opacity: CGFloat = isBig || hovered ? 1 : Self.faint
        panel.alphaValue = ease(panel.alphaValue, to: opacity, dt: dt, tau: Self.fade, snap: 0.01)
        growth = ease(growth, to: isBig ? 1 : 0, dt: dt, tau: Self.grow, snap: 0.002)
        place()
    }

    private func ease(_ x: CGFloat, to goal: CGFloat, dt: CGFloat, tau: CGFloat, snap: CGFloat) -> CGFloat {
        let next = x + (goal - x) * (1 - exp(-dt / tau))
        return abs(goal - next) < snap ? goal : next
    }

    private var bigScale: CGFloat {
        guard let screen else { return 1 }
        return screen.frame.width * Self.bigWidth / Self.canvas.width
    }

    /// On its spot, the backdrop's bottom held still, so the block grows upward. The full frame: the Dock is on the left and hides.
    private func place() {
        guard let sf = screen?.frame else { return }
        let w = Self.canvas.width * scale, h = Self.canvas.height * scale
        let mix = { (a: CGFloat, b: CGFloat) in a + (b - a) * self.growth }
        let centre = sf.minX + sf.width * mix(Self.smallSpot.centre, Self.bigSpot.centre)
        let bottom = sf.minY + sf.height * mix(Self.smallSpot.bottom, Self.bigSpot.bottom)
        view.backdropColour = Self.style.backdropColour.blended(withFraction: growth, of: Self.bigBackdrop)
            ?? Self.bigBackdrop
        let y = bottom + (LiveCaptionBand.edgeGap - view.backdrop.minY) * scale
        let frame = NSRect(x: (centre - w / 2).rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
        if frame != panel.frame { panel.setFrame(frame, display: false) }
        // The engine's name sits exactly over the screen's middle (Victor, 2026-12-18).
        view.labelCentreX = (sf.midX - frame.minX) / scale
    }

    private var backdropOnScreen: NSRect? {
        guard isShown, view.hasLines, view.backdrop.width > 0 else { return nil }
        let b = view.backdrop, o = panel.frame.origin
        return NSRect(x: o.x + b.minX * scale, y: o.y + b.minY * scale, width: b.width * scale, height: b.height * scale)
    }
}
