import AppKit
import AVFoundation

/// 💬 **Live captions of the other side of a Zoom/Teams call** (2026-12-11, a
/// prototype). Victor: *"live captions of everything that anyone but me speaks
/// … voice coming out of the Zoom or Teams"*.
///
/// The three parts were mostly here already:
/// - **the audio**: `CallAudioTap`, Zoom's/Teams' own output tapped per process —
///   only the participants, never Victor, who is not played back to himself;
///   it gets a second listener here beside whisper's socket;
/// - **the words**: `CallCaptionsEngine`, Apple's on-device transcriber
///   (macOS 26) — nothing leaves the Mac, English only;
/// - **the view**: `CallCaptionsPill`, faint at the bottom, solid under the
///   pointer, big and shared after a click.
///
/// A tick in the 📡 screen-share menu, remembered. The pill goes at the
/// bottom of the Retina — the screen that is shared and projected
/// (`NSScreen.pillScreens`; every screen's first when the lid is closed).
final class CallCaptions {
    /// The tap's rate (`CallAudioTap.sampleRate`, which is macOS 14.2+ only).
    static let sampleRate: Double = 16_000
    private static let enabledKey = "callCaptions"
    private static let localeKey = "callCaptionsLocale"
    private static let engineKey = "callCaptionsEngine"

    /// **Which engine writes the words** (2026-12-18, Victor: *"modelul local …
    /// nu transcrie corect. Aș vrea să-mi pot alege și ElevenLabs, că plătesc"*).
    /// Local stays the default: free, and nothing leaves the Mac.
    enum Engine: String, CaseIterable {
        case local, elevenLabs = "elevenlabs"
        /// What the small label over the captions says.
        var label: String { self == .local ? "Local" : "ElevenLabs" }
    }
    static var engineChoice: Engine {
        get { UserDefaults.standard.string(forKey: engineKey).flatMap(Engine.init) ?? .local }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: engineKey) }
    }

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
    /// `defaults write ro.victorrentea.macos-addons callCaptionsLocale en-GB` to change.
    static var localeID: String { UserDefaults.standard.string(forKey: localeKey) ?? "en-US" }

    /// Set by the app: hand the tap a listener (nil detaches).
    var attachTap: ((([Float]) -> Void)?) -> Void = { _ in }
    /// Whether the tap is on a Zoom/Teams process right now — for the state route.
    var tapLive: () -> Bool = { false }

    let pill = CallCaptionsPill()
    private var engine: AnyObject?
    /// The ElevenLabs socket, when that is the engine.
    private var cloud: LiveCaptionsStream?
    /// Which engine is running now (nil: none).
    private(set) var running: Engine?
    private(set) var status = "off"
    private var fileFeed: DispatchSourceTimer?

    /// At launch: back on if it was left on.
    func restore() {
        if Self.isEnabled { start(on: Self.homeScreen()) }
    }

    func toggle() {
        Self.isEnabled ? setEnabled(false) : setEnabled(true)
    }

    /// Switching engines while on restarts the captions with the other one.
    func setEngine(_ choice: Engine) {
        Self.engineChoice = choice
        guard Self.isEnabled, running != choice else { return }
        let screen = pill.screen
        stop()
        start(on: screen ?? Self.homeScreen())
    }

    func setEnabled(_ on: Bool, screen: NSScreen? = nil) {
        Self.isEnabled = on
        if on { start(on: screen ?? Self.homeScreen()) } else { stop() }
    }

    private func start(on screen: NSScreen) {
        pill.attach(to: screen)
        guard engine == nil, cloud == nil else { return }
        pill.tag = "(\(Self.engineChoice.label))"
        if Self.engineChoice == .elevenLabs { return startCloud() }
        guard #available(macOS 26.0, *) else {
            status = "needs macOS 26"
            overlayError("CallCaptions: needs macOS 26 for on-device speech")
            return
        }
        let engine = CallCaptionsEngine()
        self.engine = engine
        running = .local
        status = "loading"
        engine.onText = { [weak self] feed in self?.pill.show(feed) }
        engine.onFailed = { [weak self] why in
            overlayError("CallCaptions: transcriber stopped: \(why)")
            self?.status = "failed: \(why)"
        }
        let localeID = Self.localeID
        Task { [weak self] in
            do {
                try await engine.start(localeID: localeID)
                DispatchQueue.main.async {
                    guard let self, self.engine === engine else { engine.stop(); return }
                    self.status = "listening"
                    self.attachTap { [weak engine] samples in engine?.feed(samples) }
                }
            } catch {
                let why = error.localizedDescription
                overlayError("CallCaptions: could not start: \(why)")
                DispatchQueue.main.async {
                    guard let self, self.engine === engine else { return }
                    self.status = "failed: \(why)"
                    self.engine = nil
                    self.running = nil
                }
            }
        }
    }

    /// ElevenLabs Scribe v2 Realtime, the 🎬 Live subtitles socket fed the call's audio.
    ///
    /// **Opened by the audio, not by the tick.** The tap only delivers while a
    /// meeting holds the mic, and a socket left without audio between two calls
    /// is closed by the server; so the first samples after none open one, and a
    /// close nobody asked for just waits for the next samples (at most one try
    /// every `retryAfter`, so a bad key does not hammer the endpoint).
    private func startCloud() {
        running = .elevenLabs
        status = "waiting for call audio"
        attachTap { [weak self] samples in self?.cloudFeed(samples) }
    }

    private static let retryAfter: TimeInterval = 10
    /// Read on the tap's thread.
    private let cloudLock = NSLock()
    private var cloudLive: LiveCaptionsStream?
    private var cloudOpening = false
    private var cloudTriedAt = Date.distantPast
    /// The audio heard while the socket opens, sent once it is up: the first
    /// words of a call are the ones nobody wants to lose. At most 10 s.
    private var cloudBacklog: [Float] = []

    private func cloudFeed(_ samples: [Float]) {
        cloudLock.lock()
        let live = cloudLive
        let open = live == nil && !cloudOpening && Date().timeIntervalSince(cloudTriedAt) > Self.retryAfter
        if open { cloudOpening = true; cloudTriedAt = Date() }
        if live == nil, cloudOpening {
            cloudBacklog += samples
            let extra = cloudBacklog.count - Int(Self.sampleRate * 10)
            if extra > 0 { cloudBacklog.removeFirst(extra) }
        }
        cloudLock.unlock()
        if let live { live.feed(samples) }
        if open { DispatchQueue.main.async { [weak self] in self?.openCloud() } }
    }

    private func openCloud() {
        guard running == .elevenLabs else { return endOpening(nil) }
        let stream = LiveCaptionsStream(source: .fed)
        cloud = stream
        status = "connecting"
        stream.onSegments = { [weak self] segments, voices, partial, dropped in
            self?.pill.show(CallCaptionsText.feed(segments: segments, voices: voices, partial: partial, dropped: dropped))
        }
        stream.onClosed = { [weak self, weak stream] why in
            guard let self, let stream, self.cloud === stream else { return }
            overlayInfo("CallCaptions: ElevenLabs closed (\(why ?? "?")) — reopens on the next call audio")
            self.status = "closed: \(why ?? "?")"
            self.cloud = nil
            self.endOpening(nil)
        }
        stream.start { [weak self, weak stream] why in
            DispatchQueue.main.async {
                guard let self, let stream, self.cloud === stream else { stream?.stop(); return }
                if let why {
                    overlayError("CallCaptions: ElevenLabs could not start: \(why)")
                    self.status = "failed: \(why)"
                    self.cloud = nil
                    return self.endOpening(nil)
                }
                self.status = "listening"
                self.endOpening(stream)
            }
        }
    }

    private func endOpening(_ live: LiveCaptionsStream?) {
        cloudLock.lock()
        // Under the lock, so the tap's next samples cannot overtake it.
        if let live, !cloudBacklog.isEmpty { live.feed(cloudBacklog) }
        cloudBacklog = []
        cloudLive = live
        cloudOpening = false
        cloudLock.unlock()
    }

    /// The app is quitting: drop the socket without touching anything else.
    func shutdown() { cloud?.abandon() }

    private func stop() {
        attachTap(nil)
        fileFeed?.cancel(); fileFeed = nil
        if #available(macOS 26.0, *), let engine = engine as? CallCaptionsEngine { engine.stop() }
        engine = nil
        cloud?.stop()
        cloud = nil
        endOpening(nil)
        cloudLock.lock(); cloudTriedAt = .distantPast; cloudLock.unlock()
        running = nil
        status = "off"
        pill.detach()
    }

    static func homeScreen() -> NSScreen {
        NSScreen.pillScreens.first ?? NSScreen.main ?? NSScreen.physical[0]
    }

    // MARK: - Test hook

    /// `/test/call-captions` — `on=1|0`, `engine=local|elevenlabs`, `screen=ext|retina`,
    /// `hover=1|0|auto`, `big=1|0` (what a click toggles), `capturable=1|0` (small one visible to screencapture), `text=…&partial=…` (straight to the pill; `|` is a pause),
    /// `file=<audio path>` (fed at real time through the engine, as if Zoom played it).
    func handleTest(_ q: [String: String]) -> String {
        if let e = q["engine"], let choice = Engine(rawValue: e) { setEngine(choice) }
        if let on = q["on"] {
            var screen: NSScreen?
            switch q["screen"] {
            case "ext": screen = NSScreen.offRetinaScreens.first
            case "retina": screen = NSScreen.pillScreens.first
            default: screen = nil
            }
            setEnabled(on == "1", screen: screen)
        }
        if let h = q["hover"] { pill.testHover = h == "auto" ? nil : h == "1" }
        if let b = q["big"] { pill.setBig(b == "1") }
        if let c = q["capturable"] { pill.testCapturable = c == "1" }
        if q["text"] != nil || q["partial"] != nil {
            pill.show(CallCaptionsText.Feed(text: q["text"] ?? "", partial: q["partial"] ?? ""))
        }
        if let path = q["file"] { feedFile(path) }
        return stateJSON()
    }

    func stateJSON() -> String {
        let f = pill.frame
        let obj: [String: Any] = [
            "enabled": Self.isEnabled, "status": status, "locale": Self.localeID,
            "engine": Self.engineChoice.rawValue, "running": running?.rawValue ?? NSNull(), "tag": pill.tag ?? NSNull(),
            "tapLive": tapLive(), "shown": pill.isShown, "hovered": pill.hovered, "big": pill.isBig,
            "fontSize": Double(pill.fontSize), "shared": pill.isShared, "lines": pill.lines, "opacity": Double(pill.opacity),
            "frame": [Double(f.minX), Double(f.minY), Double(f.width), Double(f.height)],
            "screen": pill.screen?.localizedName ?? NSNull(),
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// Plays an audio file into the engine at real time, 100 ms at a time.
    private func feedFile(_ path: String) {
        let sink: ([Float]) -> Void
        if running == .elevenLabs {
            sink = { [weak self] in self?.cloudFeed($0) }
        } else if #available(macOS 26.0, *), let engine = engine as? CallCaptionsEngine {
            sink = { [weak engine] in engine?.feed($0) }
        } else { return }
        guard let samples = Self.load16kMono(path) else {
            overlayError("CallCaptions: cannot read \(path)"); return
        }
        fileFeed?.cancel()
        let chunk = Int(CallCaptions.sampleRate / 10)
        var at = 0
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        t.schedule(deadline: .now(), repeating: 0.1)
        t.setEventHandler { [weak self] in
            // A second of silence after the file, so the last words are finalized.
            let end = samples.count + Int(CallCaptions.sampleRate) * 2
            guard at < end else { self?.fileFeed?.cancel(); return }
            let piece = at < samples.count ? Array(samples[at..<min(at + chunk, samples.count)])
                                           : [Float](repeating: 0, count: chunk)
            at += chunk
            sink(piece)
        }
        t.resume()
        fileFeed = t
    }

    static func load16kMono(_ path: String) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
              let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                           frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: inBuf)) != nil else { return nil }
        let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: CallCaptions.sampleRate,
                                      channels: 1, interleaved: false)!
        guard let conv = AVAudioConverter(from: file.processingFormat, to: outFormat) else { return nil }
        let cap = AVAudioFrameCount(Double(inBuf.frameLength) * outFormat.sampleRate / file.processingFormat.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return inBuf
        }
        guard err == nil, let ch = out.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
    }
}
