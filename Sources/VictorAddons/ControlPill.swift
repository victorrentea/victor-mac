import AppKit

/// Hides macOS 27.3's "System & App Protection Override" indicator: the blue
/// pill with a count that sits in the menu bar while any app may control others
/// (Walkie, Wispr, BetterDisplay and this one, so always).
///
/// The menu bar keeps its own list of agents whose Live Activities it does not
/// draw, and one entry covers every app. The agent still believes its pill is on
/// screen, so it never puts up the white fallback icon that replaces a pill
/// turned off in System Settings. Turning it off there is what brings that
/// icon, so `turnLiveActivitiesBackOn` undoes it first. Idea and key from Barely
/// (github.com/max1874/barely, 2026-12-29).
///
/// The list is in a protected folder. macOS either lets this app read it or a
/// folder chosen once in an Open panel does, which only `GET
/// /test/control-pill?grant=1` puts up — never a launch, which may be mid-course.
enum ControlPill {
    static let agent = "com.apple.accessibility.AXVisualSupportAgent"
    private static let folder = NSHomeDirectory() + "/Library/Group Containers/com.apple.MenuBar/Library/Preferences"
    private static let domain = (folder + "/com.apple.MenuBar") as CFString
    private static let key = "MenuBarDeniedLiveActivityBundleIDs" as CFString
    private static let bookmarkKey = "menuBarSettingsBookmark"
    private static var scoped: URL?

    static func updated(_ list: [String], hiding ids: [String], hide: Bool) -> [String] {
        list.filter { !ids.contains($0) } + (hide ? ids : [])
    }

    static func start() {
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0)) else { return }
        overlayInfo("Control pill: \(set(hide: true))")
    }

    /// `hide: false` puts the pill back. Returns one line for the log and the hook.
    static func set(hide: Bool, ids: [String] = [agent]) -> String {
        guard hasAccess() else { return "no access to the menu bar's settings — GET /test/control-pill?grant=1" }
        guard let before = read() else { return "the menu bar's list could not be read" }
        let after = updated(before, hiding: ids, hide: hide)
        let revived = hide ? turnLiveActivitiesBackOn() : 0
        guard Set(after) != Set(before) else { return "already \(hide ? "hidden" : "shown") \(before), \(revived) app(s) turned back on" }
        write(after)
        guard read() == after else { write(before); return "macOS did not save the change" }
        // A pill already drawn goes only when the menu bar restarts; Control
        // Center has to go with it or its volume slider stops showing.
        let restarted = ["MenuBarAgent", "ControlCenter"].filter(restart)
        return "\(after), restarted \(restarted), \(revived) app(s) turned back on"
    }

    static func grant() -> String {
        if hasAccess() { return set(hide: true) }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: folder)
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.prompt = "Allow"
        panel.message = "Victor Mac hides the “controls your Mac” pill through the menu bar’s settings. Click Allow to give it this one folder."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, url.path == folder else { return "not allowed" }
        if let data = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
        return set(hide: true)
    }

    private static func hasAccess() -> Bool {
        if readable { return true }
        guard scoped == nil, let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return false }
        var stale = false
        scoped = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale)
        _ = scoped?.startAccessingSecurityScopedResource()
        return readable
    }

    private static var readable: Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: folder)) != nil
    }

    /// nil when the read failed: taking that for an empty list would drop what other apps put there.
    private static func read() -> [String]? {
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { return nil }
        guard let value = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { return [] }
        return value as? [String]
    }

    private static func write(_ list: [String]) {
        CFPreferencesSetValue(key, list.isEmpty ? nil : list as CFArray, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    /// The per-app switches in System Settings, through the call that pane makes.
    private static func turnLiveActivitiesBackOn() -> Int {
        let hidden = UserDefaults(suiteName: "com.apple.universalaccess")?
            .stringArray(forKey: "APIUsageLiveActivityHiddenClients") ?? []
        guard !hidden.isEmpty, let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY),
              let symbol = dlsym(lib, "_AXAPIUsageSetLiveActivityHiddenForClient") else { return 0 }
        typealias SetHidden = @convention(c) (CFString, Bool) -> Bool
        let setHidden = unsafeBitCast(symbol, to: SetHidden.self)
        hidden.forEach { _ = setHidden($0 as CFString, false) }
        return hidden.count
    }

    /// By exact path and pid, never by name; launchd starts both again at once.
    private static func restart(_ name: String) -> Bool {
        let path = "/System/Library/CoreServices/\(name).app/Contents/MacOS/\(name)"
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return pids.prefix(Int(max(count, 0))).filter { pid in
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0
                && String(cString: buffer) == path && kill(pid, SIGTERM) == 0
        }.isEmpty == false
    }
}
