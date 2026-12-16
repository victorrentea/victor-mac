import Foundation

/// Pure text rules for 💬 `CallCaptions`, kept apart so they can be tested.
enum CallCaptionsText {
    /// `existing` + `new`, one space between, and only the last ~`keep`
    /// characters, cut at a word boundary so no half word leads.
    static func append(_ existing: String, _ new: String, keep: Int) -> String {
        let piece = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasWords(piece) else { return existing }
        let joined = existing.isEmpty ? piece : existing + " " + piece
        return tail(joined, keep: keep)
    }

    /// A lone "." is what the transcriber finalizes on a silent or noisy call
    /// (seen live 2026-12-11): it would pop the pill up with nothing to read.
    static func hasWords(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    static func tail(_ text: String, keep: Int) -> String {
        guard text.count > keep else { return text }
        let cut = String(text.suffix(keep))
        guard let space = cut.firstIndex(of: " ") else { return cut }
        return String(cut[cut.index(after: space)...])
    }

    /// The fewest leading words to drop so `fits` holds: the caption shows the
    /// *end* of what was said, never a scroll bar. `fits` is given how many
    /// leading words are dropped; returns that count (all words if none fits).
    static func wordsToDrop(total: Int, fits: (Int) -> Bool) -> Int {
        if fits(0) { return 0 }
        // Monotone: dropping more never makes it taller, so binary search.
        var lo = 0, hi = total
        while lo < hi {
            let mid = (lo + hi) / 2
            if fits(mid) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    // MARK: - Fade-out after reading time (2026-12-16)

    /// Victor: *"să facă fade-out după ce probabil le-am citit — dublu timp cât mi-ar
    /// trebui să le citesc"*. Adult silent reading is ~240 words a minute, 4 a second.
    static let readingWordsPerSecond = 4.0
    /// The "dublu timp".
    static let readingFactor = 2.0
    /// Even "yes." stays this long.
    static let minHold = 2.0

    /// Seconds a caption of `words` words stays up: twice the time to read it.
    static func readSeconds(words: Int) -> Double {
        readingFactor * Double(max(0, words)) / readingWordsPerSecond
    }

    /// When the caption may fade, all in seconds on one clock. Each new word
    /// adds its reading time to a queue that starts no earlier than `now`; the
    /// queue never runs longer than reading everything still on screen
    /// (`shownWords` — words pushed off the top need no reading), and never
    /// shorter than `minHold`.
    static func readUntil(previous: Double, now: Double, newWords: Int, shownWords: Int) -> Double {
        let queued = max(previous, now) + readSeconds(words: newWords)
        let cap = now + readSeconds(words: shownWords)
        return max(min(queued, cap), now + minHold)
    }

    /// `finals` minus what was already on screen when the caption last faded
    /// (`seen`, the finals of that moment), so the next sentence does not bring
    /// the read one back. The engine keeps only a tail of the finals, so the
    /// match is on the end of `seen`; no match means all of it scrolled out.
    static func unseen(_ finals: String, after seen: String) -> String {
        guard hasWords(seen) else { return finals }
        let anchor = tail(seen, keep: 120)
        guard !anchor.isEmpty, let r = finals.range(of: anchor, options: .backwards) else { return finals }
        return String(finals[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }
}
