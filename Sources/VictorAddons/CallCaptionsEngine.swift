import AVFoundation
import Foundation
import Speech

/// 💬 Speech → text for `CallCaptions`, **on this Mac** (2026-12-11).
///
/// Apple's `SpeechAnalyzer` + `SpeechTranscriber` (macOS 26), fed the 16 kHz
/// mono floats `CallAudioTap` takes off Zoom/Teams. Chosen over the ElevenLabs
/// socket that 🎬 Live Captions uses because these are the *participants'*
/// voices — clients — and nothing here leaves the Mac; it is also free for a
/// whole day of calls. The price: no Romanian. Checked on this Mac the same
/// day, `SpeechTranscriber.supportedLocales` lists 32 locales (en, de, fr, es,
/// it, pt, ja, ko, zh, yue), no `ro`.
///
/// Results come as **volatile** guesses that rewrite themselves, then a
/// **final** one per stretch of speech; `onText` gets both as one word list, with
/// how many of them are final, so the view can draw the guess dimmer.
///
/// **Where someone stopped talking** comes from the audio, not from the words'
/// times (2026-12-16): the transcriber folds a pause into the word beside it
/// ("Yes," 3.06–4.50 for a word spoken at 4.2), so `SpeechPauses` measures the
/// silence itself and `CallCaptionsText.breaks` finds the first word after it.
@available(macOS 26.0, *)
final class CallCaptionsEngine {
    /// Main queue: everything kept so far, finals then the current guess.
    var onText: ((CallCaptionsText.Feed) -> Void)?
    /// Main queue: a failure that stops the engine.
    var onFailed: ((String) -> Void)?

    static let inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: CallAudioTap.sampleRate,
                                        channels: 1, interleaved: false)!

    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private let lock = NSLock()
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var converter: AVAudioConverter?
    private var analyzerFormat: AVAudioFormat?
    /// Finals kept for display only; the head is cut once it grows past this.
    private static let keepWords = 150
    private var finals: [CallCaptionsText.Word] = []
    /// Words cut off the head of `finals` so far.
    private var base = 0
    /// End of the last final, in seconds of audio fed.
    private var finalsEnd = 0.0
    private var pauses = SpeechPauses(sampleRate: CallAudioTap.sampleRate)
    private var lastFedAt: TimeInterval = 0

    /// Loads (and if needed downloads) the model, then starts listening.
    /// Throws a message fit for the log.
    func start(localeID: String) async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            throw NSError(domain: "CallCaptions", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "on-device speech has no \(localeID)"])
        }
        let transcriber = {
            let p = SpeechTranscriber.Preset.progressiveTranscription
            return SpeechTranscriber(locale: locale, transcriptionOptions: p.transcriptionOptions,
                                     reportingOptions: p.reportingOptions,
                                     attributeOptions: p.attributeOptions.union([.audioTimeRange]))
        }()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            overlayInfo("CallCaptions: downloading the \(locale.identifier) speech model")
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber],
                                                                         considering: Self.inFormat),
              let conv = AVAudioConverter(from: Self.inFormat, to: format) else {
            throw NSError(domain: "CallCaptions", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "no usable analyzer audio format"])
        }
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(200))
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)

        lock.withLock {
            analyzerFormat = format
            converter = conv
            continuation = cont
            finals = []; base = 0; finalsEnd = 0; lastFedAt = 0
            pauses = SpeechPauses(sampleRate: CallAudioTap.sampleRate)
        }
        self.analyzer = analyzer

        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.handle(result)
                }
            } catch {
                let why = error.localizedDescription
                DispatchQueue.main.async { self?.onFailed?(why) }
            }
        }
        try await analyzer.start(inputSequence: stream)
        overlayInfo("CallCaptions: on-device \(locale.identifier) transcriber listening (\(format.sampleRate) Hz)")
    }

    func stop() {
        lock.lock()
        continuation?.finish()
        continuation = nil
        converter = nil
        lock.unlock()
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
    }

    /// Any thread: 16 kHz mono floats from the tap (or a test file).
    func feed(_ samples: [Float]) {
        lock.lock(); defer { lock.unlock() }
        guard let continuation, let converter, let analyzerFormat, !samples.isEmpty,
              let inBuf = AVAudioPCMBuffer(pcmFormat: Self.inFormat, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        inBuf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            inBuf.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        let ratio = analyzerFormat.sampleRate / Self.inFormat.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat: analyzerFormat,
                                         frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 32)
        else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return inBuf
        }
        guard error == nil, out.frameLength > 0 else { return }
        continuation.yield(AnalyzerInput(buffer: out))
        // The tap delivers nothing between calls: that is a pause too, though the
        // transcriber's clock (audio fed) does not see it.
        let now = ProcessInfo.processInfo.systemUptime
        if lastFedAt > 0, now - lastFedAt > SpeechPauses.minPause { pauses.gap() }
        lastFedAt = now
        pauses.feed(samples)
    }

    private func handle(_ result: SpeechTranscriber.Result) {
        let pieces = result.text.runs.map { run in
            CallCaptionsText.Piece(text: String(result.text[run.range].characters),
                                   start: run.audioTimeRange?.start.seconds ?? result.range.start.seconds,
                                   end: run.audioTimeRange?.end.seconds ?? result.range.end.seconds)
        }
        lock.lock()
        let words = CallCaptionsText.words(pieces, after: finalsEnd, pauses: pauses.found)
        var volatile: [CallCaptionsText.Word] = []
        if result.isFinal {
            finals += words
            finalsEnd = max(finalsEnd, words.last?.end ?? 0)
            pauses.forget(before: finalsEnd - 1)
            let extra = finals.count - Self.keepWords
            if extra > 0 { finals.removeFirst(extra); base += extra }
        } else {
            volatile = words
        }
        let feed = CallCaptionsText.Feed(base: base, words: finals + volatile, committed: finals.count)
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onText?(feed) }
    }
}
