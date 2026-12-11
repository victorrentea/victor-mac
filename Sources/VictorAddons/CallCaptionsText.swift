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
}
