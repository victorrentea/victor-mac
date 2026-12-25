import Foundation

/// 🔋 **What became of the audio recorded off the charger** (2026-12-25, Victor: *"mă aștept
/// ca transcrierea continuă să proceseze audioul înregistrat … aș vrea în meniul [🎙️] să
/// scrie când o face"*). One row under the 🟢/🟠/🟥 choices, never a pill.
///
/// Fed by whisper's `BACKLOG:<json>` lines (`battery_audio.BacklogTranscriber`). An hour of
/// audio takes seconds, so "transcribing now" is rarely caught: the finished run stays
/// readable for `keep`, and audio still on disk reads as waiting.
struct BacklogStatus {
    struct Run: Equatable {
        var from: Date
        var to: Date
        var done = 0
        var total = 0
        var lines = 0
        var finishedAt: Date?
    }

    static let keep: TimeInterval = 12 * 3600
    /// Stretches committed this close together are one catch-up to him.
    static let mergeWithin: TimeInterval = 10 * 60

    private(set) var running: Run?
    private(set) var last: Run?

    mutating func handle(_ json: String, now: Date = Date()) {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let state = o["state"] as? String else { return }
        guard state != "failed" else { running = nil; return }
        guard let from = o["from"] as? Double, let to = o["to"] as? Double else { return }
        var run = Run(from: Date(timeIntervalSince1970: from), to: Date(timeIntervalSince1970: to),
                      done: o["done"] as? Int ?? 0, total: o["total"] as? Int ?? 0,
                      lines: o["lines"] as? Int ?? 0)
        switch state {
        case "running":
            running = run
        case "done":
            running = nil
            run.finishedAt = now
            if let last, let at = last.finishedAt, now.timeIntervalSince(at) < Self.mergeWithin {
                run.from = min(run.from, last.from)
                run.to = max(run.to, last.to)
                run.lines += last.lines
            }
            last = run
        default:
            break
        }
    }

    /// Whisper went away: whatever it was doing is not being done any more.
    mutating func whisperStopped() { running = nil }

    /// The row's title, or nil for no row. `waiting` = when the oldest recording still on
    /// disk began; the caller passes nil unless 🟢 is on.
    func title(waiting: Date?, now: Date = Date()) -> String? {
        if let r = running {
            return "🔋 Transcribing recording \(Self.span(r)) · \(r.done)/\(r.total)"
        }
        if let waiting { return "🔋 Recording from \(Self.clock(waiting)) waiting to be transcribed" }
        guard let r = last, let at = r.finishedAt, now.timeIntervalSince(at) < Self.keep else { return nil }
        let what = r.lines == 0 ? "no speech" : r.lines == 1 ? "1 line" : "\(r.lines) lines"
        return "🔋 Recording \(Self.span(r)) transcribed at \(Self.clock(at)) · \(what)"
    }

    /// Start of the oldest recording in `battery-audio/`, from its `.json` sidecar. A sidecar
    /// without its audio does not count: nothing would ever transcribe it.
    static func oldestWaiting(in transcriptionFolder: URL) -> Date? {
        let dir = transcriptionFolder.appendingPathComponent("battery-audio")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "pcm" }.compactMap { pcm -> Date? in
            guard let data = try? Data(contentsOf: pcm.deletingPathExtension().appendingPathExtension("json")),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let start = o["start"] as? Double else { return nil }
            return Date(timeIntervalSince1970: start)
        }.min()
    }

    private static func span(_ r: Run) -> String { "\(clock(r.from))–\(clock(r.to))" }

    private static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}
