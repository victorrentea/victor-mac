import AppKit

/// 🔍 A picked slide-search result → that deck open in PowerPoint, at that slide,
/// for editing — or, picked with ⌘ (⌘Return, ⌘click), a slide show started
/// on that slide (`present`). Moved here from powerpoint-addons' font bar
/// on 2026-12-12, quirks and all (`docs/victor-search.md`):
///
/// - a deck already open is matched by **file identity**, not by path (Google
///   Drive is both `~/My Drive` and `~/Library/CloudStorage/…`), and raised by
///   opening it again under the path PowerPoint has it — the one thing that
///   raises a window (`set index of window` is accepted and ignored);
/// - it is opened by **LaunchServices**, like a double click: AppleScript's
///   `open` makes sandboxed PowerPoint ask for access to the file;
/// - `first presentation whose full name is …` answers the wrong deck, so the
///   script loops over the document windows.
///
/// AppleScript goes through `AppleScriptRunner` (osascript), under the same
/// Automation › Microsoft PowerPoint grant 💾 `PowerPointDeck` already uses.
enum SlideNavigator {
    static let powerPointBundle = "com.microsoft.Powerpoint"
    private static let queue = DispatchQueue(label: "slide-search.navigate")

    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static let openDecksScript = """
        if application "Microsoft PowerPoint" is not running then return ""
        with timeout of 5 seconds
          tell application "Microsoft PowerPoint"
            set vNames to full name of every presentation
          end tell
        end timeout
        set AppleScript's text item delimiters to linefeed
        set vJoined to vNames as text
        set AppleScript's text item delimiters to ""
        return vJoined
        """

    /// The window of that deck, in normal view, at that slide (the last one if
    /// the deck is shorter); hidden slides too. Returns where it landed.
    /// Names clash with PowerPoint's terms: every variable is v-something.
    static func goToSlideScript(deck: String, slide: Int) -> String {
        """
        with timeout of 10 seconds
          tell application "Microsoft PowerPoint"
            repeat with i from 1 to count of document windows
              set vWin to document window i
              if full name of presentation of vWin is \(quoted(deck)) then
                set vSlide to \(slide)
                set vCount to count of slides of presentation of vWin
                if vSlide > vCount then set vSlide to vCount
                if view type of vWin is not normal view then set view type of vWin to normal view
                go to slide (view of vWin) number vSlide
                return (slide index of slide of view of vWin) as text
              end if
            end repeat
            return "no window"
          end tell
        end timeout
        """
    }

    /// ⌘-pick, step 1: PowerPoint to the front, answering which deck is active.
    /// The show is then started by **his own ⌘Return** (`KeySimulator.cmdReturn`),
    /// not by AppleScript: `run slide show` (used until 2026-12-17) put the show
    /// on the screen above, mirrored, unlike the show he starts by hand — the
    /// keystroke gets PowerPoint's own placement (Presenter View and all).
    static let frontDeckScript = """
        with timeout of 5 seconds
          tell application "Microsoft PowerPoint"
            activate
            return full name of active presentation
          end tell
        end timeout
        """

    /// ⌘-pick, step 2: the slide the running show is on, or nothing yet.
    static let showSlideScript = """
        with timeout of 5 seconds
          tell application "Microsoft PowerPoint"
            if (count of slide show windows) is 0 then return "none"
            return (slide index of slide of slideshow view of slide show window 1) as text
          end tell
        end timeout
        """

    /// ⌘-pick on a deck already at `slide` in normal view: once it is the active
    /// deck of a frontmost PowerPoint and no key is held (he is still on the ⌘ of
    /// ⌘Return), press ⌘Return — PowerPoint's "play from current slide" — and
    /// read back where the show is.
    private static func presentByKeystroke(deck: String, slide: Int,
                                           finish: @escaping (Bool, String) -> Void) {
        let deadline = Date().addingTimeInterval(5)
        var front = false
        while Date() < deadline {
            let active = AppleScriptRunner.runDetailed(frontDeckScript, timeout: 6).output ?? ""
            let frontmost = DispatchQueue.main.sync {
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == powerPointBundle
            }
            if frontmost && active == deck { front = true; break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard front else { return finish(false, "slide show of \(deck) not started: PowerPoint did not come to the front on it") }
        KeySimulator.waitForModifiersReleased(timeout: 3)
        Thread.sleep(forTimeInterval: 0.15)
        KeySimulator.cmdReturn()
        let showDeadline = Date().addingTimeInterval(8)
        var last = "no slide show window"
        while Date() < showDeadline {
            Thread.sleep(forTimeInterval: 0.3)
            let r = AppleScriptRunner.runDetailed(showSlideScript, timeout: 6)
            if let shown = r.output.flatMap({ Int($0) }) {
                let v = verdict(landed: shown, wanted: slide, deck: deck)
                return finish(v.ok, "slide show " + v.message)
            }
            last = [r.error, r.output].compactMap { $0 }.first { !$0.isEmpty } ?? last
        }
        finish(false, "slide show of \(deck) not started after ⌘Return: \(last)")
    }

    /// What the read-back says about the jump.
    static func verdict(landed: Int, wanted: Int, deck: String) -> (ok: Bool, message: String) {
        landed == wanted ? (true, "at slide \(landed) of \(deck)")
                         : (false, "wanted slide \(wanted), landed on \(landed) of \(deck)")
    }

    /// Opens the deck at `path` and shows slide `slide` (1-based). Waits for the
    /// deck to load (60 s at most), in short steps on its own queue.
    /// `present`: then a slide show from that slide, by ⌘Return (`presentByKeystroke`).
    /// `done(landed, message)` on the main queue: landed on that slide?
    static func goTo(path: String, slide: Int, present: Bool = false, done: @escaping (Bool, String) -> Void) {
        func finish(_ ok: Bool, _ message: String) { DispatchQueue.main.async { done(ok, message) } }
        func openName() -> String? {
            let names = AppleScriptRunner.runDetailed(openDecksScript, timeout: 8).output ?? ""
            return SlideSearch.openDeck(names.components(separatedBy: "\n"), matching: path)
        }
        let deadline = Date().addingTimeInterval(60)
        var last = "PowerPoint has not opened it"
        func step() {
            if let name = openName() {
                let r = AppleScriptRunner.runDetailed(goToSlideScript(deck: name, slide: slide), timeout: 12)
                if let at = r.output.flatMap({ Int($0) }) {
                    let v = verdict(landed: at, wanted: slide, deck: name)
                    guard present else { return finish(v.ok, v.message) }
                    guard v.ok else { return finish(false, v.message) }
                    return presentByKeystroke(deck: name, slide: slide, finish: finish)
                }
                last = [r.error, r.output].compactMap { $0 }.first { !$0.isEmpty } ?? last
            }
            if Date() > deadline { return finish(false, "gave up on \(path): \(last)") }
            queue.asyncAfter(deadline: .now() + 0.3, execute: step)
        }
        queue.async {
            guard launch(path: path, finish: finish) else { return }
            step()
        }
    }

    /// LaunchServices opens `path` in PowerPoint — under the path PowerPoint
    /// already has it by, if open, which is what raises its window. False (and
    /// `finish` called) when there is nothing to open. On `queue`.
    private static func launch(path: String, finish: (Bool, String) -> Void) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { finish(false, "no such file: \(path)"); return false }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: powerPointBundle) else {
            finish(false, "PowerPoint is not installed"); return false
        }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: powerPointBundle).isEmpty
        let names = running ? (AppleScriptRunner.runDetailed(openDecksScript, timeout: 8).output ?? "") : ""
        let target = SlideSearch.openDeck(names.components(separatedBy: "\n"), matching: path) ?? path
        NSWorkspace.shared.open([URL(fileURLWithPath: target)], withApplicationAt: app,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { overlayError("🔍 slide search: opening \(target): \(error.localizedDescription)") }
        }
        return true
    }

    /// A deck picked by its name: open (or raised) where it was left, no slide chosen.
    static func open(path: String, done: @escaping (Bool, String) -> Void) {
        queue.async {
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            guard launch(path: path, finish: { ok, m in DispatchQueue.main.async { done(ok, m) } }) else { return }
            DispatchQueue.main.async { done(true, "opened \(name)") }
        }
    }
}
