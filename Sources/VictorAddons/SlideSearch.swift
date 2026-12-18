import Foundation

/// 🔍 The slide half of Victor Search (⌘⌃3): what the slide engine answers and
/// when two paths are one deck. `SearchLayout` (VictorSearch.swift) lays the
/// answers out, `VictorSearchPanel` draws them, `SlideNavigator` opens the
/// picked slide. See `docs/victor-search.md`.

/// One hit of the slide search server (`GET /search?q=…&k=12`, best first).
struct SlideHit: Decodable, Equatable {
    let deck: String      // "Architecture/Design Principles.pptx"
    let path: String
    let slide: Int
    var hidden: Bool? = nil
    var thumb: String? = nil
    var score: Double? = nil
    var grade: Int? = nil       // 3 strong, 2 maybe, 1 long shot
    var match: Double? = nil    // 0–1, how well it matches

    var deckName: String { ((deck as NSString).lastPathComponent as NSString).deletingPathExtension }

    /// An older server sends only `score`: the tiers are cut from it then.
    var tier: Int {
        if let grade { return max(1, min(3, grade)) }
        let s = score ?? 0
        return s >= 0.45 ? 3 : s >= 0.3 ? 2 : 1
    }

    /// How long the bar under the thumbnail is, 0–1.
    var strength: Double { max(0, min(1, match ?? (score ?? 0) / 0.6)) }

    var caption: String { "\(deckName) #\(slide)" }
}

enum SlideSearch {
    static let port = 55131
    static let hitsAsked = 12
    static let debounce: TimeInterval = 0.15
    static let minQueryLength = 2

    static var baseURL: String {
        ProcessInfo.processInfo.environment["SLIDE_SEARCH_URL"] ?? "http://127.0.0.1:\(port)"
    }

    /// nil: not an answer (the engine is down, still loading, or says something else).
    static func decode(_ data: Data?, status: Int?) -> [SlideHit]? {
        guard status == 200, let data else { return nil }
        return try? JSONDecoder().decode([SlideHit].self, from: data)
    }

    /// What is typed, as the query to send — nil while it is too short to ask.
    static func query(typed: String) -> String? {
        let q = typed.trimmingCharacters(in: .whitespaces)
        return q.count >= minQueryLength ? q : nil
    }

    static func searchURL(base: String = baseURL, query: String, limit: Int = hitsAsked) -> URL? {
        guard var url = URLComponents(string: base + "/search") else { return nil }
        url.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "k", value: String(limit))]
        // "+" is a space to the server unless encoded.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return url.url
    }

    static func tierName(_ tier: Int) -> String { tier == 3 ? "Strong" : tier == 2 ? "Maybe" : "Long shot" }

    /// Same file under two paths (Google Drive shows up both as ~/My Drive and
    /// under ~/Library/CloudStorage): compared by what's on disk, not by spelling.
    static func sameFile(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        func id(_ path: String) -> NSObject? {
            (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileResourceIdentifierKey]))?
                .fileResourceIdentifier as? NSObject
        }
        guard let x = id(a), let y = id(b) else { return false }
        return x.isEqual(y)
    }

    /// Among the decks PowerPoint has open (its own spelling of each path), the
    /// one that is the file at `path`.
    static func openDeck(_ open: [String], matching path: String,
                         same: (String, String) -> Bool = sameFile) -> String? {
        open.first { !$0.isEmpty && same($0, path) }
    }

    /// What the panel can be asked (the key and the HTTP hook). `more`: the next page of
    /// slides, as scrolling to the end asks it.
    enum Action: String { case toggle, open, close, state, pick, present, more }
}

/// 📜 Slides a page at a time (2026-12-18, Victor: *„nu mai vreau să limitez la 12. Pune
/// toate, dar să apară progresiv, pe măsură ce dau scroll”*). The first answer is the mode's
/// own count (12, or 24 under ⌘3); scrolling near the end — or the wheel pushing past it, or ↓
/// on the last row — asks the same query with `k` one page larger. The engine's order does not
/// depend on `k`, so the slides already shown stay where they are and the new ones come under.
/// An answer shorter than asked is the end: the engine's cosine floor already cut the tail.
struct SlidePaging: Equatable {
    static let step = 24
    /// The engine's own cap on `k`.
    static let most = 500
    /// How close to the end of the results a scroll asks for more (about two rows of slides).
    static let margin: CGFloat = 300

    private(set) var asked: Int
    private(set) var received: Int?

    init(first: Int) { asked = first }

    /// No more to ask: not answered yet, or the last answer was the end.
    var exhausted: Bool {
        guard let received else { return true }
        return received < asked || asked >= Self.most
    }

    /// The `k` of the next page; nil when there is none.
    var next: Int? { exhausted ? nil : min(asked + Self.step, Self.most) }

    mutating func answered(_ count: Int, asked k: Int) {
        asked = k
        received = count
    }

    static func nearEnd(visibleBottom: CGFloat, total: CGFloat) -> Bool { total - visibleBottom <= margin }
}

/// 🔍 The decks themselves, found by **name** (2026-12-17, Victor: the deck
/// titles above the slides). The list is the slide index's own
/// `~/.slide-search/manifest.json` — every deck the engine knows, keyed by its
/// path under `Cursuri` — so it is exactly what the slides come from, with the
/// same folders left out. Rows are `AppEntry`s (name = the deck's name, path =
/// the .pptx), drawn and ranked like apps, under them.
enum DeckIndex {
    static var manifestURL: URL { URL(fileURLWithPath: NSHomeDirectory() + "/.slide-search/manifest.json") }
    static let maxRows = 3

    /// `Cursuri` in the Google Drive mount; the account's folder name is found, not written down.
    static func root(fileManager fm: FileManager = .default) -> String? {
        let cloud = NSHomeDirectory() + "/Library/CloudStorage"
        let drives = ((try? fm.contentsOfDirectory(atPath: cloud)) ?? []).filter { $0.hasPrefix("GoogleDrive-") }.sorted()
        return drives.map { "\(cloud)/\($0)/My Drive/Cursuri" }.first { fm.fileExists(atPath: $0) }
    }

    /// The decks of a manifest (`{"AI/AI.pptx": {…}, …}`) under `root`.
    static func decks(manifest: Data, root: String) -> [AppEntry] {
        guard let object = try? JSONSerialization.jsonObject(with: manifest) as? [String: Any] else { return [] }
        return object.keys.sorted().map { rel in
            AppEntry(name: ((rel as NSString).lastPathComponent as NSString).deletingPathExtension,
                     path: (root as NSString).appendingPathComponent(rel))
        }
    }

    static func scan() -> [AppEntry] {
        guard let root = root(), let data = try? Data(contentsOf: manifestURL) else { return [] }
        return decks(manifest: data, root: root)
    }

    /// From two characters, and only the sure matches (start of the name or of
    /// a word, initials): "contains" and the guesses would list half the decks.
    static func rank(query: String, decks: [AppEntry], usage: AppUsage, limit: Int = maxRows) -> [AppHit] {
        guard query.trimmingCharacters(in: .whitespaces).count >= SlideSearch.minQueryLength else { return [] }
        return AppRanker.rank(query: query, apps: decks, usage: usage, limit: .max)
            .filter { $0.match <= .initials }
            .prefix(limit).map { $0 }
    }

    static func isDeck(_ path: String) -> Bool { path.lowercased().hasSuffix(".pptx") }
}
