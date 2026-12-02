import Cocoa

/// 📸 The "Group Photo" reminder pill (bottom-left), with a **Dismiss** button
/// whose background the countdown fills — so it shows *when* the pill will go
/// away by itself, and a click takes it away now (Victor, 2026-12-02: *"the
/// group photo should have a dismiss … to show when it disappears by itself"*).
/// It used to ride the shared click-through `StatusBanner` for 12 s, with no
/// way to wave it off and no sign of how long it had left.
///
/// Still presence-gated like before: queued while Victor is away from the Mac
/// and revealed on the first input (any key, not just the mouse — see
/// `StatusBanner.checkPresence`), with the same Pop. The countdown pauses while
/// the cursor rests on the pill, like every countdown pill.
final class GroupPhotoPrompt {
    static let text = "📸 Group Photo"
    /// Un-hovered seconds before it leaves on its own.
    static let visibleFor: TimeInterval = 30

    private let screensProvider: () -> [NSScreen]
    private var banner: BottomLeftBanner?
    private var presenceTimer: Timer?
    private var presenceWaitStartedAt: CFTimeInterval = 0
    private var lastMousePosition: NSPoint?

    init(screensProvider: @escaping () -> [NSScreen]) {
        self.screensProvider = screensProvider
    }

    var isVisible: Bool { banner?.isVisible ?? false }

    /// Show on the next sign of life from the Mac. A second call while one is
    /// up or pending restarts it.
    func showOnPresence() {
        dismiss(animated: false)
        lastMousePosition = NSEvent.mouseLocation
        presenceWaitStartedAt = CACurrentMediaTime()
        let t = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.checkPresence() }
        RunLoop.main.add(t, forMode: .common)
        presenceTimer = t
    }

    func dismiss(animated: Bool = true) {
        presenceTimer?.invalidate(); presenceTimer = nil
        guard let b = banner else { return }
        banner = nil
        if animated { b.dismissSinking() } else { b.dismiss(animated: false) }
    }

    private func checkPresence() {
        let pos = NSEvent.mouseLocation
        defer { lastMousePosition = pos }
        let sawInput = UserInputAge.seconds() < (CACurrentMediaTime() - presenceWaitStartedAt)
        let mouseMoved = lastMousePosition.map { $0 != pos } ?? false
        guard sawInput || mouseMoved else { return }
        presenceTimer?.invalidate(); presenceTimer = nil
        reveal()
    }

    private func reveal() {
        let b = BottomLeftBanner(screensProvider: screensProvider, hoverable: true)
        banner = b
        // Only a click acts — the bottom-left corner is on the way to the Dock,
        // and resting there must not count as a decision.
        b.clickOnly = true
        b.onHover = { [weak self] in
            overlayInfo("📸 Group Photo dismissed (click)")
            self?.dismiss()
        }
        b.onHoverCountdownExpired = { [weak self] in
            overlayInfo("📸 Group Photo gone by itself / Dismiss pressed")
            self?.dismiss()
        }
        b.show(text: Self.text,
               hoverCountdown: Self.visibleFor,
               autoAction: .dismiss)
        StatusBannerSound.start?.play()
    }
}
