import Foundation

/// Pure text rules for 💬 `CallCaptions`, kept apart so they can be tested.
enum CallCaptionsText {
    /// A stretch of transcribed text with its place in the audio, in seconds.
    struct Piece {
        let text: String
        let start: Double
        let end: Double
    }

    struct Word: Equatable {
        var text: String
        var end: Double = 0
        /// Someone paused before it: it starts a line of its own.
        var afterPause = false
    }

    /// What the pill draws: the last words of the call, `base` older ones cut off.
    struct Feed {
        var base = 0
        var words: [Word]
        /// `words[..<committed]` are final, the rest may still change.
        var committed: Int

        init(base: Int, words: [Word], committed: Int) {
            self.base = base; self.words = words; self.committed = committed
        }

        /// For the test hook: `|` between words is a pause.
        init(text: String, partial: String) {
            func parse(_ s: String) -> [Word] {
                var pause = false
                return s.replacingOccurrences(of: "|", with: " | ").split(separator: " ").compactMap {
                    if $0 == "|" { pause = true; return nil }
                    defer { pause = false }
                    return Word(text: String($0), afterPause: pause)
                }
            }
            let finals = parse(text)
            self.init(base: 0, words: finals + parse(partial), committed: finals.count)
        }
    }

    /// A lone "." is what the transcriber finalizes on a silent or noisy call
    /// (seen live 2026-12-11): it would pop the pill up with nothing to read.
    static func hasWords(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    /// The words of one result, those that follow a pause marked.
    ///
    /// A pause belongs to the first word that ends after it does, whatever that
    /// word's start says: the transcriber stretches words over silence. `after`
    /// is the end of the word before this result, so a pause already given to an
    /// earlier word is not given again. A volatile result has one time range for
    /// all its words, so only a pause around its start can be placed; one further
    /// in waits for the final.
    static func words(_ pieces: [Piece], after: Double, pauses: [SpeechPauses.Pause]) -> [Word] {
        var timed: [(text: String, start: Double, end: Double)] = []
        var glue = false
        for p in pieces {
            let parts = p.text.split(whereSeparator: \.isWhitespace).map(String.init)
            for (i, part) in parts.enumerated() {
                if i == 0, glue, p.text.first?.isWhitespace == false, let last = timed.last {
                    timed[timed.count - 1] = (last.text + part, last.start, p.end)
                } else {
                    timed.append((part, p.start, p.end))
                }
            }
            if !p.text.isEmpty { glue = p.text.last?.isWhitespace == false }
        }
        timed.removeAll { !hasWords($0.text) }
        let slack = 0.1
        var previousEnd = after
        return timed.enumerated().map { i, w in
            let sharesRange = timed.count > 1 && timed[i == 0 ? 1 : i - 1].start == w.start
            let paused = pauses.contains { p in
                p.end >= previousEnd - slack && p.end < w.end - slack / 2
                    && (!sharesRange || i == 0 && p.start <= w.start + 0.2)
            }
            previousEnd = max(previousEnd, w.end)
            return Word(text: w.text, end: w.end, afterPause: paused)
        }
    }
}

/// Finds where the call went quiet, on the clock of the audio fed so far.
struct SpeechPauses {
    struct Pause: Equatable {
        let start: Double
        let end: Double
    }
    /// Shorter than this is a breath inside a sentence.
    static let minPause = 0.8
    /// RMS under which a window is silence (−46 dBFS; Zoom and Teams send
    /// noise-suppressed voices, speech sits 20 dB and more above it).
    static let silence: Float = 0.005
    private static let window = 0.05

    private(set) var found: [Pause] = []
    private let sampleRate: Double
    private var fed = 0
    private var quietFrom: Double? = 0
    private var sum: Float = 0
    private var count = 0

    init(sampleRate: Double) { self.sampleRate = sampleRate }

    mutating func feed(_ samples: [Float]) {
        for s in samples {
            sum += s * s
            count += 1
            fed += 1
            guard Double(count) >= Self.window * sampleRate else { continue }
            let end = Double(fed) / sampleRate
            let start = end - Double(count) / sampleRate
            if (sum / Float(count)).squareRoot() < Self.silence {
                if quietFrom == nil { quietFrom = start }
            } else {
                if let from = quietFrom, start - from >= Self.minPause { found.append(Pause(start: from, end: start)) }
                quietFrom = nil
            }
            sum = 0; count = 0
        }
    }

    /// The audio itself stopped coming for a while.
    mutating func gap() {
        let now = Double(fed) / sampleRate
        found.append(Pause(start: now, end: now))
    }

    mutating func forget(before t: Double) { found.removeAll { $0.end < t } }
}
