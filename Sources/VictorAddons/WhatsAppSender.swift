import AppKit
import ApplicationServices

/// 💬→📱 Sends one WhatsApp message through the Mac **desktop app**, with no LLM and no
/// synthetic keystroke: `whatsapp://send?phone=…&text=…` makes WhatsApp itself resolve the
/// number and prefill the message box, then this presses its Send button through the
/// Accessibility API — the one grant a script run by an agent or by launchd does not have,
/// and this app does. Called by `wa-desktop` (victor-skills-private/skills/whatsapp-web)
/// for `wa-later`'s scheduled messages. See docs/whatsapp-send.md.
enum WhatsAppSender {
    static let bundleId = "net.whatsapp.WhatsApp"
    // Accessibility identifiers of WhatsApp 26.49 (read with `GET /test/whatsapp/ax`).
    private static let composerId = "ChatBar_ComposerTextView"
    private static let headerId = "NavigationBar_HeaderViewButton"
    private static let bubbleId = "WAMessageBubbleTableViewCell"

    struct Outcome {
        let ok: Bool
        let detail: String
        var json: String {
            let escaped = detail.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            return "{\"ok\":\(ok),\"detail\":\"\(escaped)\"}"
        }
    }

    /// One send at a time: two deep links racing would put one text into the other's chat.
    private static let lock = NSLock()

    // MARK: - Send

    /// Blocking: ~2 s with WhatsApp running, up to ~90 s when it has to be started first.
    /// Never call on the main thread.
    static func send(phone: String, text: String) -> Outcome {
        let digits = phone.filter(\.isNumber)
        guard digits.count >= 9, digits.count <= 15 else { return Outcome(ok: false, detail: "bad phone: \(phone)") }
        let wanted = normalise(text)
        guard !wanted.isEmpty else { return Outcome(ok: false, detail: "empty text") }
        guard AXIsProcessTrusted() else { return Outcome(ok: false, detail: "Victor Mac has no Accessibility permission") }
        guard lock.try() else { return Outcome(ok: false, detail: "another send is in progress") }
        defer { lock.unlock() }

        var comps = URLComponents()
        comps.scheme = "whatsapp"; comps.host = "send"
        comps.queryItems = [URLQueryItem(name: "phone", value: digits), URLQueryItem(name: "text", value: text)]
        // URLComponents leaves "+" alone, and WhatsApp reads it as a space.
        comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = comps.url else { return Outcome(ok: false, detail: "could not build the link") }
        if let failure = startIfNeeded() { return Outcome(ok: false, detail: failure) }

        // One left over from an earlier refusal would swallow this link; give its sheet time to close.
        if dismissAlert() != nil { Thread.sleep(forTimeInterval: 1.0) }
        // In the background: the chat changes and the box fills without WhatsApp coming to the
        // front, so a scheduled send does not take the keyboard from whatever Victor is typing in.
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        let opened = DispatchSemaphore(value: 0)
        var openError: Error?
        NSWorkspace.shared.open(url, configuration: config) { _, error in openError = error; opened.signal() }
        guard opened.wait(timeout: .now() + 10) == .success, openError == nil else {
            return Outcome(ok: false, detail: "WhatsApp did not take the link: \(openError?.localizedDescription ?? "timeout")")
        }

        // 1. The chat opens with our text in the message box. Until it does, nothing is pressed.
        var box: AXUIElement?, window: AXUIElement?, refusal: String?
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.4)
            if let alert = dismissAlert() { refusal = "WhatsApp refused the number +\(digits): \(alert)"; break }
            guard let app = runningApp(), let win = mainWindow(app) else { continue }
            if let found = find(in: win, where: { string($0, kAXIdentifierAttribute) == composerId }),
               normalise(string(found, kAXValueAttribute) ?? "") == wanted {
                box = found; window = win; break
            }
        }
        guard let box, let window else {
            // WhatsApp does not let a link overwrite a draft that is already in that chat's box.
            let held = runningApp().flatMap(mainWindow).flatMap { win in find(in: win, where: { string($0, kAXIdentifierAttribute) == composerId }) }
                .flatMap { string($0, kAXValueAttribute) }.map(normalise) ?? ""
            let why = held.isEmpty ? "the message box never showed the text"
                                   : "the chat already has another draft in its box (“\(held.prefix(40))”), which a link does not replace"
            return Outcome(ok: false, detail: refusal ?? "\(why); nothing sent")
        }

        // 2. The open chat is the one asked for, when its header is a number (a contact that is
        //    not saved). A saved contact shows a name only; then the link itself is the proof.
        let chat = find(in: window, where: { string($0, kAXIdentifierAttribute) == headerId })
            .flatMap { string($0, kAXDescriptionAttribute) }.map(normalise) ?? "?"
        let shown = chat.filter(\.isNumber)
        if shown.count >= 9, chat.allSatisfy({ $0.isNumber || " +()-.,".contains($0) }), !shown.hasSuffix(String(digits.suffix(9))) {
            return Outcome(ok: false, detail: "the open chat is \(chat), not +\(digits); nothing sent")
        }

        // 3. Send: the button, pressed through AX. No key event, no pointer.
        // 4. Proof: the box emptied and the text is now one of my bubbles in the chat.
        return pressAndConfirm(box: box, window: window, wanted: wanted, to: "+\(digits)", chat: chat)
    }

    private static func openChatTitle(in window: AXUIElement) -> String? {
        find(in: window, where: { string($0, kAXIdentifierAttribute) == headerId })
            .flatMap { string($0, kAXDescriptionAttribute) }.map(normalise)
    }

    private static func pressAndConfirm(box: AXUIElement, window: AXUIElement, wanted: String, to: String, chat: String) -> Outcome {
        guard let button = sendButton(window: window, composer: box) else {
            return Outcome(ok: false, detail: "WhatsApp shows no Send button for this text; nothing pressed, text left as a draft")
        }
        let pressed = AXUIElementPerformAction(button, kAXPressAction as CFString)
        guard pressed == .success else { return Outcome(ok: false, detail: "pressing Send failed (AX \(pressed.rawValue)), text left as a draft") }
        let probe = String(wanted.prefix(60))
        let sentBy = Date().addingTimeInterval(8)
        while Date() < sentBy {
            Thread.sleep(forTimeInterval: 0.4)
            guard normalise(string(box, kAXValueAttribute) ?? "") != wanted,
                  let app = runningApp(), let win = mainWindow(app) else { continue }
            let mine = all(in: win, where: { string($0, kAXIdentifierAttribute) == bubbleId })
                .compactMap { string($0, kAXDescriptionAttribute).map(normalise) }
                .last { $0.hasPrefix("Your message") && $0.contains(probe) }
            if let mine { return Outcome(ok: true, detail: "sent to \(to) (chat: \(chat)) — \(mine.suffix(60))") }
        }
        return Outcome(ok: false, detail: "pressed Send in chat \(chat) but could not confirm the message there")
    }

    // MARK: - The open chat, for the ⏰ button (`WhatsAppLaterButton`)

    struct OpenChat {
        let title: String          // header: a contact's name, a group's, or "+40 7…" when not saved
        let text: String           // the draft in the message box, "" when empty
        let composer: CGRect       // AX coordinates: origin top-left of the primary screen
        let window: CGRect
        let scrollDown: CGRect?    // WhatsApp's own "Go to most recent message", when it is up
    }

    /// One full look at the window (~250 elements). The button polls `draft` in between.
    static func openChat() -> (chat: OpenChat, box: AXUIElement)? {
        guard AXIsProcessTrusted(), let app = runningApp(), let window = mainWindow(app), let win = frame(window),
              let box = find(in: window, where: { string($0, kAXIdentifierAttribute) == composerId }), let boxFrame = frame(box),
              let title = openChatTitle(in: window) else { return nil }
        let scroll = find(in: window, where: {
            string($0, kAXRoleAttribute) == (kAXButtonRole as String) && normalise(string($0, kAXDescriptionAttribute) ?? "") == "Go to most recent message"
        }).flatMap(frame)
        return (OpenChat(title: title, text: string(box, kAXValueAttribute) ?? "", composer: boxFrame, window: win, scrollDown: scroll), box)
    }

    /// The cheap half of `openChat`: the box's text and frame, nil once the element is stale.
    static func draft(of box: AXUIElement) -> (text: String, frame: CGRect)? {
        guard let f = frame(box), string(box, kAXIdentifierAttribute) == composerId else { return nil }
        return (string(box, kAXValueAttribute) ?? "", f)
    }

    /// The number behind the open chat, for a contact shown by name: read from the contact
    /// info sheet the header opens, which is closed again at once. Nil for a group (no number).
    ///
    /// Why a number at all: the link `whatsapp://send?phone=` is the only way found to put a
    /// text into the box **in the background** and have WhatsApp count it as typed. Opening the
    /// chat by its row and writing the box through AX (value, or selected text) shows the text
    /// but leaves the microphone where Send should be — tried 13 Dec 2026.
    static func numberOfOpenChat() -> String? {
        guard let app = runningApp(), let window = mainWindow(app),
              let header = find(in: window, where: { string($0, kAXIdentifierAttribute) == headerId }) else { return nil }
        AXUIElementPerformAction(header, kAXPressAction as CFString)
        var number: String?
        let until = Date().addingTimeInterval(4)
        var sheet: AXUIElement?
        while Date() < until, sheet == nil {
            Thread.sleep(forTimeInterval: 0.25)
            sheet = find(in: window, where: { string($0, kAXRoleAttribute) == "AXSheet" })
        }
        if let sheet {
            Thread.sleep(forTimeInterval: 0.3)
            if let card = find(in: sheet, where: { string($0, kAXIdentifierAttribute) == "contact-info-view-name-number-view" }) {
                // A contact: its name as a heading, "+40 725 177 787" as a text under it.
                // Yourself: one heading, "+40 720 019 564 (You)".
                number = all(in: card, where: { _ in true })
                    .compactMap { string($0, kAXDescriptionAttribute).map(normalise) }
                    .compactMap { (words: String) -> String? in
                        words.range(of: #"\+\d[\d ()-]{8,}"#, options: .regularExpression).map { String(words[$0]) }
                    }
                    .first.map { $0.filter(\.isNumber) }
            }
            // Contact info, group info, community info: each has its own close button.
            if let close = find(in: sheet, where: {
                string($0, kAXRoleAttribute) == (kAXButtonRole as String)
                    && ((string($0, kAXIdentifierAttribute) ?? "").hasSuffix("_CloseButton") || normalise(string($0, kAXDescriptionAttribute) ?? "").lowercased() == "close")
            }) {
                AXUIElementPerformAction(close, kAXPressAction as CFString)
                let closed = Date().addingTimeInterval(3)
                while Date() < closed, find(in: window, where: { string($0, kAXRoleAttribute) == "AXSheet" }) != nil { Thread.sleep(forTimeInterval: 0.2) }
            }
        }
        return number.flatMap { $0.count >= 9 ? $0 : nil }
    }

    /// Empties the box after its text was queued — the way a hand does, ⌘A then Delete,
    /// because a value written through AX is not what WhatsApp thinks the box holds: set to
    /// "" that way, the box looks empty and Send still sends the old text. Keys go to
    /// whatever is in front, so this only runs with WhatsApp frontmost and the caret in the
    /// box. True when the box is empty and the microphone is back.
    @discardableResult
    static func clear(_ box: AXUIElement) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleId,
              let app = runningApp(), let window = mainWindow(app) else { return false }
        AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        Thread.sleep(forTimeInterval: 0.2)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(box, kAXFocusedAttribute as CFString, &focused) == .success,
              (focused as? NSNumber)?.boolValue == true else { return false }
        _ = KeySimulator.waitForModifiersReleased()
        KeySimulator.cmdA()
        usleep(80_000)
        KeySimulator.simulateKeyPress(keyCode: 0x33)   // Delete
        let until = Date().addingTimeInterval(2)
        while Date() < until {
            Thread.sleep(forTimeInterval: 0.2)
            if normalise(string(box, kAXValueAttribute) ?? "").isEmpty,
               find(in: window, where: { string($0, kAXIdentifierAttribute) == "ChatBar_VoiceMessageButton" }) != nil { return true }
        }
        return false
    }

    /// WhatsApp closed (after a reboot, or quit by hand) must not cost a scheduled message:
    /// it is launched here, in the background, and the send waits for its chat list. The
    /// link alone would also launch it, but then the 15 s the box is given to fill would
    /// have to cover a cold start and the first sync.
    private static let chatListId = "ChatListView_TableView"

    private static func startIfNeeded() -> String? {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty { return nil }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            return "WhatsApp is not installed"
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        let launched = DispatchSemaphore(value: 0)
        var launchError: Error?
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, error in launchError = error; launched.signal() }
        guard launched.wait(timeout: .now() + 20) == .success, launchError == nil else {
            return "WhatsApp could not be started: \(launchError?.localizedDescription ?? "timeout")"
        }
        let ready = Date().addingTimeInterval(45)
        while Date() < ready {
            Thread.sleep(forTimeInterval: 0.5)
            if let app = runningApp(), let win = mainWindow(app),
               find(in: win, where: { string($0, kAXIdentifierAttribute) == chatListId }) != nil {
                Thread.sleep(forTimeInterval: 3)   // the list is drawn before the app takes links
                return nil
            }
        }
        return "WhatsApp was started but its chat list did not appear in 45 s (logged out, or no window)"
    }

    // MARK: - What is what in WhatsApp's window

    /// The Send button, by its identifier and nothing else. It exists only while the box has
    /// text WhatsApp itself registered; in its place otherwise sits `ChatBar_VoiceMessageButton`.
    ///
    /// No fallback by name or position: the first version had one, and when a text written
    /// through AX did not count as typed, "the button right of the box" was the microphone —
    /// it started recording a voice message (13 Dec 2026). No Send button = nothing pressed.
    private static func sendButton(window: AXUIElement, composer: AXUIElement) -> AXUIElement? {
        all(in: window, where: { string($0, kAXRoleAttribute) == (kAXButtonRole as String) })
            .first { (string($0, kAXIdentifierAttribute) ?? "").hasPrefix("ChatBar_Send") }
    }

    /// Test hook: press the first element with this identifier, or whose description is this.
    static func debugPress(identifier: String?, description: String?) -> Bool {
        guard let app = runningApp() else { return false }
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success, let windows = raw as? [AXUIElement] else { return false }
        for w in windows {
            if let el = find(in: w, where: {
                if (string($0, kAXIdentifierAttribute) ?? "").contains("Send") { return false }   // a hook never sends
                if let identifier { return string($0, kAXIdentifierAttribute) == identifier }
                if let description { return normalise(string($0, kAXDescriptionAttribute) ?? "") == description }
                return false
            }) { return AXUIElementPerformAction(el, kAXPressAction as CFString) == .success }
        }
        return false
    }

    /// Throws away a voice message being recorded (`ChatBar_PTTDraft_TrashButton`). True when one was.
    @discardableResult
    static func cancelVoiceDraft() -> Bool {
        guard let app = runningApp(), let window = mainWindow(app),
              let trash = find(in: window, where: { string($0, kAXIdentifierAttribute) == "ChatBar_PTTDraft_TrashButton" }) else { return false }
        return AXUIElementPerformAction(trash, kAXPressAction as CFString) == .success
    }

    /// WhatsApp answers a link it cannot open ("This link couldn't be opened", a number that
    /// is not on WhatsApp) with an alert sheet whose only button is OK. Left open it blocks
    /// the window and every later send, so it is closed here. Returns the alert's words.
    ///
    /// Only that shape: while it resolves a number WhatsApp shows another sheet, "Starting
    /// chat", whose single button is Cancel — pressing it is what made a good send fail
    /// during the first test of this (13 Dec 2026).
    private static func dismissAlert() -> String? {
        guard let app = runningApp() else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement] else { return nil }
        for w in windows {
            for sheet in all(in: w, where: { string($0, kAXRoleAttribute) == "AXSheet" }) {
                let buttons = all(in: sheet, where: { string($0, kAXRoleAttribute) == (kAXButtonRole as String) })
                guard buttons.count == 1, normalise(string(buttons[0], kAXTitleAttribute) ?? "").uppercased() == "OK" else { continue }
                let words = all(in: sheet, where: { string($0, kAXRoleAttribute) == (kAXStaticTextRole as String) })
                    .compactMap { string($0, kAXValueAttribute).map(normalise) }.filter { !$0.isEmpty }.joined(separator: " ")
                AXUIElementPerformAction(buttons[0], kAXPressAction as CFString)
                return words.isEmpty ? "an alert with no text" : words
            }
        }
        return nil
    }

    // MARK: - Dump (test hook): the window as AX sees it

    static func dump(maxDepth: Int = 40) -> String {
        guard AXIsProcessTrusted() else { return "no Accessibility permission" }
        guard let app = runningApp() else { return "WhatsApp is not running" }
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement] else { return "no windows" }
        var out = ""
        for w in windows { walk(w, depth: 0, maxDepth: maxDepth, into: &out) }
        return out
    }

    private static func walk(_ el: AXUIElement, depth: Int, maxDepth: Int, into out: inout String) {
        let role = string(el, kAXRoleAttribute) ?? "?"
        var line = String(repeating: " ", count: depth) + role
        for (key, name) in [("sub", kAXSubroleAttribute), ("id", kAXIdentifierAttribute), ("title", kAXTitleAttribute),
                            ("desc", kAXDescriptionAttribute), ("value", kAXValueAttribute)] {
            if let v = string(el, name), !v.isEmpty { line += " \(key)=\"\(v.prefix(70).replacingOccurrences(of: "\n", with: "⏎"))\"" }
        }
        if let f = frame(el) { line += " @\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))" }
        var names: CFArray?
        if AXUIElementCopyActionNames(el, &names) == .success, let acts = names as? [String], !acts.isEmpty {
            line += " [" + acts.map { $0.replacingOccurrences(of: "AX", with: "") }.joined(separator: ",") + "]"
        }
        out += line + "\n"
        guard depth < maxDepth else { return }
        for c in children(el) { walk(c, depth: depth + 1, maxDepth: maxDepth, into: &out) }
    }

    // MARK: - AX plumbing

    private static func runningApp() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 2)
        return ax
    }

    private static func mainWindow(_ app: AXUIElement) -> AXUIElement? {
        var raw: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &raw) == .success, let raw,
           CFGetTypeID(raw) == AXUIElementGetTypeID() { return (raw as! AXUIElement) }
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success else { return nil }
        return (raw as? [AXUIElement])?.first
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &raw) == .success else { return [] }
        return (raw as? [AXUIElement]) ?? []
    }

    private static func string(_ el: AXUIElement, _ name: String) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &raw) == .success else { return nil }
        if let s = raw as? String { return s }
        if let a = raw as? NSAttributedString { return a.string }
        return nil
    }

    private static func frame(_ el: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point); AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    private static func find(in root: AXUIElement, where match: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue = [root], seen = 0
        while !queue.isEmpty, seen < 6000 {
            let el = queue.removeFirst(); seen += 1
            if match(el) { return el }
            queue.append(contentsOf: children(el))
        }
        return nil
    }

    private static func all(in root: AXUIElement, where match: (AXUIElement) -> Bool) -> [AXUIElement] {
        var queue = [root], seen = 0, hits: [AXUIElement] = []
        while !queue.isEmpty, seen < 6000 {
            let el = queue.removeFirst(); seen += 1
            if match(el) { hits.append(el) }
            queue.append(contentsOf: children(el))
        }
        return hits
    }

    /// Whitespace-insensitive comparison: WhatsApp's box and bubbles reflow and trim.
    static func normalise(_ s: String) -> String {
        // WhatsApp prefixes its labels with U+200E; bubbles and the box reflow and trim.
        String(s.unicodeScalars.filter { !("\u{200E}"..."\u{200F}").contains($0) && !("\u{202A}"..."\u{202E}").contains($0)
                                         && !("\u{2066}"..."\u{2069}").contains($0) })
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
