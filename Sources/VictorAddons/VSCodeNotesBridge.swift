import Foundation

/// A notes line written **through VS Code** when a window has the notes file open.
///
/// `SessionNotesAppender` used to append its `- 🤖` / `- 📋` lines straight to the file on disk.
/// With the notes open in VS Code and a few words typed but not saved, Victor's next ⌘S met a
/// file newer than the editor's copy — the "file is newer" conflict — and Overwrite dropped the
/// line just written (2026-12-04, several times in one workshop day). So the line now goes to the
/// victor-vsc listener of the window holding the file (`/notes-append`, `victor-vsc/notes-append.js`),
/// which inserts it into the document and saves: one writer, no conflict, his unsaved words saved
/// along. Only when no window has the file open is the disk written as before.
///
/// The windows are found through the registry every victor-vsc extension host publishes under
/// `~/.walkie-talkie/ide/vscode-<pid>.json` (port + token), the same one Walkie Talkie uses.
enum VSCodeNotesBridge {
    /// Swapped in tests, so a unit test never talks to the real windows on the machine.
    static var registryFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".walkie-talkie/ide", isDirectory: true)

    /// Per request. Loopback answers in milliseconds; this only bounds a hung extension host,
    /// and the caller may be on the main thread.
    private static let timeout: TimeInterval = 1.0

    private struct Window { let port: Int; let token: String }

    private static func windows() -> [Window] {
        let files = (try? FileManager.default.contentsOfDirectory(at: registryFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("vscode-") && $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let port = obj["port"] as? Int, let token = obj["token"] as? String else { return nil }
                return Window(port: port, token: token)
            }
    }

    /// HTTP status, or nil when the window did not answer (gone, hung).
    private static func post(_ window: Window, _ path: String, _ body: [String: Any]) -> (Int, [String: Any])? {
        guard let url = URL(string: "http://127.0.0.1:\(window.port)\(path)"),
              let payload = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue(window.token, forHTTPHeaderField: "x-relay-token")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = payload
        let done = DispatchSemaphore(value: 0)
        var result: (Int, [String: Any])?
        URLSession.shared.dataTask(with: req) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                result = (http.statusCode, json)
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 0.5)
        return result
    }

    /// Put `line` (already `- <marker> text`, no trailing newline) at the end of `file` through a
    /// VS Code window that has it open. A window with unsaved changes in it first — that is the one
    /// whose save would conflict — then any window that has it open. False = none has it open:
    /// the caller writes the disk.
    static func append(line: String, to file: URL) -> Bool {
        let all = windows()
        var answering: [Window] = []
        for w in all {
            guard let (status, _) = post(w, "/notes-append", ["path": file.path, "line": line, "onlyIfDirty": true]) else { continue }
            if status == 200 { return true }
            if status == 409 { answering.append(w) } // open here, nothing unsaved
        }
        for w in answering {
            if post(w, "/notes-append", ["path": file.path, "line": line])?.0 == 200 { return true }
        }
        return false
    }

    /// The undo of `append`: remove the last copy of `line` through the window holding the file.
    /// False = no window has it open any more; the caller removes it from the disk.
    static func unappend(line: String, from file: URL) -> Bool {
        for w in windows() {
            if post(w, "/notes-unappend", ["path": file.path, "line": line])?.0 == 200 { return true }
        }
        return false
    }
}
