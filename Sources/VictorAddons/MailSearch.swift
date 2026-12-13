import Foundation

/// 📧 The mail half of Victor Search (⌘1): threads of Victor's Gmail, searched by the same
/// local engine as the slides (`GET /mail-search` on 127.0.0.1:55131 — same child process,
/// same `X-Semantic` header: word matches first, the semantic ones once the model is in).
/// Mail shows only in its own mode, never in the default list. See `docs/victor-search.md`.
///
/// **Nothing about mail goes to the app's log**: no query, no subject, no sender — counts
/// and lengths only.
struct MailHit: Decodable, Equatable {
    let thread: String
    let subject: String
    let from: String
    let date: String            // "2026-11-30", or a full ISO timestamp
    let snippet: String
    var labels: [String]? = nil
    var messages: Int? = nil
    var attachment: Bool? = nil
    var score: Double? = nil
    var grade: Int? = nil       // 3 strong, 2 maybe, 1 long shot — the slides' scale
    var match: Double? = nil
    let url: String

    var tier: Int { max(1, min(3, grade ?? 1)) }
    /// The dim second line: who, then the part of the message that matched. The engine's
    /// snippet may itself begin with the sender (`John Smith: …`): said once.
    var detail: String {
        guard !from.isEmpty else { return snippet }
        var rest = snippet
        if rest.hasPrefix(from + ":") { rest = String(rest.dropFirst(from.count + 1)).trimmingCharacters(in: .whitespaces) }
        return rest.isEmpty ? from : "\(from) · \(rest)"
    }
}

enum MailSearch {
    static let hitsAsked = 30
    /// About ten rows show; the rest scroll.
    static let rowsVisible = 10

    /// The render hook's `engine=` word: a stub engine for a preview — on this Mac only.
    static func stubBase(_ asked: String) -> String? {
        guard let url = URL(string: asked), url.scheme == "http", url.host == "127.0.0.1", url.port != nil,
              url.path.isEmpty, url.query == nil else { return nil }
        return asked
    }

    enum Answer: Equatable {
        case hits([MailHit])
        case noIndex            // 503: the engine is up, the mail index is not built yet
    }

    /// nil: not an answer (the engine is down or still loading).
    static func decode(_ data: Data?, status: Int?) -> Answer? {
        if status == 503 { return .noIndex }
        guard status == 200, let data, let hits = try? JSONDecoder().decode([MailHit].self, from: data) else { return nil }
        return .hits(hits)
    }

    static func searchURL(base: String = SlideSearch.baseURL, query: String, limit: Int = hitsAsked) -> URL? {
        guard var url = URLComponents(string: base + "/mail-search") else { return nil }
        url.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "k", value: String(limit))]
        let encoded = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")   // "+" is a space unless encoded
        url.percentEncodedQuery = encoded
        return url.url
    }

    /// The typed words to draw stronger in a row: the query without the filters the
    /// engine understands (`from:name`, `has:attachment`, a bare year).
    static func words(of query: String) -> [String] {
        NoteSearchCore.terms(query).filter { word in
            !word.contains(":") && !(word.count == 4 && Int(word).map { (1990...2100).contains($0) } == true)
        }
    }

    private static func parse(_ text: String, calendar: Calendar) -> (date: Date, hasTime: Bool)? {
        if text.count == 10 {
            let f = DateFormatter()
            f.calendar = calendar; f.timeZone = calendar.timeZone
            f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            return f.date(from: text).map { ($0, false) }
        }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: text) { return (d, true) }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: text) { return (d, true) }
        // "2026-11-30T14:05:00", no zone: local time
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(text.prefix(19))).map { ($0, true) }
    }

    /// The date at the right of a row: today → the time (`Today` when the engine gave a
    /// day only), this year → `12 Dec`, older → `Dec 2025`. Unreadable → as given.
    static func dateLabel(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let (date, hasTime) = parse(text, calendar: calendar) else { return text }
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_GB")
        if calendar.isDate(date, inSameDayAs: now) {
            guard hasTime else { return "Today" }
            f.dateFormat = "HH:mm"
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            f.dateFormat = "d MMM"
        } else {
            f.dateFormat = "MMM yyyy"
        }
        return f.string(from: date)
    }

    /// Older than 12 months: the row is drawn greyed, so recent mail stands out (Victor, 13 Dec 2026).
    /// An unreadable date is not old.
    static func isOld(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let (date, _) = parse(text, calendar: calendar),
              let limit = calendar.date(byAdding: .month, value: -12, to: now) else { return false }
        return date < limit
    }
}
