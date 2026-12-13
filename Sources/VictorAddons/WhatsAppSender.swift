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
            return Outcome(ok: false, detail: refusal ?? "the message box never showed the text; nothing sent")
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
        guard let button = sendButton(window: window, composer: box) else {
            return Outcome(ok: false, detail: "Send button not found, text left as a draft")
        }
        let pressed = AXUIElementPerformAction(button, kAXPressAction as CFString)
        guard pressed == .success else { return Outcome(ok: false, detail: "pressing Send failed (AX \(pressed.rawValue)), text left as a draft") }

        // 4. Proof: the box emptied and the text is now one of my bubbles in the chat.
        let probe = String(wanted.prefix(60))
        let sentBy = Date().addingTimeInterval(8)
        while Date() < sentBy {
            Thread.sleep(forTimeInterval: 0.4)
            guard normalise(string(box, kAXValueAttribute) ?? "") != wanted,
                  let app = runningApp(), let win = mainWindow(app) else { continue }
            let mine = all(in: win, where: { string($0, kAXIdentifierAttribute) == bubbleId })
                .compactMap { string($0, kAXDescriptionAttribute).map(normalise) }
                .last { $0.hasPrefix("Your message") && $0.contains(probe) }
            if let mine { return Outcome(ok: true, detail: "sent to +\(digits) (chat: \(chat)) — \(mine.suffix(60))") }
        }
        return Outcome(ok: false, detail: "pressed Send in chat \(chat) but could not confirm the message there")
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

    /// The Send button: a button named "Send" (any language falls back on geometry: the
    /// button closest to the right of the message box, on its row).
    private static func sendButton(window: AXUIElement, composer: AXUIElement) -> AXUIElement? {
        let buttons = all(in: window, where: { string($0, kAXRoleAttribute) == (kAXButtonRole as String) })
        if let byId = buttons.first(where: { (string($0, kAXIdentifierAttribute) ?? "").hasPrefix("ChatBar_Send") }) { return byId }
        let named = buttons.filter {
            let label = [string($0, kAXDescriptionAttribute), string($0, kAXTitleAttribute), string($0, kAXIdentifierAttribute)]
                .compactMap { $0?.lowercased() }
            return label.contains { $0 == "send" || $0 == "trimite" || $0.hasSuffix("sendbutton") || $0 == "send message" }
        }
        if named.count == 1 { return named[0] }
        guard let boxFrame = frame(composer) else { return named.first }
        let pool = named.isEmpty ? buttons : named
        return pool
            .compactMap { b -> (AXUIElement, CGFloat)? in
                guard let f = frame(b), f.midX > boxFrame.maxX - 4, abs(f.midY - boxFrame.midY) < max(boxFrame.height, 40) else { return nil }
                return (b, f.midX)
            }
            .max { $0.1 < $1.1 }?.0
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
        String(s.unicodeScalars.filter { !("\u{200E}"..."\u{200F}").contains($0) && !("\u{202A}"..."\u{202E}").contains($0) })
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
