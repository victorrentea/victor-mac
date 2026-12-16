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
/// - **the view**: `CallCaptionsPill`, faint at the bottom centre, solid under the
///   pointer, big and shared after a click.
///
/// A tick in the 📡 screen-share menu, remembered. The pill goes at the
/// bottom centre of the Retina — the screen that is shared and projected
/// (`NSScreen.pillScreens`; every screen's first when the lid is closed).
final class CallCaptions {
    /// The tap's rate (`CallAudioTap.sampleRate`, which is macOS 14.2+ only).
    static let sampleRate: Double = 16_000
    private static let enabledKey = "callCaptions"
    private static let localeKey = "callCaptionsLocale"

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
    private(set) var status = "off"
    private var fileFeed: DispatchSourceTimer?

    /// At launch: back on if it was left on.
    func restore() {
        if Self.isEnabled { start(on: Self.homeScreen()) }
    }

    func toggle() {
        Self.isEnabled ? setEnabled(false) : setEnabled(true)
    }

    func setEnabled(_ on: Bool, screen: NSScreen? = nil) {
        Self.isEnabled = on
        if on { start(on: screen ?? Self.homeScreen()) } else { stop() }
    }

    private func start(on screen: NSScreen) {
        pill.attach(to: screen)
        guard engine == nil else { return }
        guard #available(macOS 26.0, *) else {
            status = "needs macOS 26"
            overlayError("CallCaptions: needs macOS 26 for on-device speech")
            return
        }
        let engine = CallCaptionsEngine()
        self.engine = engine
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
                }
            }
        }
    }

    private func stop() {
        attachTap(nil)
        fileFeed?.cancel(); fileFeed = nil
        if #available(macOS 26.0, *), let engine = engine as? CallCaptionsEngine { engine.stop() }
        engine = nil
        status = "off"
        pill.detach()
    }

    static func homeScreen() -> NSScreen {
        NSScreen.pillScreens.first ?? NSScreen.main ?? NSScreen.physical[0]
    }

    // MARK: - Test hook

    /// `/test/call-captions` — `on=1|0`, `screen=ext|retina`,
    /// `hover=1|0|auto`, `big=1|0` (what a click toggles), `capturable=1|0` (small one visible to screencapture), `text=…&partial=…` (straight to the pill; `|` is a pause),
    /// `file=<audio path>` (fed at real time through the engine, as if Zoom played it).
    func handleTest(_ q: [String: String]) -> String {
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
        guard #available(macOS 26.0, *), let engine = engine as? CallCaptionsEngine else { return }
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
            engine.feed(piece)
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
