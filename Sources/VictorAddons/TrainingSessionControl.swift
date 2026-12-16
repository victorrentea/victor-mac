import AppKit
import Foundation

/// 🎓 **The host page's three gestures, in the 💬 menu** (2026-12-16, Victor: start / resume a
/// session, start / stop the AI survey, show its results; *"că să nu mai fie nevoie să deschid"*
/// the host panel). Everything else of that page he does not use.
///
/// This app only presses the training-assistant daemon's own buttons, the same REST calls
/// `static/host-landing.js` and `static/host.js` make on 127.0.0.1:1234. The session's state
/// still arrives over the WebSocket (`session_started` / `session_ended`), never from here.
/// Main thread only; every completion lands on main.
final class TrainingSessionControl {
    static let shared = TrainingSessionControl()

    struct Folder: Equatable {
        let name: String
        var isTalk = false
    }

    struct Survey: Equatable {
        var active = false
        var revealed = false
        /// The best-answered question's count: the daemon keeps no "people who answered" total.
        var answered = 0
    }

    enum Failure: Error, Equatable {
        case message(String)
        var text: String { if case .message(let m) = self { return m } else { return "" } }
    }

    /// The daemon; `defaults write ro.victorrentea.macos-addons TrainingDaemonURL …` points a
    /// test at a stub instead.
    static var base: String {
        UserDefaults.standard.string(forKey: "TrainingDaemonURL") ?? "http://127.0.0.1:1234"
    }

    private(set) var folders: [Folder] = []
    /// nil until the daemon has answered: the rows stay hidden rather than guess.
    private(set) var survey: Survey?
    /// The session being started; Google Drive may take 15 s to give the folder a link.
    private(set) var starting: String?
    /// Something above changed: redraw the rows.
    var onChange: (() -> Void)?

    private let session: URLSession
    private let openURL: (URL) -> Void

    init(session: URLSession = .shared, openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.session = session
        self.openURL = openURL
    }

    // MARK: - Sessions

    func refreshFolders() {
        call("GET", "/api/session/folders") { [weak self] result in
            guard let self, case .success(let data) = result, let parsed = Self.parseFolders(data),
                  parsed != self.folders else { return }
            self.folders = parsed
            self.onChange?()
        }
    }

    func create(name: String, then: @escaping (Failure?) -> Void) {
        start("/api/session/create", ["name": name, "type": "workshop"], label: name, then: then)
    }

    func resume(folder: String, then: @escaping (Failure?) -> Void) {
        start("/api/session/resume", ["folder": folder], label: folder, then: then)
    }

    private func start(_ path: String, _ body: [String: Any], label: String,
                       then: @escaping (Failure?) -> Void) {
        guard starting == nil else {
            return then(.message("“\(starting ?? "")” is already starting."))
        }
        starting = label
        onChange?()
        overlayInfo("🎓 \(path) \(label)")
        // The daemon itself gives up on Drive after 15 s.
        call("POST", path, body, timeout: 25) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let failure):
                self.sessionSettled()
                then(failure)
            case .success(let data):
                // The participant view opens by itself, as it did from the host page: that is
                // where the survey's results show.
                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                if let url = (json?["join_url"] as? String).flatMap(URL.init(string:)) { self.openURL(url) }
                then(nil)
                // `session_started` follows within seconds and clears the row; if it never
                // comes, do not leave ⏳ up for good.
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                    if self?.starting == label { self?.sessionSettled() }
                }
            }
        }
    }

    /// A session started or ended, or a start failed: nothing is pending and the survey is unknown.
    func sessionSettled() {
        starting = nil
        survey = nil
        onChange?()
    }

    // MARK: - AI survey

    func refreshSurvey(then: ((Survey?) -> Void)? = nil) {
        call("GET", "/api/cur/host/aishare", timeout: 3) { [weak self] result in
            guard let self else { return }
            let fresh = (try? result.get()).flatMap(Self.parseSurvey)
            if fresh != self.survey {
                self.survey = fresh
                self.onChange?()
            }
            then?(fresh)
        }
    }

    /// Starting wipes the previous round, so a survey that is already running is left alone.
    func startSurvey(then: @escaping (Failure?) -> Void) {
        refreshSurvey { [weak self] current in
            guard let current else { return then(.message("The training assistant did not answer.")) }
            if current.active { return then(nil) }
            self?.surveyCall("/start", nil, then: then)
        }
    }

    func setResultsShown(_ shown: Bool, then: @escaping (Failure?) -> Void) {
        surveyCall("/reveal", ["revealed": shown], then: then)
    }

    /// The daemon has no "stop, keep the answers": this is the host page's 🗑️ Clear.
    func stopSurvey(then: @escaping (Failure?) -> Void) {
        surveyCall("/clear", nil, then: then)
    }

    private func surveyCall(_ path: String, _ body: [String: Any]?, then: @escaping (Failure?) -> Void) {
        overlayInfo("🤖 AI survey \(path)")
        call("POST", "/api/cur/host/aishare" + path, body) { [weak self] result in
            self?.refreshSurvey()
            if case .failure(let failure) = result { then(failure) } else { then(nil) }
        }
    }

    // MARK: - HTTP

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil,
                      timeout: TimeInterval = 8, then: @escaping (Result<Data, Failure>) -> Void) {
        guard let url = URL(string: Self.base + path) else { return then(.failure(.message("Bad daemon URL"))) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        session.dataTask(with: req) { data, response, error in
            let result: Result<Data, Failure>
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error {
                result = .failure(.message("The training assistant did not answer: \(error.localizedDescription)"))
            } else if (200..<300).contains(status) {
                result = .success(data ?? Data())
            } else {
                result = .failure(.message(Self.errorText(status: status, data: data ?? Data())))
            }
            if case .failure(let f) = result { overlayError("🎓 \(method) \(path): \(f.text)") }
            // Not `DispatchQueue.main`: while a menu is open the main queue is not drained, and
            // the rows would only learn the answer after the menu closed.
            RunLoop.main.perform(inModes: [.common]) { then(result) }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }.resume()
    }

    // MARK: - Pure

    static func errorText(status: Int, data: Data) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        for key in ["message", "detail", "error"] {
            if let text = json?[key] as? String, !text.isEmpty { return text }
        }
        return "The training assistant answered HTTP \(status)."
    }

    static func parseFolders(_ data: Data) -> [Folder]? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = json["folders"] as? [[String: Any]] else { return nil }
        return list.compactMap { f in
            (f["name"] as? String).map { Folder(name: $0, isTalk: f["session_type"] as? String == "talk") }
        }
    }

    static func parseSurvey(_ data: Data) -> Survey? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let active = json["active"] as? Bool else { return nil }
        let counts = (json["results"] as? [[String: Any]] ?? []).compactMap { $0["count"] as? Int }
        return Survey(active: active, revealed: json["revealed"] as? Bool ?? false, answered: counts.max() ?? 0)
    }

    static func resultsTitle(_ s: Survey) -> String {
        "🤖 Show AI Survey results (\(s.answered) answered)" + (s.revealed ? "  ✓" : "")
    }

    /// `2026-12-16 AI@Acme`. A `/` would make the daemon create a folder inside a folder.
    static func sessionName(date: String, topic: String) -> String? {
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let topic = clean(topic), date = clean(date)
        guard !topic.isEmpty else { return nil }
        return date.isEmpty ? topic : "\(date) \(topic)"
    }

    private static let stepPattern = #"(\.\.|\+)(?:(\d{4})-(\d{2})-(\d{1,2})|(\d{2})-(\d{1,2})|(\d{1,2}))"#
    private static let prefixRegex = try! NSRegularExpression(
        pattern: #"^(\d{4})-(\d{2})-(\d{1,2})((?:"# + stepPattern + #")*)(?:\s|$)"#)
    private static let stepRegex = try! NSRegularExpression(pattern: stepPattern)

    /// Does the folder's date prefix (`2026-12-14..15`, `2026-09-4+9`, `2026-08-31..1`) cover
    /// that day? The rules of `daemon/config.py::parse_session_folder_dates`. `day` = `yyyy-MM-dd`.
    static func covers(_ name: String, day: String) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            let c = DateComponents(year: y, month: m, day: d)
            return cal.date(from: c).flatMap { cal.dateComponents([.year, .month, .day], from: $0) == c ? $0 : nil }
        }
        func ints(_ m: NSTextCheckingResult, _ s: NSString, _ groups: ClosedRange<Int>) -> [Int] {
            groups.compactMap { m.range(at: $0).location == NSNotFound ? nil : Int(s.substring(with: m.range(at: $0))) }
        }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let whole = name as NSString
        guard parts.count == 3, let target = date(parts[0], parts[1], parts[2]),
              let m = prefixRegex.firstMatch(in: name, range: NSRange(location: 0, length: whole.length)),
              case let start = ints(m, whole, 1...3), start.count == 3,
              var prev = date(start[0], start[1], start[2]) else { return false }
        if prev == target { return true }
        let steps = whole.substring(with: m.range(at: 4)) as NSString
        for step in stepRegex.matches(in: steps as String, range: NSRange(location: 0, length: steps.length)) {
            let n = ints(step, steps, 2...7)
            let p = cal.dateComponents([.year, .month], from: prev)
            var next: Date?
            switch n.count {
            case 3: next = date(n[0], n[1], n[2])
            case 2:
                next = date(p.year!, n[0], n[1])
                if let d = next, d < prev { next = date(p.year! + 1, n[0], n[1]) }
            default:
                next = date(p.year!, p.month!, n[0])
                if next == nil || next! <= prev {   // a bare day at or before the previous one: next month
                    next = p.month! == 12 ? date(p.year! + 1, 1, n[0]) : date(p.year!, p.month! + 1, n[0])
                }
            }
            guard let next, next >= prev else { return false }
            if next == target { return true }
            if steps.substring(with: step.range(at: 1)) == "..", prev < target, target < next { return true }
            prev = next
        }
        return false
    }

    static func today(_ now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }

    /// The resume list: today's folders on top, then the newest; the rest go under "Older".
    static func resumeList(_ folders: [Folder], day: String, recent: Int = 10)
        -> (today: [Folder], recent: [Folder], older: [Folder]) {
        let today = folders.filter { covers($0.name, day: day) }
        let rest = folders.filter { f in !today.contains(f) }
        return (today, Array(rest.prefix(recent)), Array(rest.dropFirst(recent)))
    }
}

/// The two dialogs. Both are asked for by a click in the menu, so they may take the focus.
enum TrainingSessionDialogs {
    /// Date + name, as on the host's landing page. nil = cancelled.
    static func askNewSession() -> String? {
        let alert = NSAlert()
        alert.messageText = "Start a new workshop"
        let start = alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")

        let box = NSView(frame: NSRect(x: 0, y: 0, width: 330, height: 24))
        let date = NSTextField(string: TrainingSessionControl.today())
        date.frame = NSRect(x: 0, y: 0, width: 105, height: 24)
        let topic = NSTextField(string: "")
        topic.frame = NSRect(x: 113, y: 0, width: 217, height: 24)
        topic.placeholderString = "Workshop name@company"
        date.nextKeyView = topic
        topic.nextKeyView = date
        box.addSubview(date)
        box.addSubview(topic)
        alert.accessoryView = box
        alert.window.initialFirstResponder = topic

        start.isEnabled = false
        let observer = NotificationCenter.default.addObserver(
            forName: NSControl.textDidChangeNotification, object: topic, queue: nil) { _ in
            start.isEnabled = TrainingSessionControl.sessionName(date: "", topic: topic.stringValue) != nil
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return TrainingSessionControl.sessionName(date: date.stringValue, topic: topic.stringValue)
    }

    /// Stopping deletes what the room answered, with no way back.
    static func confirmStop(answered: Int) -> Bool {
        guard answered > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = "Stop the AI survey?"
        alert.informativeText = "It closes for everyone and the answers (\(answered) on the top question) are deleted."
        alert.addButton(withTitle: "Stop and delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func show(_ failure: TrainingSessionControl.Failure?, title: String) {
        guard let failure else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = failure.text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
