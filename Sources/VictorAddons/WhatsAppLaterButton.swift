import AppKit
import ApplicationServices

/// ⏰ "Send later", drawn over WhatsApp's own window just above its Send button, while
/// WhatsApp is the frontmost app and its message box holds a draft. A click offers a few
/// times; the draft then goes to `wa-later`'s queue and the box is emptied. The message
/// itself leaves later through `WhatsAppSender`. See docs/whatsapp-send.md.
///
/// WhatsApp is a native app: nothing can be added inside its window, so this is a small
/// non-activating panel that follows the message box through the Accessibility API.
final class WhatsAppLaterButton: NSObject {
    static let shared = WhatsAppLaterButton()

    private var panel: NSPanel?
    private let button = NSButton(title: "⏰", target: nil, action: nil)
    private var timer: Timer?
    private let ax = DispatchQueue(label: "whatsapp.later.ax", qos: .userInitiated)
    private var looking = false
    /// AX-queue state: the box found by the last full look, refreshed every `fullLookEvery`.
    private var box: AXUIElement?
    private var chat: WhatsAppSender.OpenChat?
    private var lastFullLook = Date.distantPast
    private let fullLookEvery: TimeInterval = 2
    private var menuOpen = false
    private var confirmationUntil = Date.distantPast

    private static let size: CGFloat = 34

    func start() {
        let centre = NSWorkspace.shared.notificationCenter
        centre.addObserver(self, selector: #selector(appChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        appChanged()
    }

    @objc private func appChanged() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == WhatsAppSender.bundleId
        if front, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
            tick()
        } else if !front, !menuOpen {
            timer?.invalidate(); timer = nil
            panel?.orderOut(nil)
        }
    }

    // MARK: - Follow the message box

    private func tick() {
        guard !looking else { return }
        looking = true
        ax.async { [weak self] in
            guard let self else { return }
            let state = self.look()
            DispatchQueue.main.async {
                self.looking = false
                self.place(state)
            }
        }
    }

    /// AX queue. The frame our button goes to (Cocoa coordinates), or nil to hide it.
    private func look() -> CGRect? {
        if box == nil || Date().timeIntervalSince(lastFullLook) > fullLookEvery {
            lastFullLook = Date()
            let found = WhatsAppSender.openChat()
            box = found?.box; chat = found?.chat
        } else if let box, let now = WhatsAppSender.draft(of: box), let old = chat {
            chat = WhatsAppSender.OpenChat(title: old.title, text: now.text, composer: now.frame, window: old.window, scrollDown: old.scrollDown)
        } else {
            box = nil; chat = nil
        }
        guard let chat, !WhatsAppSender.normalise(chat.text).isEmpty else { return nil }
        return Self.slot(for: chat)
    }

    /// Above WhatsApp's Send button (the round one at the right end of the message bar),
    /// clear of the box however many lines it has grown to. WhatsApp's own "Go to most
    /// recent message" floats in the same corner while scrolled up; then one slot to its left.
    static func slot(for chat: WhatsAppSender.OpenChat) -> CGRect {
        let sendMidX = chat.window.maxX - 28          // Send is 36 wide, 10 from the window's edge
        var slot = CGRect(x: sendMidX - size / 2, y: chat.composer.minY - 12 - size, width: size, height: size)
        if let other = chat.scrollDown, other.insetBy(dx: -4, dy: -4).intersects(slot) {
            slot.origin.x = other.minX - size - 6
        }
        // AX counts from the top-left of the primary screen, AppKit from its bottom-left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: slot.minX, y: primaryHeight - slot.maxY, width: size, height: size)
    }

    private func place(_ frame: CGRect?) {
        if menuOpen || Date() < confirmationUntil { return }
        guard let frame, timer != nil else { panel?.orderOut(nil); return }
        let panel = self.panel ?? makePanel()
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func makePanel() -> NSPanel {
        let side = Self.size
        let p = NSPanel(contentRect: CGRect(x: 0, y: 0, width: side, height: side),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let back = NSView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        back.wantsLayer = true
        back.layer?.cornerRadius = side / 2
        back.layer?.borderWidth = 1
        button.frame = back.bounds
        button.isBordered = false
        button.font = .systemFont(ofSize: 17)
        button.target = self
        button.action = #selector(clicked)
        button.toolTip = "Send later…"
        back.addSubview(button)
        p.contentView = back
        panel = p
        paint()
        return p
    }

    /// WhatsApp follows the system appearance; so does the disc behind the ⏰.
    private func paint() {
        guard let layer = panel?.contentView?.layer else { return }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer.backgroundColor = (dark ? NSColor(white: 0.17, alpha: 0.96) : NSColor(white: 0.98, alpha: 0.96)).cgColor
        layer.borderColor = (dark ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.15)).cgColor
    }

    // MARK: - Pick a time

    struct Choice { let title: String; let at: Date }

    /// The times on offer, earliest first. Whole five minutes: the queue's runner ticks every five.
    static func choices(now: Date = Date(), calendar: Calendar = .current) -> [Choice] {
        func at(_ day: Date, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)! }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        var out = [Choice(title: "in 15 minutes", at: now.addingTimeInterval(15 * 60)),
                   Choice(title: "in 1 hour", at: now.addingTimeInterval(3600))]
        for (hour, minute, name) in [(8, 0, "8:00"), (12, 0, "12:00"), (18, 30, "18:30"), (21, 0, "21:00")] {
            let today = at(now, hour, minute)
            if today.timeIntervalSince(now) > 20 * 60 { out.append(Choice(title: "today at \(name)", at: today)) }
        }
        out.append(Choice(title: "tomorrow at 8:00", at: at(tomorrow, 8)))
        out.append(Choice(title: "tomorrow at 9:00", at: at(tomorrow, 9)))
        return out
    }

    @objc private func clicked() {
        let menu = NSMenu()
        let head = NSMenuItem(title: "Send this message…", action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        for choice in Self.choices() {
            let item = NSMenuItem(title: choice.title, action: #selector(picked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.at
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let other = NSMenuItem(title: "Other time…", action: #selector(otherTime), keyEquivalent: "")
        other.target = self
        menu.addItem(other)
        menuOpen = true
        // The whole menu above the button, none of its rows under the pointer: popped over
        // the click, "Other time…" sat exactly there, one stray second click away (seen in
        // the first real-click test).
        // (Not `positioning: other`: AppKit then opens with that row already highlighted.)
        let lift = menu.size.height + 6
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? -lift : button.bounds.height + lift), in: button)
        menuOpen = false
    }

    @objc private func picked(_ item: NSMenuItem) {
        guard let at = item.representedObject as? Date else { return }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH:mm"
        schedule(at: stamp.string(from: at))
    }

    @objc private func otherTime() {
        let alert = NSAlert()
        alert.messageText = "Send this WhatsApp message at…"
        alert.informativeText = "17:30 · mâine 7:45 · 2026-12-24 09:00"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "Schedule")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let typed = field.stringValue.trimmingCharacters(in: .whitespaces)
        // The alert made this app frontmost; the box is emptied with keys, which must land in WhatsApp.
        NSRunningApplication.runningApplications(withBundleIdentifier: WhatsAppSender.bundleId).first?.activate()
        if !typed.isEmpty { schedule(at: typed) }
    }

    // MARK: - Queue it

    /// `when` in `wa-later --at` syntax. Reads the chat and the draft again, at this moment:
    /// what gets queued is what is in the box now, for the chat that is open now.
    func schedule(at when: String, completion: ((String) -> Void)? = nil) {
        ax.async { [weak self] in
            guard let self else { return }
            let outcome = self.queue(at: when)
            DispatchQueue.main.async {
                completion?(outcome.message)
                if outcome.ok { self.confirm(outcome.message) } else { self.complain(outcome.message) }
            }
        }
    }

    /// AX queue.
    private func queue(at when: String) -> (ok: Bool, message: String) {
        guard let found = WhatsAppSender.openChat() else { return (false, "WhatsApp's open chat could not be read.") }
        let text = found.chat.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (false, "The message box is empty.") }
        let name = WhatsAppSender.normalise(found.chat.title)
        // A chat that is not a saved contact is titled by its number; for a name, ask WhatsApp.
        guard let target = Self.digits(ofTitle: name) ?? WhatsAppSender.numberOfOpenChat() else {
            return (false, "“\(name)” has no phone number (a group?). Only one-to-one chats can be scheduled.")
        }
        // The sheet took the box away for a moment; this is the same box, found again.
        var reread = WhatsAppSender.openChat()
        let back = Date().addingTimeInterval(3)   // the sheet is still sliding away
        while reread == nil, Date() < back { Thread.sleep(forTimeInterval: 0.25); reread = WhatsAppSender.openChat() }
        guard let again = reread, WhatsAppSender.normalise(again.chat.title) == name,
              again.chat.text.trimmingCharacters(in: .whitespacesAndNewlines) == text else {
            return (false, "The chat or its draft changed while reading the number; nothing was scheduled.")
        }
        let script = NSString(string: "~/.local/bin/wa-later").expandingTildeInPath
        guard FileManager.default.isExecutableFile(atPath: script) else { return (false, "wa-later is not installed (\(script)).") }
        let run = Process()
        run.executableURL = URL(fileURLWithPath: "/bin/bash")
        run.arguments = [script, target, text, "--at", when]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        run.environment = env
        let pipe = Pipe()
        run.standardOutput = pipe; run.standardError = pipe
        do { try run.run() } catch { return (false, "wa-later did not start: \(error.localizedDescription)") }
        let said = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        run.waitUntilExit()
        guard run.terminationStatus == 0 else { return (false, said.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let front = Date().addingTimeInterval(2)   // coming back from the "Other time…" alert
        while NSWorkspace.shared.frontmostApplication?.bundleIdentifier != WhatsAppSender.bundleId, Date() < front { Thread.sleep(forTimeInterval: 0.1) }
        let cleared = WhatsAppSender.clear(again.box)
        box = nil; chat = nil
        // "⏰ Sun 13 Dec 18:30 → 40725177787   (id 1797…-123)": show the name, and leave it
        // in the job's folder for `wa-later list`.
        let first = said.split(separator: "\n").first.map(String.init) ?? "queued"
        let parts = first.components(separatedBy: "   (id ")
        if parts.count == 2, let id = parts[1].split(separator: ")").first, name != target {
            let folder = NSString(string: "~/.whatsapp-agent/later/\(id)").expandingTildeInPath
            try? name.write(toFile: folder + "/name", atomically: true, encoding: .utf8)
        }
        let line = parts[0].replacingOccurrences(of: "→ \(target)", with: "→ \(name)")
        return (true, cleared ? line : line + "\nThe draft is still in the box: delete it, or it can be sent twice.")
    }

    /// A chat that is not a saved contact is titled by its number ("+40 750 472 072").
    static func digits(ofTitle title: String) -> String? {
        let clean = WhatsAppSender.normalise(title), digits = clean.filter(\.isNumber)
        guard digits.count >= 9, clean.allSatisfy({ $0.isNumber || " +()-.,".contains($0) }) else { return nil }
        return digits
    }

    private func confirm(_ line: String) {
        NSSound(named: "Tink")?.play()
        guard let panel else { return }
        // The ⏰ turns into a tick for a moment, where the eye already is.
        button.title = "✓"
        confirmationUntil = Date().addingTimeInterval(1.6)
        panel.orderFrontRegardless()
        overlayInfo("⏰ WhatsApp later: \(line)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.button.title = "⏰"
            self?.panel?.orderOut(nil)
        }
    }

    private func complain(_ why: String) {
        overlayError("⏰ WhatsApp later failed: \(why)")
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The message was not scheduled"
        alert.informativeText = why
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Test hooks (`/test/whatsapp/later`)

    /// The menu's effect without the click, and without an alert on failure.
    func debugSchedule(at when: String) -> String {
        var out = (ok: false, message: "")
        ax.sync { out = self.queue(at: when) }
        if out.ok { DispatchQueue.main.async { self.confirm(out.message) } }
        return WhatsAppSender.Outcome(ok: out.ok, detail: out.message).json
    }

    /// A real left click on the ⏰ (right of its centre: in a test the hands-off 🔒 of that
    /// corner overlaps its left half), or one key into the open menu. For the one path the
    /// other hooks skip: pointer → panel → menu → item.
    func debugInput(_ what: String) -> String {
        switch what {
        case "click":
            var point: CGPoint?
            let read = {
                guard let panel = self.panel, panel.isVisible else { return }
                let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
                point = CGPoint(x: panel.frame.midX + 8, y: primaryHeight - panel.frame.midY)
            }
            if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
            guard let point else { return "{\"ok\":false,\"detail\":\"the button is not on screen\"}" }
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
                usleep(60_000)
            }
            return "{\"ok\":true,\"detail\":\"clicked at \(Int(point.x)),\(Int(point.y))\"}"
        case "down": KeySimulator.simulateKeyPress(keyCode: 125)
        case "return": KeySimulator.simulateKeyPress(keyCode: 36)
        case "escape": KeySimulator.simulateKeyPress(keyCode: 53)
        default: return "{\"ok\":false,\"detail\":\"click | down | return | escape\"}"
        }
        return "{\"ok\":true,\"detail\":\"\(what)\"}"
    }

    /// What the button would do right now, without the frontmost-app condition.
    func debugJSON() -> String {
        var chatJSON = "null"
        ax.sync {
            if let found = WhatsAppSender.openChat() {
                let c = found.chat, slot = Self.slot(for: c)
                func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\"" }
                chatJSON = "{\"title\":\(q(WhatsAppSender.normalise(c.title))),\"numberInTitle\":\(Self.digits(ofTitle: c.title).map(q) ?? "null"),"
                    + "\"text\":\(q(c.text)),\"slot\":[\(Int(slot.minX)),\(Int(slot.minY)),\(Int(slot.width)),\(Int(slot.height))]}"
            }
        }
        var visible = false, frontmost = false
        let read = { visible = self.panel?.isVisible ?? false; frontmost = self.timer != nil }
        if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
        return "{\"whatsAppFrontmost\":\(frontmost),\"buttonVisible\":\(visible),\"chat\":\(chatJSON)}"
    }
}
