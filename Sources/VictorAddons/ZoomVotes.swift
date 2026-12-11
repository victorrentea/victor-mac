import Cocoa
import ApplicationServices

/// ✅❌ from Zoom itself, added to Interact's tallies in the 🗳️ Vote pill (Victor, 2026-12-11:
/// *"could you also get the reactions … from Zoom itself? The Zoom has a yes and no reaction
/// feature"*).
///
/// Zoom sums each reaction for the host at the top of the Participants panel, one button per
/// kind: `1 participant(s) send(s) Heart reaction(s)` (seen in the AX tree on 2026-12-11, a live
/// ❤️ in a 26-person meeting). That count is already in people, which is what the pill counts.
/// Yes/No read `… send(s) Yes reaction(s)` / `No` (checked live the same evening). 👍 counts as
/// yes too, held while it fades (`thumbsHeld`). Every kind met is logged once (`🗳️ Zoom reaction kind seen`), so a different wording shows up
/// in /tmp/victor-mac.log. Only while Zoom runs; read once a second through Accessibility, no input.
/// The chat's A/B/C/D answers are read in the same poll (`ZoomChatVotesPolicy`).
enum ZoomVotesPolicy {
    /// `N participant(s) send(s) <Kind> reaction(s)` → (kind, N).
    static func parse(_ text: String) -> (kind: String, count: Int)? {
        let pattern = #"^\s*(\d+)\s+participants?(?:\(s\))?\s+sends?(?:\(s\))?\s+(.+?)\s+reactions?(?:\(s\))?\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let n = Range(m.range(at: 1), in: text).flatMap({ Int(text[$0]) }),
              let k = Range(m.range(at: 2), in: text) else { return nil }
        return (String(text[k]), n)
    }

    /// Yes and No feedback, plus 👍 (Victor, 2026-12-11: *"👍 să fie interpretat ca ✅"*, as
    /// Interact already does). The feedback stays until the participant clears it; the 👍 emoji
    /// vanishes after ~10 s, so it is counted apart and held by `ZoomVotes` (see `thumbsHeld`).
    static func tally(_ lines: [String]) -> (yes: Int, no: Int, thumbs: Int) {
        var yes = 0, no = 0, thumbs = 0
        for line in lines {
            guard let (kind, n) = parse(line) else { continue }
            switch kind.lowercased() {
            case "yes": yes += n
            case "no": no += n
            case let k where isThumbsUp(k): thumbs += n
            default: break
            }
        }
        return (yes, no, thumbs)
    }

    static func isThumbsUp(_ kind: String) -> Bool {
        let k = kind.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        return k == "thumbsup" || k.hasPrefix("👍")
    }

    /// How long a 👍 count is held after the last 👍 was seen: the daemon's idle reset, so a
    /// question's thumbs live as long as its Interact answers.
    static let thumbsHold: TimeInterval = 300

    /// The 👍 count to show: the highest seen since the hold last ran out. Zoom shows how many
    /// thumbs are up *now*, and each fades after ~10 s, so the peak is the best count of people.
    static func thumbsHeld(now: Int, held: Int, lastSeen: Date?, at t: Date) -> (held: Int, lastSeen: Date?) {
        if now > 0 { return (max(now, held), t) }
        guard let lastSeen, t.timeIntervalSince(lastSeen) < thumbsHold else { return (0, nil) }
        return (held, lastSeen)
    }
}

/// A/B/C/D typed in Zoom's meeting chat (Victor, 2026-12-11: *"să citești mesajele din zoom de la
/// participanți, de ex: a / B / a,b / a B / a b c"*). Each chat row of the "Chat list" table reads
/// `<Sender>, <text>, <time>` in its AX description (seen live: `You, a b, 6:47 PM`).
enum ZoomChatVotesPolicy {
    struct Row: Equatable { let sender: String; let text: String; let minute: Int }   // minute of the day

    /// `Sender, text, 6:47 PM` (or `18:47`) → row. Zoom groups a person's consecutive messages:
    /// the follow-ups read just `b, ` (seen live), with no sender and no time, so they take the
    /// previous row's; a row with a time but no sender takes the previous sender.
    static func row(_ description: String, previous: Row?) -> Row? {
        if description.hasSuffix(", "), let previous {
            let text = String(description.dropLast(2))
            if !text.isEmpty, text.range(of: #"\d{1,2}:\d{2}\s*([AP]M)?$"#, options: [.regularExpression, .caseInsensitive]) == nil {
                return Row(sender: previous.sender, text: text, minute: previous.minute)
            }
        }
        let previousSender = previous?.sender
        let pattern = #"^(?:(.+?), )?(.+), (\d{1,2}):(\d{2})\s*([AP]M)?$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: description, range: NSRange(description.startIndex..., in: description)),
              let text = Range(m.range(at: 2), in: description).map({ String(description[$0]) }),
              var h = Range(m.range(at: 3), in: description).flatMap({ Int(description[$0]) }),
              let mi = Range(m.range(at: 4), in: description).flatMap({ Int(description[$0]) }) else { return nil }
        if let ap = Range(m.range(at: 5), in: description).map({ description[$0].uppercased() }) {
            h = h % 12 + (ap == "PM" ? 12 : 0)
        }
        guard let sender = Range(m.range(at: 1), in: description).map({ String(description[$0]) }) ?? previousSender
        else { return nil }
        return Row(sender: sender, text: text, minute: h * 60 + mi)
    }

    /// `a`, `B`, `a,b`, `a B`, `a b c` → the letters (0…3); nil when the message is anything else.
    static func letters(_ text: String) -> Set<Int>? {
        let tokens = text.uppercased().split(whereSeparator: { " ,;/\t".contains($0) })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".)")) }
        guard !tokens.isEmpty else { return nil }
        var out: Set<Int> = []
        for t in tokens {
            guard t.count == 1, let i = ["A", "B", "C", "D"].firstIndex(of: t) else { return nil }
            out.insert(i)
        }
        return out
    }

    /// Per letter, how many people picked it, and how many people answered. A person's letters
    /// add up across their messages (Victor, 2026-12-11: *"dacă dau A și apoi B … trebuie să fie
    /// doar A și B înregistrat, să apară amândouă"*): `a` then `b` = A and B, never twice the same. Answers belong to the current question while each is within 5 min of the
    /// next one and the newest is within 5 min of `nowMinute` — the daemon's idle reset.
    static func tally(_ rows: [Row], nowMinute: Int, includeOwn: Bool = false) -> (abcd: [Int], voters: Int) {
        // The host's own lines ("You") are not answers; `ZoomVotes.countOwnChat` lets a test count them.
        let answers = rows.filter { includeOwn || $0.sender != "You" }.compactMap { r in letters(r.text).map { (r, $0) } }
        guard let newest = answers.last, (nowMinute - newest.0.minute + 1440) % 1440 <= 5 else { return ([0, 0, 0, 0], 0) }
        var start = answers.count - 1
        while start > 0, (answers[start].0.minute - answers[start - 1].0.minute + 1440) % 1440 <= 5 { start -= 1 }
        var bySender: [String: Set<Int>] = [:]
        for (r, l) in answers[start...] { bySender[r.sender, default: []].formUnion(l) }
        var abcd = [0, 0, 0, 0]
        for l in bySender.values { for i in l { abcd[i] += 1 } }
        return (abcd, bySender.count)
    }
}

final class ZoomVotes {
    /// Main thread, on every change of Zoom's Yes/No counts.
    var onChange: (() -> Void)?
    private(set) var yes = 0, no = 0
    /// From the chat: per letter A…D, and how many people answered.
    private(set) var abcd = [0, 0, 0, 0], abcdVoters = 0
    /// What `/test/zoom-votes` reports: the chat rows last read.
    private(set) var lastChatRows: [ZoomChatVotesPolicy.Row] = []
    private var kindsSeen: Set<String> = []
    private var thumbs = 0              // poll queue
    private var thumbsSeenAt: Date?     // poll queue
    private let queue = DispatchQueue(label: "ro.victorrentea.zoom-votes", qos: .utility)
    private var timer: DispatchSourceTimer?

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2, repeating: 1, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t
    }

    private func poll() {
        let lines = Self.reactionLines()
        for line in lines {
            if let (kind, _) = ZoomVotesPolicy.parse(line), !kindsSeen.contains(kind) {
                kindsSeen.insert(kind)
                overlayInfo("🗳️ Zoom reaction kind seen: \(kind) (\(line))")
            }
        }
        let t = ZoomVotesPolicy.tally(lines)
        (thumbs, thumbsSeenAt) = ZoomVotesPolicy.thumbsHeld(now: t.thumbs, held: thumbs, lastSeen: thumbsSeenAt, at: Date())
        let y = t.yes + thumbs, n = t.no
        let rows = Self.chatRows()
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let chat = ZoomChatVotesPolicy.tally(rows, nowMinute: (c.hour ?? 0) * 60 + (c.minute ?? 0),
                                             includeOwn: UserDefaults.standard.bool(forKey: "ZoomVotes.countOwnChat"))
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lastChatRows = rows
            guard (y, n) != (self.yes, self.no) || chat.abcd != self.abcd || chat.voters != self.abcdVoters else { return }
            self.yes = y; self.no = n
            self.abcd = chat.abcd; self.abcdVoters = chat.voters
            self.onChange?()
        }
    }

    /// The text of every button that reads like a reaction summary, in Zoom's windows. Skips
    /// lists and tables (the participant rows, the chat) and stops 6 levels down: the summary
    /// sits 2 levels under the Participants window.
    private static func reactionLines() -> [String] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "us.zoom.xos").first
        else { return [] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var out: [String] = []
        for w in (attr(ax, kAXWindowsAttribute) as? [AXUIElement] ?? []) {
            collect(w, depth: 0, into: &out)
        }
        return out
    }

    /// The rows of Zoom's "Chat list" table, oldest first, wherever the chat is (popped out or docked).
    private static func chatRows() -> [ZoomChatVotesPolicy.Row] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "us.zoom.xos").first
        else { return [] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        for w in (attr(ax, kAXWindowsAttribute) as? [AXUIElement] ?? []) {
            guard let table = findChatTable(w, depth: 0) else { continue }
            var descriptions: [String] = []
            collectRowDescriptions(table, depth: 0, into: &descriptions)
            var rows: [ZoomChatVotesPolicy.Row] = []
            for d in descriptions {
                if let r = ZoomChatVotesPolicy.row(d, previous: rows.last) { rows.append(r) }
            }
            return rows
        }
        return []
    }

    private static func findChatTable(_ e: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth < 12 else { return nil }
        let role = attr(e, kAXRoleAttribute) as? String ?? ""
        if role == kAXTableRole, (attr(e, kAXDescriptionAttribute) as? String ?? "").hasPrefix("Chat list") { return e }
        if role == kAXOutlineRole { return nil }
        for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []) {
            if let t = findChatTable(c, depth: depth + 1) { return t }
        }
        return nil
    }

    /// The message rows: the first descendants (≤ 3 levels) whose description ends in a time, or
    /// in `, ` (a grouped follow-up).
    private static func collectRowDescriptions(_ e: AXUIElement, depth: Int, into out: inout [String]) {
        for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []) {
            if let d = attr(c, kAXDescriptionAttribute) as? String,
               d.hasSuffix(", ") || d.range(of: #"\d{1,2}:\d{2}\s*([AP]M)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                out.append(d)
            } else if depth < 3 {
                collectRowDescriptions(c, depth: depth + 1, into: &out)
            }
        }
    }

    private static func collect(_ e: AXUIElement, depth: Int, into out: inout [String]) {
        guard depth < 6 else { return }
        let role = attr(e, kAXRoleAttribute) as? String ?? ""
        if role == kAXOutlineRole || role == kAXTableRole || role == kAXListRole { return }
        if role == kAXButtonRole {
            for a in [kAXTitleAttribute, kAXDescriptionAttribute] {
                if let s = attr(e, a) as? String, s.localizedCaseInsensitiveContains("reaction") { out.append(s) }
            }
        }
        for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []) {
            collect(c, depth: depth + 1, into: &out)
        }
    }

    private static func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        AXUIElementCopyAttributeValue(e, a as CFString, &v)
        return v
    }
}
