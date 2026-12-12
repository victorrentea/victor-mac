import AppKit

/// 🔍 The notes half of Victor Search. Victor's text notes are the tabs of the
/// folder-less VS Code window — ~155 of them: session notes under `###sesiuni/`,
/// other `.txt`, and unsaved `Untitled-NNN` shown by their first line. The
/// section is meant to feel like that window's own 🔎 "Caută în notițe…" box
/// (`victor-vsc/note-search.js`): results **grouped per note**, the same notes
/// and lines in the same order, the note's links as `• https://…` rows.
///
/// Two ways to the text, same rules either way (`NoteSearchCore` is a port of
/// the extension's `search`, pinned by the same test cases):
///
/// - **Live** — VS Code is running: every window's `victor-vsc` listener
///   (`~/.walkie-talkie/ide/vscode-<pid>.json`: port + token) is asked
///   `GET /note-search`; only the notes window answers with groups. Fresher
///   than the disk (it sees what was typed a second ago), so it wins.
/// - **From disk** — no listener answers (VS Code closed): the notes window
///   keeps `~/.walkie-talkie/notes-manifest.json` (`victor-vsc/notes-manifest.js`),
///   the list of its tabs with where each one's text is — the saved file, the
///   hot-exit backup of an untitled or dirty tab, or the text itself when the
///   backup lagged. `NotesDisk` reads and searches them, cached by mtime.
///
/// Picking a row goes back to where it came from (`NotesOpener`): the listener
/// that answered, or — from disk — VS Code is launched first.

// MARK: - What a search answers

struct NoteLine: Decodable, Equatable {
    let line: Int      // 0-based
    let text: String
}

/// One note with its matching lines, as the extension's box groups them.
struct NoteGroup: Decodable, Equatable {
    let note: String      // the tab's label; an untitled tab is labelled by its first line
    let uri: String
    var saved: Bool? = nil
    var session: Bool? = nil
    var modified: Double? = nil
    var open: Bool? = nil
    var first: String? = nil    // the note's first non-empty line (the box's detail)
    let hits: [NoteLine]
    var urls: [String]? = nil

    /// What the heading says after the name.
    var marks: String {
        var parts: [String] = []
        if session == true { parts.append("session") }
        if saved == false { parts.append("unsaved") }
        if open == false { parts.append("recent") }
        return parts.joined(separator: " · ")
    }
}

/// Where a group came from, and so where its reveal goes.
enum NoteSource: Equatable {
    /// A listener that answered; `app` = that VS Code instance's pid.
    case live(port: Int, token: String, app: Int32?)
    /// The manifest; `path` = the saved file, for the fallback when VS Code will not come up.
    case disk(path: String?)
}

struct NoteResult: Equatable {
    let group: NoteGroup
    let source: NoteSource
}

/// A selectable row of the notes section, in display order.
enum NoteItem: Equatable {
    case line(group: Int, hit: Int)
    case link(group: Int, url: Int)
}

/// The notes section as drawn: the groups, cut to what the mode has room for.
struct NoteSection: Equatable {
    var results: [NoteResult] = []
    var items: [NoteItem] = []
    /// Rows under each heading, for `SearchLayout`.
    var shape: [Int] = []

    /// All: compact — the first `maxRows` lines, grouped, no links. A category:
    /// every group whole, links included.
    static func make(_ all: [NoteResult], maxRows: Int?, links: Bool) -> NoteSection {
        var section = NoteSection()
        for result in all {
            if let maxRows, section.items.count >= maxRows { break }
            let g = section.results.count
            var rows = 0
            for h in result.group.hits.indices {
                if let maxRows, section.items.count >= maxRows { break }
                section.items.append(.line(group: g, hit: h)); rows += 1
            }
            if links { for u in (result.group.urls ?? []).indices { section.items.append(.link(group: g, url: u)); rows += 1 } }
            guard rows > 0 else { continue }
            section.results.append(result)
            section.shape.append(rows)
        }
        return section
    }

    /// Where a row starts inside its group (0 = first under the heading).
    func identity(of item: NoteItem) -> String {
        switch item {
        case .line(let g, let h): return "\(results[g].group.uri)#\(results[g].group.hits[h].line)"
        case .link(let g, let u): return "\(results[g].group.uri)@\(results[g].group.urls?[u] ?? "")"
        }
    }
}

// MARK: - The matching rules (a port of victor-vsc/note-search.js)

/// The extension's `search`, in Swift, for the notes read from disk. **Not a
/// second set of rules**: the same cases as `victor-vsc/test/note-search.test.js`
/// are in `NoteSearchCoreTests`; change one side and the other's tests say so.
enum NoteSearchCore {
    /// "Adopție" → "adoptie": no diacritics, lower case.
    static func fold(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars where !(0x300...0x36F).contains(scalar.value) {
            out.append(scalar)
        }
        return String(out).lowercased()
    }

    static func terms(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// A note as searched: its lines, and the same lines folded (done once, kept with the text).
    struct Doc: Equatable {
        let key: String
        let label: String
        let lines: [String]
        let folded: [String]
        var saved = true, session = false, open = true
        var modified: Double? = nil
        var path: String? = nil

        init(key: String, label: String, text: String) {
            self.key = key; self.label = label
            lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
            folded = lines.map(NoteSearchCore.fold)
        }

        var first: String { lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?.trimmingCharacters(in: .whitespaces) ?? "" }
        var text: String { lines.joined(separator: "\n") }
    }

    struct Hit: Equatable { let line: Int; let text: String; let score: Int }
    struct Found: Equatable { let doc: Int; let best: Int; let hits: [Hit] }

    private static func has(_ line: String, _ word: String) -> Bool {
        (line as NSString).range(of: word, options: .literal).location != NSNotFound
    }

    /// Only the notes holding ALL the words (anywhere, in any order); in each,
    /// the lines with the most words first, then in the note's order; the notes
    /// with a denser line first, otherwise in the order given (the tabs' order).
    static func search(_ docs: [Doc], _ query: String, maxHitsPerDoc: Int = 5) -> [Found] {
        let words = terms(query)
        guard !words.isEmpty else { return [] }
        var out: [Found] = []
        for (d, doc) in docs.enumerated() {
            guard words.allSatisfy({ w in doc.folded.contains { has($0, w) } }) else { continue }
            var hits: [Hit] = []
            for (i, line) in doc.folded.enumerated() {
                let score = words.filter { has(line, $0) }.count
                if score > 0 { hits.append(Hit(line: i, text: doc.lines[i], score: score)) }
            }
            hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.line < $1.line }
            out.append(Found(doc: d, best: hits.first?.score ?? 0, hits: Array(hits.prefix(maxHitsPerDoc))))
        }
        // JavaScript's sort is stable: equal notes keep the order they came in.
        return out.enumerated().sorted { $0.element.best != $1.element.best ? $0.element.best > $1.element.best : $0.offset < $1.offset }
            .map(\.element)
    }

    /// The links of a note, each once, in order, without the punctuation after them.
    static func urls(_ text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"https?://[^\s<>"')\]]+"#) else { return [] }
        var seen = Set<String>(), out: [String] = []
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var url = ns.substring(with: m.range)
            while let last = url.last, ".,;:".contains(last) { url.removeLast() }
            if seen.insert(url).inserted { out.append(url) }
        }
        return out
    }

    /// The extension's `searchGroups`: what `GET /note-search` answers.
    static func groups(_ docs: [Doc], _ query: String, k: Int = 50, perDoc: Int = 5) -> [NoteGroup] {
        search(docs, query, maxHitsPerDoc: perDoc).prefix(max(1, k)).map { found in
            let doc = docs[found.doc]
            return NoteGroup(note: doc.label, uri: doc.key, saved: doc.saved, session: doc.session, modified: doc.modified,
                             open: doc.open, first: String(doc.first.prefix(300)),
                             hits: found.hits.map { h in
                                 let t = h.text.trimmingCharacters(in: .whitespaces)
                                 return NoteLine(line: h.line, text: String((t.isEmpty ? "(empty line)" : t).prefix(300)))
                             },
                             urls: urls(doc.text))
        }
    }
}

// MARK: - From disk (VS Code closed)

/// What `victor-vsc/notes-manifest.js` writes.
struct NotesManifest: Decodable, Equatable {
    struct Tab: Decodable, Equatable {
        let uri: String
        let label: String
        let kind: String            // "saved" | "untitled"
        var path: String? = nil     // the saved file
        var backup: String? = nil   // the hot-exit backup holding an untitled / dirty tab's text
        var text: String? = nil     // the text itself, when the backup lagged behind the editor
        var session: Bool? = nil
        var modified: Double? = nil
        var dirty: Bool? = nil
    }
    var version: Int? = nil
    var writtenAt: Double? = nil
    let tabs: [Tab]
}

final class NotesDisk {
    static let shared = NotesDisk()

    /// Swapped by tests and by the bench hook (`/test/victor-search/notes-source`).
    var manifestURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".walkie-talkie/notes-manifest.json")

    private struct Cached { let mtime: Date; let size: Int; let doc: NoteSearchCore.Doc }
    private var cache: [String: Cached] = [:]
    private var manifest: (mtime: Date, value: NotesManifest)?
    private let lock = NSLock()

    /// A hot-exit backup starts with one header row, `<uri> {meta}`: the text is the rest.
    static func backupBody(_ raw: String) -> String {
        guard let nl = raw.firstIndex(of: "\n") else { return "" }
        return String(raw[raw.index(after: nl)...])
    }

    private func readManifest() -> NotesManifest? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: manifestURL.path),
              let mtime = attrs[.modificationDate] as? Date else { manifest = nil; return nil }
        if let manifest, manifest.mtime == mtime { return manifest.value }
        guard let data = try? Data(contentsOf: manifestURL),
              let value = try? JSONDecoder().decode(NotesManifest.self, from: data) else { return nil }
        manifest = (mtime, value)
        return value
    }

    /// Every tab of the manifest with its text, in the tabs' order. A file is
    /// read again only when its mtime or size changed; a tab whose file is gone
    /// is left out. nil: no manifest (the extension never wrote one).
    func docs() -> [NoteSearchCore.Doc]? {
        lock.lock(); defer { lock.unlock() }
        guard let manifest = readManifest() else { return nil }
        var out: [NoteSearchCore.Doc] = []
        var alive = Set<String>()
        for tab in manifest.tabs {
            var doc: NoteSearchCore.Doc?
            if let text = tab.text {
                doc = NoteSearchCore.Doc(key: tab.uri, label: tab.label, text: text)
            } else if let file = tab.backup ?? tab.path {
                alive.insert(file)
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: file),
                      let mtime = attrs[.modificationDate] as? Date, let size = attrs[.size] as? Int,
                      size < 20 * 1024 * 1024 else { continue }
                if let hit = cache[file], hit.mtime == mtime, hit.size == size, hit.doc.key == tab.uri, hit.doc.label == tab.label {
                    doc = hit.doc
                } else if let data = FileManager.default.contents(atPath: file), !data.contains(0) {
                    let raw = String(decoding: data, as: UTF8.self)
                    let made = NoteSearchCore.Doc(key: tab.uri, label: tab.label, text: tab.backup != nil ? Self.backupBody(raw) : raw)
                    cache[file] = Cached(mtime: mtime, size: size, doc: made)
                    doc = made
                }
            }
            guard var doc else { continue }
            doc.saved = tab.kind == "saved" && tab.dirty != true
            doc.session = tab.session ?? false
            doc.modified = tab.modified
            doc.path = tab.path
            out.append(doc)
        }
        cache = cache.filter { alive.contains($0.key) }
        return out
    }

    /// The disk's answer, in the live answer's shape. nil: nothing to search in.
    func search(query: String, limit: Int) -> (results: [NoteResult], words: [String])? {
        guard let docs = docs() else { return nil }
        let paths = Dictionary(docs.map { ($0.key, $0.path) }, uniquingKeysWith: { a, _ in a })
        let groups = NoteSearchCore.groups(docs, query, k: limit)
        return (groups.map { NoteResult(group: $0, source: .disk(path: paths[$0.uri] ?? nil)) }, NoteSearchCore.terms(query))
    }
}

// MARK: - Live (VS Code running), then the disk

enum NotesSearch {
    struct Window: Equatable { let port: Int; let token: String; var app: Int32? = nil }

    private struct Answer: Decodable {
        let notes: Bool?
        let groups: [NoteGroup]?
        let words: [String]?
        /// The first shape of the route (victor-vsc 0.0.271–272): flat rows, one per matching
        /// line. A window not reloaded since still answers this way.
        let rows: [FlatRow]?
    }

    private struct FlatRow: Decodable {
        let note: String, uri: String, line: Int, text: String
        var saved: Bool? = nil, session: Bool? = nil, modified: Double? = nil, open: Bool? = nil
    }

    /// Flat rows as groups: a note's rows together, notes in the order of their first row.
    private static func grouped(_ rows: [FlatRow]) -> [NoteGroup] {
        var order: [String] = [], byURI: [String: NoteGroup] = [:]
        for row in rows {
            if let have = byURI[row.uri] {
                byURI[row.uri] = NoteGroup(note: have.note, uri: have.uri, saved: have.saved, session: have.session, modified: have.modified,
                                           open: have.open, hits: have.hits + [NoteLine(line: row.line, text: row.text)])
            } else {
                order.append(row.uri)
                byURI[row.uri] = NoteGroup(note: row.note, uri: row.uri, saved: row.saved, session: row.session, modified: row.modified,
                                           open: row.open, hits: [NoteLine(line: row.line, text: row.text)])
            }
        }
        return order.compactMap { byURI[$0] }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.8
        return URLSession(configuration: config)
    }()

    /// Swapped by the bench hook, so a test never talks to Victor's real windows.
    static var registryFolder: URL { registryOverride ?? VSCodeNotesBridge.registryFolder }
    static var registryOverride: URL?

    static func windows(in folder: URL = registryFolder) -> [Window] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("vscode-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let port = obj["port"] as? Int, let token = obj["token"] as? String else { return nil }
                return Window(port: port, token: token, app: (obj["ppid"] as? Int).map(Int32.init))
            }
    }

    /// One window's answer. nil: it has no notes to offer (not the notes
    /// window, an older extension, no answer).
    static func decode(_ data: Data?, status: Int?) -> (groups: [NoteGroup], words: [String])? {
        guard status == 200, let data, let answer = try? JSONDecoder().decode(Answer.self, from: data),
              answer.notes == true, let groups = answer.groups ?? answer.rows.map(grouped) else { return nil }
        return (groups, answer.words ?? [])
    }

    /// Several windows with notes (two folder-less windows): each one's groups
    /// are already in order, so they are dealt in turn, and the list is cut at `limit`.
    static func merge(_ perWindow: [[NoteResult]], limit: Int) -> [NoteResult] {
        var out: [NoteResult] = []
        var i = 0
        while out.count < limit, perWindow.contains(where: { i < $0.count }) {
            for rows in perWindow where i < rows.count && out.count < limit { out.append(rows[i]) }
            i += 1
        }
        return out
    }

    static func searchURL(port: Int, query: String, limit: Int) -> URL? {
        guard var c = URLComponents(string: "http://127.0.0.1:\(port)/note-search") else { return nil }
        c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "k", value: String(limit))]
        let encoded = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")   // "+" is a space unless encoded
        c.percentEncodedQuery = encoded
        return c.url
    }

    /// Live when a notes window answers; otherwise the disk. `done(results,
    /// words, source)` on the main queue; `source` is "live", "disk" or "none".
    static func search(query: String, limit: Int, windows: [Window] = windows(), disk: NotesDisk = .shared,
                       done: @escaping ([NoteResult], [String], String) -> Void) {
        func fromDisk() {
            DispatchQueue.global(qos: .userInitiated).async {
                let answer = disk.search(query: query, limit: limit)
                DispatchQueue.main.async { done(answer?.results ?? [], answer?.words ?? [], answer == nil ? "none" : "disk") }
            }
        }
        guard !windows.isEmpty else { return fromDisk() }
        let group = DispatchGroup()
        let lock = NSLock()
        var perWindow = [[NoteResult]](repeating: [], count: windows.count)
        var words: [String] = []
        var answered = false
        for (i, window) in windows.enumerated() {
            guard let url = searchURL(port: window.port, query: query, limit: limit) else { continue }
            var request = URLRequest(url: url)
            request.setValue(window.token, forHTTPHeaderField: "x-relay-token")
            group.enter()
            session.dataTask(with: request) { data, response, _ in
                if let answer = decode(data, status: (response as? HTTPURLResponse)?.statusCode) {
                    lock.lock()
                    answered = true
                    perWindow[i] = answer.groups.map {
                        NoteResult(group: $0, source: .live(port: window.port, token: window.token, app: window.app))
                    }
                    if words.isEmpty { words = answer.words }
                    lock.unlock()
                }
                group.leave()
            }.resume()
        }
        group.notify(queue: .main) {
            if answered { done(merge(perWindow, limit: limit), words, "live") } else { fromDisk() }
        }
    }

    /// Where the typed words sit in a line, to draw them stronger: accents and
    /// case ignored, like the search itself. UTF-16 ranges in `text`, merged.
    static func emphasis(in text: String, words: [String]) -> [NSRange] {
        let ns = text as NSString
        var found: [NSRange] = []
        for word in words where !word.isEmpty {
            var from = 0
            while from < ns.length {
                let r = ns.range(of: word, options: [.caseInsensitive, .diacriticInsensitive],
                                 range: NSRange(location: from, length: ns.length - from))
                if r.location == NSNotFound || r.length == 0 { break }
                found.append(r)
                from = r.location + r.length
            }
        }
        var merged: [NSRange] = []
        for r in found.sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, r.location <= last.location + last.length {
                merged[merged.count - 1] = NSRange(location: last.location,
                                                   length: max(last.location + last.length, r.location + r.length) - last.location)
            } else {
                merged.append(r)
            }
        }
        return merged
    }
}

// MARK: - Opening the picked note

/// The picked line, in VS Code. Live: straight to the listener that answered.
/// From disk: every listener is tried (VS Code may have been started since);
/// when none takes it, **VS Code is launched** — through LaunchServices, never
/// its binary — and the registry is watched until the notes window is back
/// (hot exit restores it with its untitled tabs) and takes the reveal. If that
/// does not happen in time, a saved note is still opened at its line through
/// `vscode://file/…`; an untitled one has nowhere else to be opened.
enum NotesOpener {
    static let bundleID = "com.microsoft.VSCode"
    static let launchWait: TimeInterval = 25
    /// The bench hook turns the real launch off: the bench starts its own instance.
    static var launches = true

    /// What to do when the reveal cannot be delivered.
    enum Fallback: Equatable {
        case openFile(URL)   // vscode://file/<path>:<line>
        case giveUp
    }

    static func fallback(path: String?, line: Int) -> Fallback {
        guard let path, path.hasPrefix("/"),
              let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "vscode://file\(encoded):\(line + 1)") else { return .giveUp }
        return .openFile(url)
    }

    private static func post(_ window: NotesSearch.Window, uri: String, line: Int, done: @escaping (Int?, String?) -> Void) {
        guard let url = URL(string: "http://127.0.0.1:\(window.port)/note-reveal"),
              let body = try? JSONSerialization.data(withJSONObject: ["uri": uri, "line": line]) else { return done(nil, "bad row") }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue(window.token, forHTTPHeaderField: "x-relay-token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        URLSession.shared.dataTask(with: request) { data, response, error in
            let said = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["error"] as? String
            done((response as? HTTPURLResponse)?.statusCode, said ?? error?.localizedDescription)
        }.resume()
    }

    /// The first of `windows` that takes the reveal, tried one after another.
    private static func tryEach(_ windows: [NotesSearch.Window], uri: String, line: Int,
                                done: @escaping (NotesSearch.Window?, String?) -> Void) {
        guard let window = windows.first else { return done(nil, nil) }
        post(window, uri: uri, line: line) { status, said in
            if status == 200 { done(window, nil) }
            else { tryEach(Array(windows.dropFirst()), uri: uri, line: line) { w, later in done(w, later ?? said) } }
        }
    }

    private static func activate(_ window: NotesSearch.Window) {
        DispatchQueue.main.async {
            if let pid = window.app { NSRunningApplication(processIdentifier: pid)?.activate() }
        }
    }

    /// `done(ok, message)` on the main queue.
    static func reveal(_ result: NoteResult, line: Int, done: @escaping (Bool, String) -> Void) {
        let uri = result.group.uri, name = "\(result.group.note):\(line + 1)"
        func finish(_ ok: Bool, _ message: String) { DispatchQueue.main.async { done(ok, message) } }
        switch result.source {
        case .live(let port, let token, let app):
            let window = NotesSearch.Window(port: port, token: token, app: app)
            post(window, uri: uri, line: line) { status, said in
                if status == 200 { activate(window); finish(true, name) }
                else { finish(false, "\(name) — \(said ?? "status \(status ?? 0)")") }
            }
        case .disk(let path):
            tryEach(NotesSearch.windows(), uri: uri, line: line) { window, _ in
                if let window { activate(window); return finish(true, "\(name) (VS Code was already up)") }
                if launches {
                    DispatchQueue.main.async {
                        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
                        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                            if let error { overlayError("🔍 Victor Search: VS Code did not start: \(error.localizedDescription)") }
                        }
                    }
                }
                let started = Date()
                func poll() {
                    tryEach(NotesSearch.windows(), uri: uri, line: line) { window, said in
                        if let window {
                            activate(window)
                            return finish(true, String(format: "%@ (VS Code started, %.1f s)", name, Date().timeIntervalSince(started)))
                        }
                        if Date().timeIntervalSince(started) < launchWait {
                            return DispatchQueue.global().asyncAfter(deadline: .now() + 0.4, execute: poll)
                        }
                        switch fallback(path: path, line: line) {
                        case .openFile(let url):
                            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                            finish(false, "\(name) — the notes window did not take it in \(Int(launchWait)) s (\(said ?? "no listener")); opened the file itself")
                        case .giveUp:
                            finish(false, "\(name) — the notes window did not take it in \(Int(launchWait)) s (\(said ?? "no listener"))")
                        }
                    }
                }
                poll()
            }
        }
    }
}
