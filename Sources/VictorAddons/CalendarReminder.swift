import Cocoa

/// 📅 The rules of the "your call starts soon" pill, pure. `CalendarReminder`
/// feeds it what `gwscli calendar list_events` printed and the clock.
///
/// Asked for on 2026-12-09 (Victor: a lunch call with Eurofunk where 50 people
/// waited seven minutes for him to join). Every event of `defaultCalendars`
/// that has a start **time** — trainings at 9:30, lunch calls, evening
/// calls alike — gets a pill `lead` before it starts, which stays until clicked
/// or until `grace` after the start, whichever comes first.
enum CalendarReminderPolicy {
    /// How long before the start the pill shows.
    static let lead: TimeInterval = 10 * 60
    /// How long after the start it takes itself down if never clicked.
    static let grace: TimeInterval = 10 * 60
    /// How often Google is asked again. Ten minutes of `lead` means a poll every
    /// five catches an event added at the last moment while still ~5 min early.
    static let pollEvery: TimeInterval = 5 * 60
    /// How far ahead a poll looks; past it, the next poll catches up.
    static let lookAhead: TimeInterval = 2 * 3600
    /// Which calendars are read, each on its own (`calendarReminder.calendars`
    /// in `UserDefaults` overrides it). The courses and the client calls —
    /// Eurofunk, MM, the coaching — are organised by "Training Victor Rentea",
    /// not the primary one; the rest (holidays, birthdays, Emma) are not calls.
    static let defaultCalendars = ["primary", "fb56bqqmtbl173p3ah8utrmf84@group.calendar.google.com"]

    struct Event: Equatable {
        let id: String
        let title: String
        let start: Date
        /// Google's `htmlLink`: opens Google Calendar with this event's details
        /// up as a dialog over the week (`Open Calendar`).
        var link: String? = nil
        /// One reminder per event *and* start: a call moved to another hour
        /// rings again at the new time.
        var key: String { "\(id)@\(Int(start.timeIntervalSince1970))" }
    }

    /// `list_events` JSON → the events worth a reminder; nil if it is not JSON.
    /// Skipped: all-day events (no `dateTime`), cancelled ones, ones Victor
    /// declined, and the non-meeting kinds (out of office, focus time, working
    /// location).
    static func decode(_ data: Data) -> [Event]? {
        // gwscli may say "Refreshing expired OAuth token..." before the JSON.
        guard let text = String(data: data, encoding: .utf8),
              let brace = text.firstIndex(of: "{"),
              let json = text[brace...].data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
        else { return nil }
        // A refusal comes as `{"content":[{"text":…}],"isError":true}`: not an empty
        // calendar. Google refuses a whole window when one event in it trips its
        // DLP policy (seen 2026-12-09 on the primary calendar, 8 and 15 Dec).
        if obj["isError"] as? Bool == true { return nil }
        let raw = obj["events"] as? [[String: Any]] ?? []
        return raw.compactMap(event)
    }

    private static let meetingTypes: Set<String> = ["", "default", "fromgmail"]

    static func event(_ e: [String: Any]) -> Event? {
        guard let id = e["id"] as? String, !id.isEmpty else { return nil }
        if (e["status"] as? String)?.lowercased() == "cancelled" { return nil }
        let type = ((e["eventType"] as? String) ?? "").lowercased().replacingOccurrences(of: "_", with: "")
        guard meetingTypes.contains(type) else { return nil }
        let attendees = e["attendees"] as? [[String: Any]] ?? []
        if attendees.contains(where: { ($0["self"] as? Bool) == true
            && ($0["responseStatus"] as? String) == "declined" }) { return nil }
        guard let start = e["start"] as? [String: Any],
              let stamp = start["dateTime"] as? String,
              let date = parseDate(stamp) else { return nil }
        let summary = (e["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Event(id: id, title: summary.isEmpty ? "(no title)" : summary, start: date,
                     link: e["htmlLink"] as? String)
    }

    /// Where `Open Calendar` goes: the event's own page (Google Calendar with the
    /// event open as a dialog), or the calendar itself when Google gave no link.
    static func openURL(_ e: Event) -> URL {
        if let s = e.link, let url = URL(string: s), url.scheme == "https" { return url }
        return URL(string: "https://calendar.google.com/calendar/r")!
    }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    /// The events whose pill should be up now, soonest first.
    static func due(_ events: [Event], now: Date, dismissed: Set<String>) -> [Event] {
        var seen = Set<String>()
        return events
            .filter { now >= $0.start.addingTimeInterval(-lead) && now < $0.start.addingTimeInterval(grace) }
            .filter { !dismissed.contains($0.key) }
            .filter { seen.insert($0.key).inserted }
            .sorted { $0.start < $1.start }
    }

    static func text(_ e: Event, alsoDue: Int = 0, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = timeZone
        f.dateFormat = "HH:mm"
        let more = alsoDue > 0 ? "  (+\(alsoDue))" : ""
        return "\(e.title) · \(f.string(from: e.start))\(more)"
    }

    /// `list_events` wants local wall-clock time with no offset.
    static func localStamp(_ d: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.string(from: d)
    }

    static func isDue(lastPoll: Date?, now: Date) -> Bool {
        guard let lastPoll else { return true }
        return now.timeIntervalSince(lastPoll) >= pollEvery
    }
}

/// 📅 A blue pill with the Google Calendar logo and the event's title, in the
/// bottom-left corner of **every screen but the Retina** — the Retina is what
/// the room sees, and a call reminder is Victor's business. Only when the Retina
/// is the only screen does the pill go there, since a reminder nobody sees is
/// worse (`NSScreen.offRetinaScreens`).
///
/// Click-only with a Dismiss button, like the ✈️ check-in pill: a hand passing
/// through the corner must not wave it away. Not clicked, it leaves by itself
/// `grace` after the start. Dismissals are kept in `UserDefaults`
/// (`calendarReminder.dismissed`), so a restart does not bring one back.
///
/// **Through `gwscli`**, Google's official Workspace CLI (plain HTTPS, ~1 s, no
/// browser, no model), one call per calendar, polled every 5 min; a 15 s tick decides what shows, from
/// the last answer, so the pill is on time even if a poll fails. The calendar
/// scope is granted once, by hand: `gwscli auth login calendar list_events`.
final class CalendarReminder {
    static let color = NSColor(srgbRed: 0x1A / 255, green: 0x73 / 255, blue: 0xE8 / 255, alpha: 0.92)
    static let fontSize: CGFloat = 24
    private static let tick: TimeInterval = 15
    private static let timeout: TimeInterval = 60
    private static let dismissedKey = "calendarReminder.dismissed"
    private static let dismissedCap = 300

    static let logo: NSImage? = {
        let b = Bundle.module
        let url = b.url(forResource: "gcal-logo", withExtension: "png", subdirectory: "Resources")
            ?? b.url(forResource: "gcal-logo", withExtension: "png")
        return url.flatMap { NSImage(contentsOf: $0) }
    }()

    private let screensProvider: () -> [NSScreen]
    private let defaults: UserDefaults
    private let now: () -> Date
    private let queue = DispatchQueue(label: "calendar-reminder", qos: .utility)
    private let cli = NSHomeDirectory() + "/.local/bin/gwscli"

    /// The last good answer per calendar: a calendar whose poll failed keeps
    /// what it had, and one refusal never blanks the others.
    private var byCalendar: [String: [CalendarReminderPolicy.Event]] = [:]
    private var events: [CalendarReminderPolicy.Event] { byCalendar.values.flatMap { $0 } }
    private var calendars: [String] {
        defaults.stringArray(forKey: "calendarReminder.calendars") ?? CalendarReminderPolicy.defaultCalendars
    }
    private var simulated: [CalendarReminderPolicy.Event] = []
    private var timer: Timer?
    private var lastPoll: Date?
    private var lastOK: Date?
    private var running = false
    private var lastResult = "never polled"
    private var lastFailure: String?
    private var banner: BottomLeftBanner?
    private var shownKey: String?
    private var shownText: String?

    init(screensProvider: @escaping () -> [NSScreen] = { NSScreen.offRetinaScreens },
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.screensProvider = screensProvider
        self.defaults = defaults
        self.now = now
    }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.pollNow() }
        let t = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in self?.onTick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func onTick() {
        if CalendarReminderPolicy.isDue(lastPoll: lastPoll, now: now()) { pollNow() }
        evaluate()
    }

    // MARK: - Polling

    /// `GET /test/calendar/poll` — ask Google now.
    func pollNow() {
        guard !running else { return }
        running = true
        lastPoll = now()
        let from = now().addingTimeInterval(-CalendarReminderPolicy.grace - 60)
        let to = now().addingTimeInterval(CalendarReminderPolicy.lookAhead)
        let ids = calendars
        queue.async { [weak self] in self?.poll(ids, from: from, to: to) }
    }

    private func poll(_ ids: [String], from: Date, to: Date) {
        guard FileManager.default.isExecutableFile(atPath: cli) else {
            finish([:], failures: ["gwscli missing at \(cli)"])
            return
        }
        var found: [String: [CalendarReminderPolicy.Event]] = [:]
        var failures: [String] = []
        for id in ids {
            var argv = [cli, "calendar", "list_events",
                        "--startTime", CalendarReminderPolicy.localStamp(from),
                        "--endTime", CalendarReminderPolicy.localStamp(to),
                        "--orderBy", "startTime", "--pageSize", "50"]
            if id != "primary" { argv += ["--calendarId", id] }
            let (status, out, err) = ToolProcess.run(argv, timeout: Self.timeout)
            if status == 0, let events = CalendarReminderPolicy.decode(out) {
                found[id] = events
            } else {
                let why = ToolProcess.tail(err.isEmpty ? (String(data: out, encoding: .utf8) ?? "") : err)
                failures.append("\(id.prefix(12)): exit \(status) \(why)")
            }
        }
        finish(found, failures: failures)
    }

    private func finish(_ found: [String: [CalendarReminderPolicy.Event]], failures: [String]) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.running = false
            for (id, events) in found { self.byCalendar[id] = events }
            let count = found.values.reduce(0) { $0 + $1.count }
            var message = "\(count) timed event(s) in the next \(Int(CalendarReminderPolicy.lookAhead / 3600)) h"
                + " from \(found.count) calendar(s)"
            if !failures.isEmpty { message += "; failed: " + failures.joined(separator: " ; ") }
            self.lastResult = "\(CalendarReminderPolicy.localStamp(self.now())) \(message)"
            if !found.isEmpty { self.lastOK = self.now() }
            let failure = failures.isEmpty ? nil : failures.joined(separator: " ; ")
            if failure == nil, self.lastFailure != nil {
                overlayInfo("📅 calendar reminder: polling works again")
            } else if let failure, failure != self.lastFailure {
                // Once per kind of failure, not every 5 min: a missing login would
                // otherwise fill the log all day.
                overlayError("📅 calendar reminder: \(failure)")
            }
            self.lastFailure = failure
            self.evaluate()
        }
    }

    // MARK: - The pill

    private var dismissed: Set<String> {
        Set(defaults.stringArray(forKey: Self.dismissedKey) ?? [])
    }

    private func remember(_ key: String) {
        var list = defaults.stringArray(forKey: Self.dismissedKey) ?? []
        list.append(key)
        if list.count > Self.dismissedCap { list.removeFirst(list.count - Self.dismissedCap) }
        defaults.set(list, forKey: Self.dismissedKey)
    }

    var dueNow: [CalendarReminderPolicy.Event] {
        CalendarReminderPolicy.due(events + simulated, now: now(), dismissed: dismissed)
    }

    func evaluate() {
        let due = dueNow
        guard let first = due.first else { takeDown(); return }
        let text = CalendarReminderPolicy.text(first, alsoDue: due.count - 1)
        if let b = banner, b.isVisible {
            if shownKey != first.key || shownText != text {
                b.updateText(text)
                shownKey = first.key
                shownText = text
            }
            return
        }
        overlayInfo("📅 calendar reminder up: \(text)")
        let b = BottomLeftBanner(screensProvider: screensProvider, hoverable: true)
        banner = b
        shownKey = first.key
        shownText = text
        b.icon = Self.logo
        b.clickOnly = true
        b.onHover = { [weak self] in self?.dismissShown() }
        // No countdown: the "auto" slot is just the top button (as on the
        // on-battery recording pill), Open Calendar over Dismiss.
        b.onHoverCountdownExpired = { [weak self] in self?.openShown() }
        b.show(text: text, backgroundColor: Self.color,
               font: NSFont.boldSystemFont(ofSize: Self.fontSize),
               autoAction: .openCalendar,
               clickAction: .dismiss)
    }

    private func takeDown() {
        guard let b = banner else { return }
        overlayInfo("📅 calendar reminder down: \(shownText ?? "?")")
        b.dismissSinking()
        banner = nil
        shownKey = nil
        shownText = nil
    }

    /// The pill was clicked: that event is done; the next one due, if any, gets
    /// a fresh pill (this one's click handler has fired once).
    func dismissShown() {
        guard let key = shownKey else { return }
        dismiss(key)
    }

    /// `Open Calendar`: the event in Google Calendar, its details up as a dialog,
    /// in the default browser. Opening it is acknowledging it, so the pill goes too.
    func openShown() {
        guard let key = shownKey,
              let e = (events + simulated).first(where: { $0.key == key }) else { return }
        let url = CalendarReminderPolicy.openURL(e)
        overlayInfo("📅 calendar reminder → open \(url.absoluteString)")
        NSWorkspace.shared.open(url)
        dismiss(key)
    }

    private func dismiss(_ key: String) {
        overlayInfo("📅 calendar reminder dismissed: \(shownText ?? key)")
        remember(key)
        takeDown()
        evaluate()
    }

    // MARK: - Test hooks

    /// `GET /test/calendar/simulate` — a fake event starting in `inSeconds`.
    func simulate(title: String = "Test call with Eurofunk", inSeconds: TimeInterval = 5 * 60) {
        let e = CalendarReminderPolicy.Event(id: "test-\(Int(now().timeIntervalSince1970))",
                                             title: title, start: now().addingTimeInterval(inSeconds))
        simulated.append(e)
        evaluate()
    }

    /// `GET /test/calendar/clear` — drop the simulated events.
    func clearSimulation() {
        simulated = []
        evaluate()
    }

    func stateJSON() -> String {
        let q = CheckInAlarm.quote
        let list = { (es: [CalendarReminderPolicy.Event]) in
            "[" + es.map { "{\"title\":\(q($0.title)),\"start\":\(q(CalendarReminderPolicy.localStamp($0.start))),\"key\":\(q($0.key))}" }
                .joined(separator: ",") + "]"
        }
        let ok = lastOK.map { q(CalendarReminderPolicy.localStamp($0)) } ?? "null"
        return "{\"running\":\(running),\"last_result\":\(q(lastResult)),\"last_ok\":\(ok),"
            + "\"events\":\(list(events)),\"simulated\":\(list(simulated)),\"due\":\(list(dueNow)),"
            + "\"visible\":\(banner?.isVisible ?? false),\"shown\":\(shownText.map(q) ?? "null")}"
    }
}
