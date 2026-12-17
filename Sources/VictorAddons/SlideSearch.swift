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

    /// What the panel can be asked (the key and the HTTP hook).
    enum Action: String { case toggle, open, close, state, pick, present }
}
