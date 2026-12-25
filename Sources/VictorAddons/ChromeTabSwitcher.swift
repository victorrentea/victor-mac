import AppKit

/// ⌥Tab in Chrome → a ⌘Tab-style strip of the recently used tabs.
///
/// The glue between three things that live on three threads: the event tap
/// (which must be told *synchronously* whether a key is swallowed), the Chrome
/// extension's list arriving on `ChromeBridge`'s queue, and the strip on the
/// main thread. The rules are `ChromeTabSwitcherPolicy`; this class only holds
/// its state under a lock and carries out what it decides.
///
/// **Why not in Chrome.** An extension cannot bind a Tab chord at all, cannot see ⌥
/// being released, and anything it draws lives in a page — so not over the
/// address bar, a `chrome://` page or a PDF. The tap sees the key before Chrome
/// does, wherever the focus is.
///
/// **It works from any app.** With Victor's Chrome in front it is ⌘Tab among
/// its tabs; from anywhere else — another app, or a Chrome that is not his
/// (Playwright, another profile: the extension reports its own windows
/// unfocused) — it starts on Chrome's current tab and brings Chrome forward.
///
/// **When it steps aside.** No extension on the line (Chrome not running), or
/// Chrome in front with a single tab: the key goes through untouched.
final class ChromeTabSwitcher {
    private let lock = NSLock()
    private var policy = ChromeTabSwitcherPolicy()
    private var snapshot: [ChromeTabSwitcherPolicy.Tab] = []
    private var chromeFocused = false
    /// Page thumbnails by tab id, base64 JPEG, as the extension takes them.
    /// A tab that has not been in front since Chrome started has none.
    private var thumbs: [Int: String] = [:]
    /// Bumped per gesture so a reveal timer from an earlier one does nothing.
    private var generation = 0

    private weak var bridge: ChromeBridge?
    @MainActor private lazy var overlay = ChromeTabSwitcherOverlay()

    init(bridge: ChromeBridge) {
        self.bridge = bridge
        bridge.onTabs = { [weak self] tabs, focused in self?.update(tabs: tabs, focused: focused) }
        bridge.onTabThumb = { [weak self] id, jpeg in self?.update(thumb: jpeg, of: id) }
    }

    private func update(thumb: String, of id: Int) {
        lock.lock()
        thumbs[id] = thumb
        // Closed tabs never say goodbye here; keep the pile bounded.
        if thumbs.count > 80 {
            let live = Set(snapshot.map(\.id) + policy.tabs.map(\.id) + [id])
            thumbs = thumbs.filter { live.contains($0.key) }
        }
        // The photo of "where I am" is taken as ⌥Tab goes down and lands a
        // moment after the strip is drawn: redraw with it.
        let redraw: [ChromeTabSwitcherPolicy.Effect] = policy.revealed && policy.tabs.contains { $0.id == id }
            ? [.show(tabs: policy.tabs, index: policy.index)] : []
        lock.unlock()
        run(redraw)
    }

    private func update(tabs: [ChromeTabSwitcherPolicy.Tab], focused: Bool) {
        lock.lock()
        snapshot = tabs
        chromeFocused = focused
        lock.unlock()
    }

    // MARK: From the tap's thread

    /// A keyDown or keyUp. True = swallow it.
    func key(down: Bool, keyCode: Int, flags: CGEventFlags, frontmostBundleId: String?) -> Bool {
        lock.lock()
        if !policy.isActive, ChromeTabSwitcherPolicy.blocksControlTab(
            keyCode,
            control: flags.contains(.maskControl),
            otherModifiers: flags.contains(.maskCommand) || flags.contains(.maskAlternate),
            chromeInFront: frontmostBundleId == OfficialChrome.bundleID) {
            lock.unlock()
            return true
        }
        if !down {
            let swallow = policy.swallowsKeyUp()
            lock.unlock()
            return swallow
        }
        let result = policy.keyDown(
            keyCode,
            held: flags.contains(.maskAlternate),
            shift: flags.contains(.maskShift),
            otherModifiers: flags.contains(.maskCommand) || flags.contains(.maskControl),
            chromeInFront: chromeFocused && frontmostBundleId == OfficialChrome.bundleID,
            snapshot: snapshot)
        lock.unlock()
        run(result.effects)
        return result.swallow
    }

    func flagsChanged(option: Bool) {
        guard !option else { return }
        lock.lock()
        let effects = policy.modifierReleased()
        lock.unlock()
        run(effects)
    }

    // MARK: Without a keyboard — `GET /test/tab-switcher?do=…`

    /// Plays one step of the gesture as the keys would, so the whole path —
    /// policy, strip, the message to Chrome — can be exercised by an agent
    /// without taking the keyboard. Answers with the state afterwards.
    func test(_ action: String) -> String {
        // `key-*`: the real thing — the keys are posted at the HID level by this
        // app (which holds Accessibility; an agent's shell does not) and come
        // back through the tap like a hand's. The only way to check that the
        // tap gets ⌥Tab before Chrome does. Takes the keyboard: run it under
        // `hands-off`, with Chrome in front.
        if action.hasPrefix("key-") {
            Self.post(String(action.dropFirst(4)))
            Thread.sleep(forTimeInterval: 0.3)
        }
        lock.lock()
        var effects: [ChromeTabSwitcherPolicy.Effect] = []
        switch action {
        case "tab", "shift-tab", "tab-outside":
            effects = policy.keyDown(ChromeTabSwitcherPolicy.tab, held: true, shift: action == "shift-tab",
                                     otherModifiers: false, chromeInFront: action != "tab-outside", snapshot: snapshot).effects
        case "close":
            effects = policy.keyDown(ChromeTabSwitcherPolicy.w, held: true, shift: false,
                                     otherModifiers: false, chromeInFront: true, snapshot: snapshot).effects
        case "release": effects = policy.modifierReleased()
        case "esc": effects = policy.end()
        default: break
        }
        let state: [String: Any] = [
            "chromeFocused": chromeFocused,
            "snapshot": snapshot.map { ["id": $0.id, "title": $0.title, "iconBytes": $0.icon?.count ?? 0,
                                    "thumbBytes": thumbs[$0.id]?.count ?? 0] },
            "active": policy.isActive,
            "revealed": policy.revealed,
            "index": policy.index,
            "strip": policy.tabs.map(\.title),
        ]
        lock.unlock()
        run(effects, test: true)
        let data = (try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static func post(_ what: String) {
        let source = CGEventSource(stateID: .hidSystemState)
        func option(_ down: Bool) {
            guard let e = CGEvent(source: source) else { return }
            e.type = .flagsChanged
            e.setIntegerValueField(.keyboardEventKeycode, value: 58)
            e.flags = down ? .maskAlternate : []
            e.post(tap: .cghidEventTap)
        }
        func tab() {
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 48, keyDown: down) else { return }
                e.flags = .maskAlternate
                e.post(tap: .cghidEventTap)
                usleep(20_000)
            }
        }
        switch what {
        case "hold": option(true); usleep(30_000); tab()
        case "tab": tab()
        case "release": option(false)
        case "control-tab":         // must do nothing in Chrome: `blocksControlTab`
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 48, keyDown: down) else { return }
                e.flags = .maskControl
                e.post(tap: .cghidEventTap)
                usleep(20_000)
            }
        case "quick": option(true); usleep(30_000); tab(); usleep(30_000); option(false)
        default: break
        }
    }

    // MARK: Effects

    private func run(_ effects: [ChromeTabSwitcherPolicy.Effect], test: Bool = false) {
        guard !effects.isEmpty else { return }
        for effect in effects {
            switch effect {
            case .armReveal:
                bridge?.sendTabCommand("tabs-capture", id: 0)
                lock.lock()
                generation += 1
                let mine = generation
                lock.unlock()
                DispatchQueue.main.asyncAfter(deadline: .now() + ChromeTabSwitcherPolicy.revealDelay) { [weak self] in
                    guard let self else { return }
                    self.lock.lock()
                    let due = self.generation == mine ? self.policy.revealDue() : []
                    self.lock.unlock()
                    self.run(due, test: test)
                }
            case .show(let tabs, let index):
                lock.lock()
                let shots = thumbs.filter { id, _ in tabs.contains { $0.id == id } }
                lock.unlock()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.overlay.onHover = { [weak self] i in self?.pointer(i, click: false) }
                    self.overlay.onClick = { [weak self] i in self?.pointer(i, click: true) }
                    self.overlay.onClose = { [weak self] i in
                        guard let self else { return }
                        self.lock.lock()
                        let effects = self.policy.close(i)
                        self.lock.unlock()
                        self.run(effects)
                    }
                    self.overlay.show(tabs: tabs, thumbs: shots, index: index, forTest: test)
                }
            case .hide:
                DispatchQueue.main.async { [weak self] in self?.overlay.hide() }
            case .activate(let id):
                bridge?.sendTabCommand("tab-activate", id: id)
                // The extension focuses the tab's window, which brings Chrome
                // forward by itself; this is the belt for a gesture that began
                // in another app. Off the main thread: with several Chromes
                // running, telling Victor's apart reads a process's argv.
                DispatchQueue.global(qos: .userInitiated).async {
                    OfficialChrome.runningApp()?.activate(options: [])
                }
            case .close(let id):
                bridge?.sendTabCommand("tab-close", id: id)
            }
        }
    }

    private func pointer(_ i: Int, click: Bool) {
        lock.lock()
        let effects = click ? policy.click(i) : policy.hover(i)
        lock.unlock()
        run(effects)
    }
}
