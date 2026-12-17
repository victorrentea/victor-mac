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

    /// ⌘-pick: a slide show of that deck, starting on that slide. `go to slide`
    /// on a running show's view answers -50 (measured 2026-12-17), so the show is
    /// started there instead: the range set to that slide…the end, run, and the
    /// deck's own settings put back at once (they are saved in the file). Returns
    /// the slide the show is on.
    static func presentScript(deck: String, slide: Int) -> String {
        """
        with timeout of 15 seconds
          tell application "Microsoft PowerPoint"
            repeat with i from 1 to count of document windows
              set vWin to document window i
              if full name of presentation of vWin is \(quoted(deck)) then
                set vPres to presentation of vWin
                set vSlide to \(slide)
                set vCount to count of slides of vPres
                if vSlide > vCount then set vSlide to vCount
                set vSet to slide show settings of vPres
                set vRange to range type of vSet
                set vFrom to starting slide of vSet
                set vTo to ending slide of vSet
                set range type of vSet to slide show range
                set starting slide of vSet to vSlide
                set ending slide of vSet to vCount
                set vShow to run slide show vSet
                try
                  set starting slide of vSet to vFrom
                  set ending slide of vSet to vTo
                  set range type of vSet to vRange
                end try
                return (slide index of slide of slideshow view of vShow) as text
              end if
            end repeat
            return "no window"
          end tell
        end timeout
        """
    }

    /// What the read-back says about the jump.
    static func verdict(landed: Int, wanted: Int, deck: String) -> (ok: Bool, message: String) {
        landed == wanted ? (true, "at slide \(landed) of \(deck)")
                         : (false, "wanted slide \(wanted), landed on \(landed) of \(deck)")
    }

    /// Opens the deck at `path` and shows slide `slide` (1-based). Waits for the
    /// deck to load (60 s at most), in short steps on its own queue.
    /// `present`: then a slide show from that slide (`presentScript`).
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
                    let show = AppleScriptRunner.runDetailed(presentScript(deck: name, slide: slide), timeout: 17)
                    guard let shown = show.output.flatMap({ Int($0) }) else {
                        let why = [show.error, show.output].compactMap { $0 }.first { !$0.isEmpty } ?? "no answer"
                        return finish(false, "slide show of \(name) not started: \(why)")
                    }
                    let s = verdict(landed: shown, wanted: slide, deck: name)
                    return finish(s.ok, "slide show " + s.message)
                }
                last = [r.error, r.output].compactMap { $0 }.first { !$0.isEmpty } ?? last
            }
            if Date() > deadline { return finish(false, "gave up on \(path): \(last)") }
            queue.asyncAfter(deadline: .now() + 0.3, execute: step)
        }
        queue.async {
            guard FileManager.default.fileExists(atPath: path) else { return finish(false, "no such file: \(path)") }
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: powerPointBundle) else {
                return finish(false, "PowerPoint is not installed")
            }
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: powerPointBundle).isEmpty
            let target = (running ? openName() : nil) ?? path
            NSWorkspace.shared.open([URL(fileURLWithPath: target)], withApplicationAt: app,
                                    configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { overlayError("🔍 slide search: opening \(target): \(error.localizedDescription)") }
            }
            step()
        }
    }
}
