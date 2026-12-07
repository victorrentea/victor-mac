import AppKit
import Foundation

/// One `StartCalendarInterval` entry. A nil field is launchd's wildcard.
struct JobCalendarEntry: Equatable {
    var month: Int? = nil
    var day: Int? = nil
    var weekday: Int? = nil   // 0 and 7 are both Sunday, as in launchd
    var hour: Int? = nil
    var minute: Int? = nil

    /// Month **and** day set: launchd has no "run once", so a dated job fires again a year later.
    var isDated: Bool { month != nil && day != nil }
}

enum JobSchedule: Equatable {
    case keepAlive
    case atLogin
    case every(Int)                 // StartInterval, seconds
    case calendar([JobCalendarEntry])
    case onDemand

    /// A daemon (an app or server meant to stay up), as opposed to a job that runs and exits.
    var isDaemon: Bool { self == .keepAlive || self == .atLogin }

    var isOneShot: Bool {
        if case .calendar(let entries) = self { return !entries.isEmpty && entries.allSatisfy(\.isDated) }
        return false
    }
}

/// A personal LaunchAgent, as read from its plist plus `launchctl list`.
struct BackgroundJob: Equatable {
    let label: String
    let plistPath: String
    let program: String
    let schedule: JobSchedule
    /// StandardOutPath and StandardErrorPath, when set (often two files, one of them empty).
    let logPaths: [String]
    let plistModified: Date
    /// From `launchctl list`; `loaded == false` means launchd does not know the label.
    var loaded = false
    var pid: Int? = nil
    var lastExit: Int = 0

    enum Health: Equatable { case ok, running, failing, notLoaded, upcoming }
}

/// ⏰ The pure half: what a plist says, what counts as failing, when a dated job is spent.
enum BackgroundJobsPolicy {
    static let labelPrefix = "ro.victorrentea."

    /// Exits that are not the job's fault: SIGTERM / SIGKILL / SIGINT from a restart or `kill`.
    static let benignExits: Set<Int> = [-15, -9, -2]

    static func shortName(_ label: String) -> String {
        label.hasPrefix(labelPrefix) ? String(label.dropFirst(labelPrefix.count)) : label
    }

    static func schedule(_ plist: [String: Any]) -> JobSchedule {
        if let keep = plist["KeepAlive"], (keep as? Bool) ?? true { return .keepAlive }
        if let n = plist["StartInterval"] as? Int { return .every(n) }
        if let raw = plist["StartCalendarInterval"] {
            let dicts = (raw as? [[String: Any]]) ?? ((raw as? [String: Any]).map { [$0] } ?? [])
            return .calendar(dicts.map {
                JobCalendarEntry(month: $0["Month"] as? Int, day: $0["Day"] as? Int,
                                 weekday: $0["Weekday"] as? Int, hour: $0["Hour"] as? Int,
                                 minute: $0["Minute"] as? Int)
            })
        }
        if plist["RunAtLoad"] as? Bool == true { return .atLogin }
        return .onDemand
    }

    static let interpreters: Set<String> = ["sh", "bash", "zsh", "python3", "python", "node", "env", "osascript", "open"]

    /// The argument worth showing: the script, not the interpreter that runs it; for `zsh -c '…'`
    /// the command line itself, shortened.
    static func program(_ plist: [String: Any]) -> String {
        let args = (plist["ProgramArguments"] as? [String]) ?? [(plist["Program"] as? String) ?? ""]
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "-c", i + 1 < args.count { return tilde(args[i + 1]) }
            if a.hasPrefix("-") || interpreters.contains((a as NSString).lastPathComponent) { i += 1; continue }
            return tilde(a)
        }
        return tilde(args.first ?? "")
    }

    static func tilde(_ s: String) -> String {
        s.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    /// `launchctl list`: `PID\tStatus\tLabel`, PID `-` when not running.
    static func parseLaunchctlList(_ text: String) -> [String: (pid: Int?, status: Int)] {
        var out: [String: (pid: Int?, status: Int)] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 3 else { continue }
            out[String(cols[2])] = (Int(cols[0]), Int(cols[1]) ?? 0)
        }
        return out
    }

    static func health(_ job: BackgroundJob) -> BackgroundJob.Health {
        guard job.loaded else { return .notLoaded }
        if job.schedule.isDaemon {
            // An at-login launcher (start.sh) exits after opening its app; a KeepAlive one must stay up.
            if job.schedule == .keepAlive && job.pid == nil { return .failing }
            return job.pid == nil && !benignExits.contains(job.lastExit) && job.lastExit != 0 ? .failing : .ok
        }
        if job.pid != nil { return .running }
        if job.lastExit != 0 && !benignExits.contains(job.lastExit) { return .failing }
        return job.schedule.isOneShot ? .upcoming : .ok
    }

    // MARK: dated jobs

    /// The most recent moment ≤ `now` at which `entry` fired (this year's date, else last year's).
    static func lastFire(_ entry: JobCalendarEntry, now: Date, calendar: Calendar = .current) -> Date? {
        guard let month = entry.month, let day = entry.day else { return nil }
        let year = calendar.component(.year, from: now)
        for y in [year, year - 1] {
            let c = DateComponents(year: y, month: month, day: day, hour: entry.hour ?? 0, minute: entry.minute ?? 0)
            if let d = calendar.date(from: c), d <= now { return d }
        }
        return nil
    }

    /// Grace after the last date, so a Mac asleep at that minute has woken and launchd has run it.
    static let expiryGrace: TimeInterval = 24 * 3600

    /// A dated job is spent once **every** date it names has come round since the plist was written,
    /// the last one more than a day ago. Left alone it would fire again in a year.
    static func isSpent(_ job: BackgroundJob, now: Date, calendar: Calendar = .current) -> Bool {
        guard case .calendar(let entries) = job.schedule, job.schedule.isOneShot, job.pid == nil else { return false }
        let fires = entries.map { lastFire($0, now: now, calendar: calendar) }
        guard fires.allSatisfy({ $0 != nil }) else { return false }
        let dates = fires.compactMap { $0 }
        return dates.allSatisfy { $0 >= job.plistModified } && dates.max()! <= now.addingTimeInterval(-expiryGrace)
    }

    // MARK: text

    static func scheduleText(_ schedule: JobSchedule, now: Date = Date(), calendar: Calendar = .current) -> String {
        switch schedule {
        case .keepAlive: return "always on"
        case .atLogin: return "at login"
        case .onDemand: return "on demand"
        case .every(let s):
            if s % 86400 == 0 { return s == 86400 ? "daily" : "every \(s / 86400) days" }
            if s % 3600 == 0 { return "every \(s / 3600) h" }
            if s % 60 == 0 { return "every \(s / 60) min" }
            return "every \(s) s"
        case .calendar(let entries):
            if schedule.isOneShot {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_GB")
                f.dateFormat = "d MMM HH:mm"
                let shown = entries.prefix(2).compactMap { e -> String? in
                    guard let m = e.month, let d = e.day,
                          let date = calendar.date(from: DateComponents(year: 2001, month: m, day: d, hour: e.hour ?? 0, minute: e.minute ?? 0))
                    else { return nil }
                    return f.string(from: date)
                }.joined(separator: ", ")
                let more = entries.count > 2 ? " +\(entries.count - 2)" : ""
                return "once, \(shown)\(more)"
            }
            let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            let times = entries.map { e -> String in
                let t = String(format: "%02d:%02d", e.hour ?? 0, e.minute ?? 0)
                if let w = e.weekday, w >= 0, w < days.count { return "\(days[w]) \(t)" }
                if let d = e.day { return "day \(d) \(t)" }
                return e.hour == nil ? "hourly at :\(String(format: "%02d", e.minute ?? 0))" : t
            }
            let weekly = entries.allSatisfy { $0.weekday != nil }
            let monthly = entries.allSatisfy { $0.day != nil }
            let prefix = weekly ? "weekly " : monthly ? "monthly " : (entries.first?.hour == nil ? "" : "daily ")
            return prefix + times.prefix(2).joined(separator: ", ") + (times.count > 2 ? " +\(times.count - 2)" : "")
        }
    }

    static func emoji(_ health: BackgroundJob.Health) -> String {
        switch health {
        case .ok: return "✅"
        case .running: return "⏳"
        case .failing: return "❌"
        case .notLoaded: return "💤"
        case .upcoming: return "📅"
        }
    }

    static func rowTitle(_ job: BackgroundJob) -> String {
        let h = health(job)
        var t = "\(emoji(h)) \(shortName(job.label)) — \(scheduleText(job.schedule))"
        if h == .failing { t += job.schedule == .keepAlive && job.pid == nil ? " · down" : " · exit \(job.lastExit)" }
        return t
    }

    static func parentTitle(total: Int, failing: Int) -> String {
        failing == 0 ? "⏰ Background jobs (\(total))" : "⏰ Background jobs · ❌ \(failing) failing"
    }

    /// The bar item: present only while something fails.
    static func statusTitle(failing: Int) -> String { failing == 0 ? "" : "⏰❌ \(failing)" }

    /// Three groups in the submenu: what runs on a timer, what is dated, what stays up.
    static func groups(_ jobs: [BackgroundJob]) -> [[BackgroundJob]] {
        let sorted = jobs.sorted { (health($0) == .failing ? 0 : 1, shortName($0.label)) < (health($1) == .failing ? 0 : 1, shortName($1.label)) }
        return [
            sorted.filter { !$0.schedule.isDaemon && !$0.schedule.isOneShot },
            sorted.filter { $0.schedule.isOneShot },
            sorted.filter { $0.schedule.isDaemon },
        ].filter { !$0.isEmpty }
    }
}

/// ⏰ **Every personal LaunchAgent in one place** (2026-12-07, Victor: *"începe să merite să
/// organizăm cumva aceste joburi de bg regulate. devin multe"*).
///
/// Thirty `ro.victorrentea.*` agents had grown across seven folders, and nothing said when one
/// broke: `whatsapp-keepalive` had been exiting 1 unseen. This reads `~/Library/LaunchAgents`
/// itself (the plists are the registry; no second list to keep in sync) and `launchctl list`
/// every 5 minutes:
/// - **💬 → ⏰ Background jobs**: one row per job, grouped (timers · dated · daemons), with its
///   health; a click opens its log, or reveals the plist when it has none.
/// - **⏰❌ N on the menu bar** only while something fails, like 🖥️ VM only while a VM runs.
/// - **Dated jobs retire themselves.** launchd has no "run once": a `Month`+`Day` calendar job
///   fires again next year. Once every date it names has passed since the plist was written
///   (plus a day), it is booted out and its plist moved to `~/.victor-addons/expired-launchagents/`.
final class BackgroundJobs: NSObject, NSMenuDelegate {
    static let pollInterval: TimeInterval = 300
    static let autosaveName = "backgroundJobs"
    static let preferredPosition = 240
    static let agentsDir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/LaunchAgents")
    static let expiredDir = (NSHomeDirectory() as NSString).appendingPathComponent(".victor-addons/expired-launchagents")

    let menuItem = NSMenuItem(title: BackgroundJobsPolicy.parentTitle(total: 0, failing: 0), action: nil, keyEquivalent: "")
    private let submenu = NSMenu()
    private let barMenu = NSMenu()
    private var statusItem: NSStatusItem?
    private var jobs: [BackgroundJob] = []   // main thread only
    private let queue = DispatchQueue(label: "ro.victorrentea.background-jobs", qos: .utility)
    private var timer: DispatchSourceTimer?

    override init() {
        super.init()
        submenu.delegate = self
        submenu.autoenablesItems = false
        barMenu.delegate = self
        barMenu.autoenablesItems = false
        menuItem.submenu = submenu
        menuItem.isEnabled = true
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 20, repeating: Self.pollInterval, leeway: .seconds(10))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t
    }

    private func poll() {
        var found = Self.readJobs()
        let now = Date()
        let spent = found.filter { BackgroundJobsPolicy.isSpent($0, now: now) }
        for job in spent { Self.retire(job) }
        if !spent.isEmpty { found.removeAll { j in spent.contains { $0.label == j.label } } }
        DispatchQueue.main.async { [weak self] in self?.show(found) }
    }

    // MARK: - reading

    static func readJobs() -> [BackgroundJob] {
        let list = BackgroundJobsPolicy.parseLaunchctlList(run("/bin/launchctl", ["list"]))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: agentsDir)) ?? []
        return files.filter { $0.hasPrefix(BackgroundJobsPolicy.labelPrefix) && $0.hasSuffix(".plist") }.compactMap { name in
            let path = (agentsDir as NSString).appendingPathComponent(name)
            guard let data = FileManager.default.contents(atPath: path),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let label = plist["Label"] as? String else { return nil }
            let modified = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? Date()
            var job = BackgroundJob(label: label, plistPath: path,
                                    program: BackgroundJobsPolicy.program(plist),
                                    schedule: BackgroundJobsPolicy.schedule(plist),
                                    logPaths: Array(Set([plist["StandardOutPath"], plist["StandardErrorPath"]].compactMap { $0 as? String })).sorted(),
                                    plistModified: modified)
            if let entry = list[label] {
                job.loaded = true
                job.pid = entry.pid
                job.lastExit = entry.status
            }
            return job
        }
    }

    static func retire(_ job: BackgroundJob) {
        _ = run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(job.label)"])
        try? FileManager.default.createDirectory(atPath: expiredDir, withIntermediateDirectories: true)
        let dest = (expiredDir as NSString).appendingPathComponent((job.plistPath as NSString).lastPathComponent)
        try? FileManager.default.removeItem(atPath: dest)
        do {
            try FileManager.default.moveItem(atPath: job.plistPath, toPath: dest)
            overlayInfo("⏰ retired spent dated job \(job.label) → \(BackgroundJobsPolicy.tilde(dest))")
        } catch {
            overlayInfo("⏰ could not retire \(job.label): \(error.localizedDescription)")
        }
    }

    static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - showing

    private var failing: [BackgroundJob] { jobs.filter { BackgroundJobsPolicy.health($0) == .failing } }

    private func show(_ found: [BackgroundJob]) {
        let before = Set(failing.map(\.label))
        jobs = found
        let now = failing
        for job in now where !before.contains(job.label) {
            overlayInfo("⏰ background job failing: \(job.label) (exit \(job.lastExit))")
        }
        let title = BackgroundJobsPolicy.parentTitle(total: jobs.count, failing: now.count)
        if now.isEmpty {
            menuItem.attributedTitle = nil
            menuItem.title = title
        } else {
            menuItem.attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: NSColor.systemRed, .font: NSFont.menuFont(ofSize: 0),
            ])
        }
        showStatusItem(failing: now)
    }

    private func showStatusItem(failing: [BackgroundJob]) {
        guard !failing.isEmpty else {
            if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
            statusItem = nil
            return
        }
        if statusItem == nil {
            // Same notch trap as 🖥️ VM: a new item lands under the notch unless pinned near the clock.
            let key = "NSStatusItem Preferred Position \(Self.autosaveName)"
            if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(Self.preferredPosition, forKey: key) }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = Self.autosaveName
            item.isVisible = true
            item.menu = barMenu
            statusItem = item
        }
        statusItem?.button?.title = BackgroundJobsPolicy.statusTitle(failing: failing.count)
        statusItem?.button?.toolTip = failing.map { BackgroundJobsPolicy.rowTitle($0) }.joined(separator: "\n")
    }

    /// Re-read on open, so the rows are the state now, not five minutes ago.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let fresh = Self.readJobs()
        show(fresh)
        menu.removeAllItems()
        let shown = menu === barMenu ? [failing] : BackgroundJobsPolicy.groups(jobs)
        for (i, group) in shown.enumerated() {
            if i > 0 { menu.addItem(.separator()) }
            for job in group { menu.addItem(row(job)) }
        }
        if menu === barMenu {
            menu.addItem(.separator())
            let all = NSMenuItem(title: "All \(jobs.count) jobs are in 💬 → ⏰ Background jobs", action: nil, keyEquivalent: "")
            all.isEnabled = false
            menu.addItem(all)
        }
    }

    private func row(_ job: BackgroundJob) -> NSMenuItem {
        let item = NSMenuItem(title: BackgroundJobsPolicy.rowTitle(job), action: #selector(rowClicked(_:)), keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        item.representedObject = job.label
        var tip = [job.program, BackgroundJobsPolicy.tilde(job.plistPath)]
        tip += job.logPaths.map { "log: " + BackgroundJobsPolicy.tilde($0) }
        tip.append(Self.freshestLog(job) != nil ? "click: open the latest log" : "click: show the plist in Finder")
        item.toolTip = tip.joined(separator: "\n")
        return item
    }

    /// The non-empty log written last: whatsapp-keepalive's story is in its `.err`, its `.out` is empty.
    static func freshestLog(_ job: BackgroundJob) -> String? {
        job.logPaths.compactMap { path -> (String, Date)? in
            guard let a = try? FileManager.default.attributesOfItem(atPath: path),
                  (a[.size] as? Int ?? 0) > 0, let m = a[.modificationDate] as? Date else { return nil }
            return (path, m)
        }.max { $0.1 < $1.1 }?.0
    }

    @objc private func rowClicked(_ sender: NSMenuItem) {
        guard let label = sender.representedObject as? String, let job = jobs.first(where: { $0.label == label }) else { return }
        if let log = Self.freshestLog(job) {
            NSWorkspace.shared.open([URL(fileURLWithPath: log)], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Console.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: job.plistPath)])
        }
    }
}
