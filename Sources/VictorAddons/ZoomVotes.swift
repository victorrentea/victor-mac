import Cocoa
import ApplicationServices

/// ✅❌ from Zoom itself, added to Interact's tallies in the 🗳️ Vote pill (Victor, 2026-12-11:
/// *"could you also get the reactions … from Zoom itself? The Zoom has a yes and no reaction
/// feature"*).
///
/// Zoom sums each reaction for the host at the top of the Participants panel, one button per
/// kind: `1 participant(s) send(s) Heart reaction(s)` (seen in the AX tree on 2026-12-11, a live
/// ❤️ in a 26-person meeting). That count is already in people, which is what the pill counts.
/// The Yes/No lines are **assumed** to read the same way with `Yes` / `No` — not yet seen live;
/// every kind met is logged once (`🗳️ Zoom reaction kind seen`), so a different wording shows up
/// in /tmp/victor-mac.log. Only while Zoom runs; read once a second through Accessibility, no input.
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

    /// Yes and No only: Zoom's emoji reactions (👍 included) vanish after 10 s, so a count built
    /// on them would fall back while the room still means it; the Yes/No feedback stays until
    /// the participant clears it.
    static func tally(_ lines: [String]) -> (yes: Int, no: Int) {
        var yes = 0, no = 0
        for line in lines {
            guard let (kind, n) = parse(line) else { continue }
            switch kind.lowercased() {
            case "yes": yes += n
            case "no": no += n
            default: break
            }
        }
        return (yes, no)
    }
}

final class ZoomVotes {
    /// Main thread, on every change of Zoom's Yes/No counts.
    var onChange: ((_ yes: Int, _ no: Int) -> Void)?
    private(set) var yes = 0, no = 0
    private var kindsSeen: Set<String> = []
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
        let (y, n) = ZoomVotesPolicy.tally(lines)
        DispatchQueue.main.async { [weak self] in
            guard let self, (y, n) != (self.yes, self.no) else { return }
            self.yes = y; self.no = n
            self.onChange?(y, n)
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
