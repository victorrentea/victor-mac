import Foundation

/// 🔍 The notes half of Victor Search: Victor's text notes live as tabs of the
/// folder-less VS Code window — ~150 of them, many unsaved `Untitled-NNN` — and
/// only that window's extension host can read them. So this asks the `victor-vsc`
/// listeners (`GET /note-search`, `POST /note-reveal`; `victor-vsc/note-search.js`).
///
/// **Which window.** Every VS Code window runs its own extension host with its
/// own listener on a random loopback port, published with its token in
/// `~/.walkie-talkie/ide/vscode-<pid>.json` (the registry `VSCodeNotesBridge`
/// and Walkie Talkie already use). All of them are asked, in parallel; only the
/// notes window answers with rows — a window with a folder says `notes: false`
/// without reading anything. A row remembers the listener it came from, because
/// an `untitled:` tab exists only in its own window: the reveal goes back there.
///
/// VS Code not running, a stale registry file, an extension from before the
/// route (404), a hung host (0.8 s): no rows, and the panel shows no notes
/// section — no spinner, no error.
struct NoteHit: Decodable, Equatable {
    let note: String      // the tab's label; an untitled tab is labelled by its first line
    let uri: String
    let line: Int         // 0-based
    let text: String
    var saved: Bool? = nil
    var session: Bool? = nil
    var modified: Double? = nil
    var open: Bool? = nil

    /// The dim second line: where it is, and what kind of note.
    var subtitle: String {
        var parts = ["\(note):\(line + 1)"]
        if session == true { parts.append("session") }
        if saved == false { parts.append("unsaved") }
        if open == false { parts.append("recent") }
        return parts.joined(separator: " · ")
    }
}

/// A hit and the window it came from.
struct NoteRow: Equatable {
    let hit: NoteHit
    let port: Int
    let token: String
    /// The VS Code app process behind that window (the extension host's parent),
    /// to bring *that* instance forward — there can be two (a test bench).
    var app: Int32? = nil
}

enum NotesSearch {
    struct Window: Equatable { let port: Int; let token: String; var app: Int32? = nil }

    private struct Answer: Decodable {
        let notes: Bool?
        let rows: [NoteHit]?
        let words: [String]?
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.8
        return URLSession(configuration: config)
    }()

    static func windows(in folder: URL = VSCodeNotesBridge.registryFolder) -> [Window] {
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

    /// One window's answer. nil rows: it has no notes to offer (not the notes
    /// window, an older extension, no answer).
    static func decode(_ data: Data?, status: Int?) -> (rows: [NoteHit], words: [String])? {
        guard status == 200, let data, let answer = try? JSONDecoder().decode(Answer.self, from: data),
              answer.notes == true else { return nil }
        return (answer.rows ?? [], answer.words ?? [])
    }

    /// Several windows with notes (two folder-less windows): each one's rows are
    /// already best first, so they are dealt in turn, and the list is cut at `limit`.
    static func merge(_ perWindow: [[NoteRow]], limit: Int) -> [NoteRow] {
        var out: [NoteRow] = []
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

    /// Asks every window; `done(rows, words)` on the main queue. No window, or
    /// none with notes: empty.
    static func search(query: String, limit: Int, windows: [Window] = windows(),
                       done: @escaping ([NoteRow], [String]) -> Void) {
        guard !windows.isEmpty else { return DispatchQueue.main.async { done([], []) } }
        let group = DispatchGroup()
        let lock = NSLock()
        var perWindow = [[NoteRow]](repeating: [], count: windows.count)
        var words: [String] = []
        for (i, window) in windows.enumerated() {
            guard let url = searchURL(port: window.port, query: query, limit: limit) else { continue }
            var request = URLRequest(url: url)
            request.setValue(window.token, forHTTPHeaderField: "x-relay-token")
            group.enter()
            session.dataTask(with: request) { data, response, _ in
                if let answer = decode(data, status: (response as? HTTPURLResponse)?.statusCode) {
                    lock.lock()
                    perWindow[i] = answer.rows.map { NoteRow(hit: $0, port: window.port, token: window.token, app: window.app) }
                    if words.isEmpty { words = answer.words }
                    lock.unlock()
                }
                group.leave()
            }.resume()
        }
        group.notify(queue: .main) { done(merge(perWindow, limit: limit), words) }
    }

    /// That tab to the front of its own window, the caret on that line.
    /// `done(ok, message)` on the main queue.
    static func reveal(_ row: NoteRow, done: @escaping (Bool, String) -> Void) {
        guard let url = URL(string: "http://127.0.0.1:\(row.port)/note-reveal"),
              let body = try? JSONSerialization.data(withJSONObject: ["uri": row.hit.uri, "line": row.hit.line]) else {
            return done(false, "bad note row")
        }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue(row.token, forHTTPHeaderField: "x-relay-token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            let said = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["error"] as? String
            DispatchQueue.main.async {
                if status == 200 { done(true, "\(row.hit.note):\(row.hit.line + 1)") }
                else { done(false, "\(row.hit.note):\(row.hit.line + 1) — \(said ?? error?.localizedDescription ?? "status \(status ?? 0)")") }
            }
        }.resume()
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
