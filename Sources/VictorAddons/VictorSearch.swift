import Foundation

/// 🔍 Victor Search (⌘⌃3), the part with no window in it: which apps a query
/// finds and in what order, how apps and slides share one panel, how the
/// arrows walk it, and when the slide engine is started. `VictorSearchPanel`
/// draws it. See `docs/victor-search.md`.

// MARK: - The keys

/// ⌘Space is Victor Search's since 2026-12-12 (⌘⌃3 stays). Spotlight's own
/// shortcut is left enabled in System Settings: this app's tap swallows the key
/// before Spotlight sees it, so with the app not running — or with this flag
/// off — ⌘Space is Spotlight again by itself. To give the key back without a
/// redeploy: `defaults write ro.victorrentea.macos-addons VictorSearch.commandSpace -bool false`
/// (read on every ⌘Space, like `ScrollReversalSettings`; no restart).
enum VictorSearchKey {
    static let commandSpaceKey = "VictorSearch.commandSpace"
    static let space = 49   // kVK_Space

    /// A key never written means taken.
    static var commandSpaceEnabled: Bool {
        UserDefaults.standard.object(forKey: commandSpaceKey) as? Bool ?? true
    }

    /// Space with ⌘ **alone**: ⌘⌥Space (Finder search), ⌃Space and ⌃⌥Space
    /// (input sources), ⌃⌘Space (the emoji picker) and ⇧⌘Space stay the system's.
    static func isCommandSpace(keyCode: Int, command: Bool, control: Bool, option: Bool, shift: Bool) -> Bool {
        keyCode == space && command && !control && !option && !shift
    }

    static func takes(keyCode: Int, command: Bool, control: Bool, option: Bool, shift: Bool,
                      enabled: Bool = commandSpaceEnabled) -> Bool {
        enabled && isCommandSpace(keyCode: keyCode, command: command, control: control, option: option, shift: shift)
    }
}

// MARK: - Apps

struct AppEntry: Equatable, Hashable {
    let name: String   // "Visual Studio Code", no ".app"
    let path: String
}

enum AppIndex {
    /// Where apps live. Read by directory scan — never through Spotlight's index.
    static var roots: [String] {
        ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
         NSHomeDirectory() + "/Applications", "/System/Library/CoreServices/Applications"]
    }

    /// Every `.app` directly in a root, or one folder down (`/Applications/Some Suite/X.app`).
    /// The first root wins when a name shows up twice.
    static func scan(roots: [String] = roots, fileManager fm: FileManager = .default) -> [AppEntry] {
        var seen = Set<String>(), apps: [AppEntry] = []
        func add(_ dir: String, _ item: String) {
            let name = (item as NSString).deletingPathExtension
            guard !name.hasPrefix("."), seen.insert(name.lowercased()).inserted else { return }
            apps.append(AppEntry(name: name, path: (dir as NSString).appendingPathComponent(item)))
        }
        for root in roots {
            for item in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted() {
                if item.hasSuffix(".app") { add(root, item); continue }
                let sub = (root as NSString).appendingPathComponent(item)
                var isDir: ObjCBool = false
                guard !item.hasPrefix("."), !roots.contains(sub),
                      fm.fileExists(atPath: sub, isDirectory: &isDir), isDir.boolValue else { continue }
                for inner in ((try? fm.contentsOfDirectory(atPath: sub)) ?? []).sorted() where inner.hasSuffix(".app") {
                    add(sub, inner)
                }
            }
        }
        return apps
    }
}

/// How a query finds an app, best first.
enum AppMatch: Int, Comparable {
    case namePrefix     // "chr" → Chrome Remote Desktop, "mic" → Microsoft PowerPoint
    case wordPrefix     // "pow" → Microsoft PowerPoint, "code" → Visual Studio Code
    case initials       // "vsc" → Visual Studio Code
    case contains       // "point" → Microsoft PowerPoint
    case typo           // "chrmoe" → Google Chrome (one edit or swap away)
    case subsequence    // "pwpt" → PowerPoint

    static func < (a: AppMatch, b: AppMatch) -> Bool { a.rawValue < b.rawValue }

    /// Typed the way the name starts: good enough to be preselected.
    var isPrefix: Bool { self <= .initials }
}

enum AppMatcher {
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    /// "Microsoft PowerPoint" → microsoft, powerpoint, power, point (words, and
    /// the parts of a CamelCase word), folded.
    static func words(_ name: String) -> [String] {
        var out: [String] = []
        for token in name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            out.append(fold(String(token)))
            var parts: [String] = [], current = ""
            var previousLower = false
            for ch in token {
                if ch.isUppercase, previousLower, !current.isEmpty { parts.append(current); current = "" }
                current.append(ch)
                previousLower = ch.isLowercase
            }
            if !current.isEmpty { parts.append(current) }
            if parts.count > 1 { out.append(contentsOf: parts.map(fold)) }
        }
        return out
    }

    /// First letters of the words as written — "Visual Studio Code" → vsc — and,
    /// when a word is CamelCase, also of its parts: "IntelliJ IDEA" → ii, iji.
    static func initials(_ name: String) -> [String] {
        let tokens = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let plain = fold(String(tokens.compactMap(\.first)))
        var camel = ""
        for token in tokens {
            var previousLower = false
            for (i, ch) in token.enumerated() {
                if i == 0 || (ch.isUppercase && previousLower) { camel.append(ch) }
                previousLower = ch.isLowercase
            }
        }
        let folded = fold(camel)
        return folded == plain ? [plain] : [plain, folded]
    }

    /// Edits to turn `a` into `b`, a swap of two neighbours counting as one.
    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[a.count][b.count]
    }

    static func isSubsequence(_ q: String, of text: String) -> Bool {
        var it = text.makeIterator()
        for ch in q {
            var found = false
            while let next = it.next() { if next == ch { found = true; break } }
            if !found { return false }
        }
        return true
    }

    /// nil: the query does not find this app. From the first character.
    static func match(query: String, name: String) -> AppMatch? {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return nil }
        let folded = fold(name)
        if folded.hasPrefix(q) { return .namePrefix }
        let words = words(name)
        if words.contains(where: { $0.hasPrefix(q) }) { return .wordPrefix }
        // Several words typed: "studio co" → Visual Studio Code.
        if q.contains(" "), folded.contains(" " + q) { return .wordPrefix }
        if q.count >= 2, initials(name).contains(where: { $0.hasPrefix(q) }) { return .initials }
        if q.count >= 2, folded.contains(q) { return .contains }
        // Guesses, from four characters, and only on a word that starts with the
        // same letter (three letters one edit apart find half the Applications folder).
        guard q.count >= 4, let first = q.first else { return nil }
        let candidates = words.filter { $0.first == first }
        // One slip of the finger: against the start of the word, as long as the
        // query, one shorter or one longer (a letter missed or doubled).
        for word in candidates {
            for length in [q.count, q.count - 1, q.count + 1] where length >= 3 && length <= word.count {
                if editDistance(q, String(word.prefix(length))) <= 1 { return .typo }
            }
        }
        // Letters skipped inside one word, at least two fifths of it typed: "pwpt" → powerpoint.
        if candidates.contains(where: { q.count * 5 >= $0.count * 2 && isSubsequence(q, of: $0) }) { return .subsequence }
        return nil
    }
}

/// What the panel remembers about launches: how often and when last.
struct AppUsage: Codable, Equatable {
    struct Entry: Codable, Equatable { var count: Int; var last: Date }
    var launches: [String: Entry] = [:]   // by app path

    mutating func noteLaunch(_ path: String, at now: Date = Date()) {
        launches[path] = Entry(count: (launches[path]?.count ?? 0) + 1, last: now)
    }

    /// Launch count, fading with a 30-day half-life since the last launch.
    func score(_ path: String, now: Date = Date()) -> Double {
        guard let e = launches[path] else { return 0 }
        let days = max(0, now.timeIntervalSince(e.last)) / 86400
        return Double(e.count) * pow(0.5, days / 30)
    }

    static func load(from url: URL) -> AppUsage {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AppUsage.self, from: $0) } ?? AppUsage()
    }

    func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

struct AppHit: Equatable {
    let app: AppEntry
    let match: AppMatch
}

enum AppRanker {
    static let maxRows = 5
    /// The guesses (typo, subsequence) only fill in when few apps start that way.
    static let guessesBelow = 3

    /// Prefix matches first, the apps launched most (and most recently) on top;
    /// then how well the name matches, shorter names, the alphabet. Guesses
    /// come after every prefix match, and only when there are few of those.
    static func rank(query: String, apps: [AppEntry], usage: AppUsage = AppUsage(), now: Date = Date(),
                     limit: Int = maxRows) -> [AppHit] {
        let hits = apps.compactMap { app in AppMatcher.match(query: query, name: app.name).map { AppHit(app: app, match: $0) } }
        func ordered(_ group: [AppHit]) -> [AppHit] {
            group.sorted { a, b in
                let ua = usage.score(a.app.path, now: now), ub = usage.score(b.app.path, now: now)
                if ua != ub { return ua > ub }
                if a.match != b.match { return a.match < b.match }
                if a.app.name.count != b.app.name.count { return a.app.name.count < b.app.name.count }
                return a.app.name.localizedCaseInsensitiveCompare(b.app.name) == .orderedAscending
            }
        }
        let sure = ordered(hits.filter { $0.match <= .contains })
        let guesses = sure.count < guessesBelow ? ordered(hits.filter { $0.match > .contains }) : []
        return Array((sure + guesses).prefix(limit))
    }
}

// MARK: - One panel, several sources

/// What the panel searches. `all` — the default at every open — is **apps and
/// slides** only: mail and notes are never asked or shown there, each has its
/// own mode (⌘-digit while the panel is key, or a click on its badge), with
/// the panel to itself.
enum SearchMode: String, Equatable, CaseIterable {
    case all, mail, notes, slides

    struct Category: Equatable {
        let digit: Int
        let mode: SearchMode
        let title: String
        let symbol: String   // SF Symbol: in the field for a mode without a badge, and a badge's fallback icon
        /// A badge at the field's right end, always visible (Gmail ⌘1, VS Code ⌘2).
        var badge = false
    }

    /// ⌘1…⌘3. Adding a category is one line here (plus its case above); one whose
    /// source is not built yet says so in a quiet line (`sourceReady`).
    static let categories: [Category] = [
        Category(digit: 1, mode: .mail, title: "Mail", symbol: "envelope.fill", badge: true),
        Category(digit: 2, mode: .notes, title: "Notes", symbol: "note.text", badge: true),
        Category(digit: 3, mode: .slides, title: "Slides", symbol: "rectangle.on.rectangle"),
    ]

    var category: Category? { Self.categories.first { $0.mode == self } }

    /// ⌘-digit: a category's digit selects it; the active one's digit, or ⌘0,
    /// goes back to All. nil: not a digit of ours (⌘4…⌘9) — the key is left alone.
    /// Nothing is typed into the field either way.
    func pressing(digit: Int) -> SearchMode? {
        if digit == 0 { return .all }
        guard let hit = Self.categories.first(where: { $0.digit == digit }) else { return nil }
        return hit.mode == self ? .all : hit.mode
    }

    /// Which sources a mode asks and shows: the default → apps and slides; a
    /// category → itself alone.
    var sources: Set<SearchMode> { self == .all ? [.all, .slides] : [self] }

    /// `.all` as a source stands for the apps (they have no mode of their own).
    func shows(_ source: SearchMode) -> Bool { sources.contains(source) }

    /// The badges of the field, left to right.
    static var badges: [Category] { categories.filter(\.badge) }

    /// How many results a source gets: a few in All, where it shares the panel;
    /// more when it has the panel to itself.
    var appRows: Int { 4 }
    /// A category whose source is not built yet (none now: Mail got its source on 2026-12-12).
    var sourceReady: Bool { true }
    /// Notes have the panel to themselves: every matching note, grouped, links included (it scrolls).
    var noteRows: Int? { nil }
    var noteGroups: Int { 50 }
    var noteLinks: Bool { true }
    var slideHits: Int { self == .slides ? 24 : 12 }
}

/// What is selected: an app row, a note row or a slide of the grid.
enum SearchSelection: Equatable {
    case app(Int)
    case mail(Int)
    case note(Int)
    case slide(Int)
}

/// The quiet line under the slides.
enum SlideNote: Equatable {
    case starting            // the engine is not up yet
    case searching           // asked, no answer yet
    case semanticLoading     // word matches are in; the model is still loading
    case noMatch(String)
    case notSetUp(String)    // a category with its key and no source yet
    case mailNoIndex         // the engine is up, the mail index is not built
    case mailStarting        // the engine is not up yet (mail mode)

    var text: String {
        switch self {
        case .starting: return "Slide search is starting…"
        case .searching: return "Searching…"
        case .semanticLoading: return "Loading semantic search…"
        case .noMatch(let q): return "Nothing matches “\(q)”"
        case .notSetUp(let what): return "\(what) search is not set up yet"
        case .mailNoIndex: return "Mail index is not built yet"
        case .mailStarting: return "Mail search is starting…"
        }
    }
    var spins: Bool { self == .semanticLoading || self == .starting || self == .mailStarting }
}

/// Where everything under the search field goes — Spotlight's own metrics
/// (measured on macOS 26.7, see the doc): rows 56 pt tall and 10 pt in from the
/// sides, separators 20 pt in, 11 pt of air above and below. Sections in this
/// order, each only when it has something: **Apps, Notes, Slides**, a thin
/// divider between two that are both there. Flipped coordinates, origin at the
/// top of the results area.
struct SearchLayout: Equatable {
    static let width: CGFloat = 640
    static let fieldHeight: CGFloat = 56
    static let rowHeight: CGFloat = 56, rowInset: CGFloat = 10, pad: CGFloat = 11
    /// The notes are a list of lines under note headings, like the VS Code box they mirror:
    /// single-line rows, lower than Spotlight's 56 pt app rows.
    static let noteHeadingHeight: CGFloat = 28, noteRowHeight: CGFloat = 32
    static let contentInset: CGFloat = 20
    static let columns = 3, gap: CGFloat = 12
    static let thumb = CGSize(width: 192, height: 108)
    static let captionHeight: CGFloat = 21, headerHeight: CGFloat = 16, noteHeight: CGFloat = 36

    struct Cell: Equatable { let hit: SlideHit; let thumb: CGRect; let caption: CGRect }
    struct Header: Equatable { let tier: Int; let rect: CGRect }

    private(set) var appRows: [CGRect] = []
    /// Mail threads (⌘1 only): Spotlight's two-line rows.
    private(set) var mailRows: [CGRect] = []
    /// One heading per note that has matching lines (the extension's box groups them the same way)…
    private(set) var noteHeadings: [CGRect] = []
    /// …and under it its lines and links: the selectable rows, in display order across the groups.
    private(set) var noteRows: [CGRect] = []
    /// Between two sections that both exist: after the apps, after the notes.
    private(set) var dividers: [CGRect] = []
    private(set) var headers: [Header] = []
    private(set) var cells: [Cell] = []
    /// Cell indices, row by row, across the tiers.
    private(set) var rows: [[Int]] = []
    private(set) var note: CGRect?
    private(set) var height: CGFloat = 0

    /// `noteGroups`: how many rows each note's group has (its heading is added here).
    init(apps: Int, mail: Int = 0, noteGroups: [Int] = [], slides: [SlideHit], note hasNote: Bool) {
        let notes = noteGroups.reduce(0, +)
        let slideSection = !slides.isEmpty || hasNote
        guard apps > 0 || mail > 0 || notes > 0 || slideSection else { return }
        var y = Self.pad
        func row() -> CGRect {
            defer { y += Self.rowHeight }
            return CGRect(x: Self.rowInset, y: y, width: Self.width - 2 * Self.rowInset, height: Self.rowHeight)
        }
        var sectionBefore = false
        func divide() {
            guard sectionBefore else { return }
            y += Self.pad - 1
            dividers.append(CGRect(x: Self.contentInset, y: y, width: Self.width - 2 * Self.contentInset, height: 1))
            y += 1 + Self.pad - 1
        }
        if apps > 0 {
            for _ in 0..<apps { appRows.append(row()) }
            sectionBefore = true
        }
        if mail > 0 {
            divide()
            for _ in 0..<mail { mailRows.append(row()) }
            sectionBefore = true
        }
        if notes > 0 {
            divide()
            for count in noteGroups where count > 0 {
                noteHeadings.append(CGRect(x: Self.contentInset, y: y, width: Self.width - 2 * Self.contentInset,
                                           height: Self.noteHeadingHeight))
                y += Self.noteHeadingHeight
                for _ in 0..<count {
                    noteRows.append(CGRect(x: Self.rowInset, y: y, width: Self.width - 2 * Self.rowInset, height: Self.noteRowHeight))
                    y += Self.noteRowHeight
                }
                y += 4
            }
            y -= 4
            sectionBefore = true
        }
        if slideSection {
            divide()
            if sectionBefore { y -= Self.pad - 5 }   // the tier label brings its own air
        }
        for tier in [3, 2, 1] {
            let group = slides.filter { $0.tier == tier }
            if group.isEmpty { continue }
            headers.append(Header(tier: tier, rect: CGRect(x: Self.contentInset, y: y, width: Self.width - 2 * Self.contentInset,
                                                           height: Self.headerHeight)))
            y += Self.headerHeight + 4
            for (i, hit) in group.enumerated() {
                let column = i % Self.columns
                if column == 0 {
                    if i > 0 { y += Self.thumb.height + Self.captionHeight + 14 }
                    rows.append([])
                }
                let x = Self.contentInset + CGFloat(column) * (Self.thumb.width + Self.gap)
                let thumb = CGRect(origin: CGPoint(x: x, y: y), size: Self.thumb)
                rows[rows.count - 1].append(cells.count)
                cells.append(Cell(hit: hit, thumb: thumb,
                                  caption: CGRect(x: x + 1, y: thumb.maxY + 4, width: Self.thumb.width - 2,
                                                  height: Self.captionHeight - 4)))
            }
            y += Self.thumb.height + Self.captionHeight + 10
        }
        if hasNote {
            note = CGRect(x: Self.contentInset, y: y, width: Self.width - 2 * Self.contentInset, height: Self.noteHeight)
            y += Self.noteHeight
        }
        height = y + (slideSection && !hasNote ? 2 : Self.pad)
    }

    /// The plate drawn behind the selected slide, Spotlight's row highlight scaled to a cell.
    func highlight(slide i: Int) -> CGRect { cells[i].thumb.union(cells[i].caption).insetBy(dx: -6, dy: -6) }

    func rect(of selection: SearchSelection) -> CGRect? {
        switch selection {
        case .app(let i): return i < appRows.count ? appRows[i] : nil
        case .mail(let i): return i < mailRows.count ? mailRows[i] : nil
        case .note(let i): return i < noteRows.count ? noteRows[i] : nil
        case .slide(let i): return i < cells.count ? highlight(slide: i) : nil
        }
    }

    func hit(at p: CGPoint) -> SearchSelection? {
        if let i = appRows.firstIndex(where: { $0.contains(p) }) { return .app(i) }
        if let i = mailRows.firstIndex(where: { $0.contains(p) }) { return .mail(i) }
        if let i = noteRows.firstIndex(where: { $0.contains(p) }) { return .note(i) }
        if let i = cells.firstIndex(where: { $0.thumb.union($0.caption).contains(p) }) { return .slide(i) }
        return nil
    }

    /// Everything that ↑/↓ steps through, top to bottom: each app, each note,
    /// then each **row** of the grid (the column is kept inside the grid).
    private enum Stop: Equatable { case app(Int), mail(Int), note(Int), slideRow(Int) }
    private var stops: [Stop] {
        appRows.indices.map(Stop.app) + mailRows.indices.map(Stop.mail) + noteRows.indices.map(Stop.note) + rows.indices.map(Stop.slideRow)
    }

    /// The arrow keys. Up and down walk the app rows, the note rows, then the
    /// grid's rows (the next tier's when a tier ends); left and right only move
    /// among slides, in reading order — on a row they stay with the text field (nil).
    func move(from selection: SearchSelection?, dx: Int, dy: Int) -> SearchSelection? {
        guard let selection else { return nil }
        var column = 0
        let here: Stop
        switch selection {
        case .app(let i): here = .app(i)
        case .mail(let i): here = .mail(i)
        case .note(let i): here = .note(i)
        case .slide(let i):
            if dx != 0 { return .slide(max(0, min(cells.count - 1, i + dx))) }
            guard let row = rows.firstIndex(where: { $0.contains(i) }), let c = rows[row].firstIndex(of: i) else { return selection }
            here = .slideRow(row); column = c
        }
        if dx != 0 { return nil }
        let all = stops
        guard let at = all.firstIndex(of: here), all.indices.contains(at + dy) else { return selection }
        switch all[at + dy] {
        case .app(let i): return .app(i)
        case .mail(let i): return .mail(i)
        case .note(let i): return .note(i)
        case .slideRow(let r): return .slide(rows[r][min(column, rows[r].count - 1)])
        }
    }

    /// What Return opens before any arrow was pressed: the best app when the
    /// query is how its name (or a word, or its initials) starts; else the first
    /// note; else the first slide; else whatever there is.
    static func defaultSelection(apps: [AppHit], mail: Int = 0, notes: Int = 0, slides: Int) -> SearchSelection? {
        if let first = apps.first, first.match.isPrefix { return .app(0) }
        if mail > 0 { return .mail(0) }
        if notes > 0 { return .note(0) }
        if slides > 0 { return .slide(0) }
        return apps.isEmpty ? nil : .app(0)
    }
}

/// Where the panel goes on a screen: centred, its field about a quarter down;
/// it grows downwards, its top edge staying put.
struct SearchPlacement: Equatable {
    /// Cocoa coordinates (y grows up): the panel's left edge and its top edge.
    let x: CGFloat
    let top: CGFloat
    /// How far down the screen lets it grow.
    let room: CGFloat

    init(visibleFrame f: CGRect) {
        x = (f.midX - SearchLayout.width / 2).rounded()
        top = (f.maxY - f.height * 0.22).rounded()
        room = top - f.minY - 24
    }

    init(x: CGFloat, top: CGFloat, room: CGFloat) { self.x = x; self.top = top; self.room = room }

    /// How much of the results shows at once: all that the screen lets — except mail, which
    /// stops at ten rows (a sliver of the eleventh says there is more) and scrolls.
    static func visible(results: CGFloat, mode: SearchMode) -> CGFloat {
        mode == .mail ? min(results, 2 * SearchLayout.pad + CGFloat(MailSearch.rowsVisible) * SearchLayout.rowHeight) : results
    }

    /// The panel's frame with `results` points of rows and slides under the field.
    func frame(results: CGFloat) -> CGRect {
        let height = min(room, SearchLayout.fieldHeight + (results == 0 ? 0 : results + 1))
        return CGRect(x: x, y: top - height, width: SearchLayout.width, height: height)
    }
}

// MARK: - The slide engine's lifecycle

/// What `X-Semantic` (and `/health`'s `"semantic"`) says about the model.
enum SemanticState: String, Equatable {
    case loading, ready, failed

    /// No header: an engine from before the contract, always ready.
    init(header: String?) {
        self = header.flatMap { SemanticState(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) } ?? .ready
    }

    init(healthBody: Data?) {
        let value = healthBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["semantic"] as? String
        self.init(header: value)
    }
}

/// Victor Mac owns the slide engine (`slide-search serve`): started when the
/// panel opens, if nothing answers on its port; never two of them.
enum SlideEnginePolicy {
    enum Step: Equatable {
        case use      // something answers: ours or one left by a previous instance
        case wait     // our child is still starting
        case spawn
    }

    static func onPanelOpen(healthAnswers: Bool, childRunning: Bool) -> Step {
        if healthAnswers { return .use }
        return childRunning ? .wait : .spawn
    }

    static let idleExitSeconds = 600

    static var arguments: [String] { ["serve", "--exit-on-stdin-eof", "--idle-exit", String(idleExitSeconds)] }

    /// After a spawn that died at once (a broken env, a taken port), not again for a minute.
    static func maySpawn(lastSpawn: Date?, lastExit: Date?, now: Date = Date()) -> Bool {
        guard let lastSpawn, let lastExit, lastExit.timeIntervalSince(lastSpawn) < 5 else { return true }
        return now.timeIntervalSince(lastExit) >= 60
    }
}
