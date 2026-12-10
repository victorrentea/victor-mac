import AppKit
import AVFoundation
import CoreImage
import QuartzCore
import Vision

/// 👤 **Face shadow**: while Zoom shares the Retina in the "As background" layout,
/// a faint 20 % shadow of Victor sits on the Retina exactly where the room sees
/// him cut out over the slides, so he knows what his own outline covers.
///
/// Victor, 2026-12-10: *"what I liked about [🪞 Mirror] is the shadow that was
/// showing under my face … can we just draw my shade under the face as recorded
/// by Zoom? … if that goes a bit inwards by ten percent, not to show me a hollow,
/// that's fine"* — and then *"not only face, the shape of my own image"*. The
/// 🪞 Virtual Desktop drew the same shadow, but it filmed the whole Retina at
/// 30 fps into an invisible screen to do it; here Zoom does the compositing and
/// this only draws the shadow.
///
/// **Where.** The frame Zoom composites Victor into is the one 🔊 `ZoomSharePrep`
/// drags into place: bottom-right, a third of the width, 16:9. Each placement
/// records what it really reached (`FaceShadowSettings.measured`), and a
/// calibration set by hand (`/test/face-shadow?w=&right=&bottom=&calibrate=1`)
/// wins over it — Zoom's preview is a 16:9 canvas and the Retina is not 16:9,
/// so how the preview maps onto the shared screen is a guess until it is seen
/// from the remote side once.
///
/// **What shape.** Zoom's own cut-out is never shown locally, so the outline
/// comes from our own read of the same camera: Vision person segmentation with
/// 🪞 Mirror's original recipe (`Tune`), plus Mirror's inner glow so the shadow
/// still reads on a black slide; `inset` can pull it inward (a fraction of the
/// frame's height, off by default). The device format is re-pinned, never changed, so
/// the meeting's feed is untouched; frames are scaled by the output.
///
/// **Box** is the fallback: the same frame as a rounded 20 % rectangle, no
/// camera at all. **Off** draws nothing. One submenu in 📡, `FaceShadowSettings.mode`.
///
/// Out of any capture (`sharingType = .none`) and out of 🔎 `ShareZoom`'s film
/// (`windowIDs`), at Mirror's silhouette level: above ShareZoom, under Victor Effects.
enum FaceShadowMode: String, CaseIterable {
    case off, silhouette, box

    var title: String {
        switch self {
        case .off: return "Off"
        case .silhouette: return "Silhouette"
        case .box: return "Box"
        }
    }
}

/// Where Zoom's camera frame sits on the shared screen, as fractions of that
/// screen: `width` of its width, `right` the gap to the right edge (of the
/// width), `bottom` the gap to the bottom edge (of the height). The height
/// follows from the camera's 16:9.
struct FaceShadowFrame: Equatable {
    var width: CGFloat
    var right: CGFloat
    var bottom: CGFloat

    static let cameraAspect: CGFloat = 16.0 / 9.0
    /// `ZoomSharePrep`'s target: a third of the width, flush bottom-right.
    static let standard = FaceShadowFrame(width: 1.0 / 3.0, right: 0, bottom: 0)

    /// The rectangle on a screen, Cocoa coordinates (bottom-left origin).
    func rect(on screen: CGRect) -> CGRect {
        let w = (width * screen.width).rounded()
        let h = (w / Self.cameraAspect).rounded()
        return CGRect(x: screen.maxX - right * screen.width - w,
                      y: screen.minY + bottom * screen.height,
                      width: w, height: h)
    }

    /// From what Accessibility reads in Zoom's picker: the cut-out inside the
    /// preview, both top-left. Nil for a degenerate preview.
    static func measured(cutout: CGRect, preview: CGRect) -> FaceShadowFrame? {
        guard preview.width > 1, preview.height > 1, cutout.width > 1 else { return nil }
        return FaceShadowFrame(width: cutout.width / preview.width,
                               right: max(0, (preview.maxX - cutout.maxX) / preview.width),
                               bottom: max(0, (preview.maxY - cutout.maxY) / preview.height))
    }

    var asArray: [Double] { [Double(width), Double(right), Double(bottom)] }

    init(width: CGFloat, right: CGFloat, bottom: CGFloat) {
        self.width = width; self.right = right; self.bottom = bottom
    }

    init?(array: [Double]?) {
        guard let a = array, a.count == 3, (0.05...1).contains(a[0]) else { return nil }
        self.init(width: a[0], right: a[1], bottom: a[2])
    }
}

enum FaceShadowSettings {
    static let modeKey = "FaceShadow.mode"
    static let measuredKey = "FaceShadow.measured"
    static let calibratedKey = "FaceShadow.calibrated"
    static let mirrorKey = "FaceShadow.mirror"
    static let insetKey = "FaceShadow.inset"

    /// Default **silhouette**: Victor asked for it by name.
    static var mode: FaceShadowMode {
        get { UserDefaults.standard.string(forKey: modeKey).flatMap(FaceShadowMode.init) ?? .silhouette }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modeKey) }
    }

    /// Last cut-out `ZoomSharePrep` reached in the picker.
    static var measured: FaceShadowFrame? {
        get { FaceShadowFrame(array: UserDefaults.standard.array(forKey: measuredKey) as? [Double]) }
        set { UserDefaults.standard.set(newValue?.asArray, forKey: measuredKey) }
    }

    /// Set by hand from a look at the remote side; wins over `measured`.
    static var calibrated: FaceShadowFrame? {
        get { FaceShadowFrame(array: UserDefaults.standard.array(forKey: calibratedKey) as? [Double]) }
        set { UserDefaults.standard.set(newValue?.asArray, forKey: calibratedKey) }
    }

    static var frame: FaceShadowFrame { calibrated ?? measured ?? .standard }

    /// Whether to flip the camera picture. Zoom sends the remote side an
    /// *unmirrored* picture, so off by default; one raised hand settles it.
    static var mirror: Bool {
        get { UserDefaults.standard.bool(forKey: mirrorKey) }
        set { UserDefaults.standard.set(newValue, forKey: mirrorKey) }
    }

    /// How far the outline is pulled inward, as a fraction of the frame's height.
    static var inset: CGFloat {
        get { (UserDefaults.standard.object(forKey: insetKey) as? Double).map { CGFloat($0) } ?? 0 }
        set { UserDefaults.standard.set(Double(newValue), forKey: insetKey) }
    }

    /// Pure: whether the shadow is drawn at all.
    static func shouldShow(mode: FaceShadowMode, zoomSharing: Bool, forced: Bool?) -> Bool {
        guard mode != .off else { return false }
        return forced ?? zoomSharing
    }
}

final class FaceShadow: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {

    /// Called when the panel's window appears, so 🔎 ShareZoom stops filming it.
    var onWindowsChanged: (() -> Void)?

    /// Windows 🔎 `ShareZoom` must leave out of its film.
    var windowIDs: [CGWindowID] {
        guard let panel, panel.windowNumber > 0 else { return [] }
        return [CGWindowID(panel.windowNumber)]
    }

    private(set) var zoomSharing = false
    /// `/test/face-shadow?force=1|0|auto`: shown or hidden regardless of the share.
    private(set) var forced: Bool?
    /// `/test/face-shadow?screen=ext`: draw on an external screen, never on the
    /// projected Retina, while testing.
    private var testOnExternal = false

    private var panel: NSPanel?
    private let shadowLayer = CALayer()
    private let maskLayer = CALayer()
    private let glowLayer = CALayer()
    private var shownMode: FaceShadowMode = .off

    // Camera — touched on `cameraQueue` only, except `session` (main).
    private let cameraQueue = DispatchQueue(label: "ro.victorrentea.macos-addons.face-shadow", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var cameraName: String?
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let segmentation: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private var lastFace = CMTime.invalid

    /// 🪞 Mirror's own numbers (2026-10-15), on Victor's word (2026-12-10: *"use the
    /// one we've originally developed"*): `.balanced` at 24 fps from the 720p frame,
    /// σ 5 glow at 0.4, no erosion, no blur. A first cut ran `.fast` at 8 fps from
    /// 360p, eroded 3 % and blurred — the outline did not look like his; and Mirror
    /// had already **rejected `.fast`**: it keyed the microphone in as "person".
    struct Tune {
        var fps: Double = 24
        var quality: VNGeneratePersonSegmentationRequest.QualityLevel = .balanced
        var alpha: CGFloat = 0.2
        var glowAlpha: Float = 0.4
        var glowSigma: CGFloat = 5
        /// Render size of the mask (points of the frame, capped): set on main.
        var size: CGSize = .zero
        var mirror = false
        var inset: CGFloat = 0
    }
    private var tune = Tune()
    private let lock = NSLock()
    private var statFrames = 0
    private var statSegMs = 0.0
    private var statRenderMs = 0.0
    private var statSince = CACurrentMediaTime()

    override init() {
        super.init()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.apply()
        }
    }

    /// Launch: ask for the camera now, never mid-share in front of the room.
    func start() {
        if FaceShadowSettings.mode == .silhouette,
           AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in }
        }
    }

    /// Main thread. The debounced "Zoom is sharing" edge.
    func setZoomSharing(_ sharing: Bool) {
        zoomSharing = sharing
        apply()
    }

    func setForced(_ value: Bool?, external: Bool) {
        forced = value
        testOnExternal = external
        apply()
    }

    /// Main thread. Brings the drawing in line with mode, share and screens.
    func apply() {
        let mode = FaceShadowSettings.mode
        let show = FaceShadowSettings.shouldShow(mode: mode, zoomSharing: zoomSharing, forced: forced)
        guard show, let screen = targetScreen() else {
            hide()
            return
        }
        let frame = FaceShadowSettings.frame.rect(on: screen.frame)
        let panel = ensurePanel()
        panel.setFrame(frame, display: false)
        layout(mode: mode, size: frame.size)
        if !panel.isVisible {
            panel.orderFrontRegardless()
            overlayInfo("👤 face shadow ON (\(mode.rawValue)) at \(Int(frame.minX)),\(Int(frame.minY)) "
                        + "\(Int(frame.width))×\(Int(frame.height))")
            onWindowsChanged?()
        }
        if mode == .silhouette { startCamera() } else { stopCamera() }
    }

    private func hide() {
        stopCamera()
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        maskLayer.contents = nil
        glowLayer.contents = nil
        overlayInfo("👤 face shadow OFF")
    }

    private func targetScreen() -> NSScreen? {
        if testOnExternal { return NSScreen.offRetinaScreens.first { !$0.isBuiltIn } }
        return NSScreen.physical.first(where: \.isBuiltIn)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Mirror's silhouette level: above 🔎 ShareZoom (+ 3) — the shadow marks the
        // *shared* picture, which does not zoom — and under Victor Effects (+ 5).
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)) + 4)
        p.ignoresMouseEvents = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.sharingType = .none
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.wantsLayer = true
        view.layer?.addSublayer(shadowLayer)
        p.contentView = view
        maskLayer.contentsGravity = .resize
        glowLayer.contentsGravity = .resize
        shadowLayer.addSublayer(glowLayer)
        panel = p
        return p
    }

    private func layout(mode: FaceShadowMode, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        let inset = FaceShadowSettings.inset
        lock.lock()
        tune.mirror = FaceShadowSettings.mirror
        tune.inset = inset
        // One pixel per point, as Mirror rendered its face: the glow's σ is in these pixels.
        tune.size = CGSize(width: size.width.rounded(), height: size.height.rounded())
        let alpha = tune.alpha, glowAlpha = tune.glowAlpha
        lock.unlock()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.backgroundColor = NSColor.black.withAlphaComponent(alpha).cgColor
        glowLayer.opacity = glowAlpha
        switch mode {
        case .box:
            let d = (size.height * inset).rounded()
            shadowLayer.frame = bounds.insetBy(dx: d, dy: d)
            shadowLayer.cornerRadius = min(24, size.height * 0.08)
            shadowLayer.mask = nil
            shadowLayer.borderWidth = 2
            shadowLayer.borderColor = NSColor.white.withAlphaComponent(CGFloat(glowAlpha) * 0.6).cgColor
            glowLayer.isHidden = true
        case .silhouette, .off:
            shadowLayer.frame = bounds
            shadowLayer.cornerRadius = 0
            shadowLayer.borderWidth = 0
            maskLayer.frame = shadowLayer.bounds
            shadowLayer.mask = maskLayer
            glowLayer.frame = shadowLayer.bounds
            glowLayer.isHidden = false
        }
        CATransaction.commit()
        shownMode = mode
    }

    // MARK: - Camera → Vision → outline

    private func startCamera() {
        guard session == nil else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { [weak self] in if granted { self?.apply() } }
            }
            return
        default:
            overlayError("👤 face shadow: no camera access — System Settings › Privacy › Camera › Victor Mac")
            return
        }
        let session = AVCaptureSession()
        self.session = session
        cameraQueue.async { [weak self] in self?.configure(session) }
    }

    private func stopCamera() {
        guard let session else { return }
        self.session = nil
        cameraQueue.async { session.stopRunning() }
        overlayInfo("👤 face shadow: camera released")
    }

    /// The camera Zoom is filming with: the one another app has open, else the Elgato
    /// on the tripod, else the default.
    static func pickCamera() -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) { types = [.external, .builtInWideAngleCamera] }
        else { types = [.externalUnknown, .builtInWideAngleCamera] }
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video,
                                                       position: .unspecified).devices
        return devices.first(where: \.isInUseByAnotherApplication)
            ?? devices.first(where: { $0.localizedName.contains("Facecam") })
            ?? AVCaptureDevice.default(for: .video)
    }

    private func configure(_ session: AVCaptureSession) {
        guard let device = Self.pickCamera(), let input = try? AVCaptureDeviceInput(device: device) else {
            overlayError("👤 face shadow: no camera")
            return
        }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        // Scaled by the output, not the device: the meeting keeps the camera's own format.
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                kCVPixelBufferWidthKey as String: 1280, kCVPixelBufferHeightKey as String: 720]
        output.setSampleBufferDelegate(self, queue: cameraQueue)
        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        if session.canAddOutput(output) { session.addOutput(output) }
        // Re-pin the format the camera already runs in, so the call's feed is untouched.
        if (try? device.lockForConfiguration()) != nil {
            device.activeFormat = device.activeFormat
            device.unlockForConfiguration()
        }
        session.commitConfiguration()
        session.startRunning()
        DispatchQueue.main.async { [weak self] in self?.cameraName = device.localizedName }
        overlayInfo("👤 face shadow: camera \(device.localizedName)")
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        autoreleasepool { process(sampleBuffer) }
    }

    private func process(_ sampleBuffer: CMSampleBuffer) {
        lock.lock(); let tune = self.tune; lock.unlock()
        let now = sampleBuffer.presentationTimeStamp
        if lastFace.isValid, CMTimeGetSeconds(now - lastFace) < 0.95 / tune.fps { return }
        lastFace = now
        guard let camera = sampleBuffer.imageBuffer, tune.size.width > 1 else { return }

        let t0 = CACurrentMediaTime()
        if segmentation.qualityLevel != tune.quality { segmentation.qualityLevel = tune.quality }
        let handler = VNImageRequestHandler(cvPixelBuffer: camera, options: [:])
        guard (try? handler.perform([segmentation])) != nil,
              let mask = segmentation.results?.first?.pixelBuffer else { return }
        let t1 = CACurrentMediaTime()

        let (shape, glow) = Self.outline(mask: CIImage(cvPixelBuffer: mask), tune: tune, context: ciContext)
        let t2 = CACurrentMediaTime()

        lock.lock()
        statFrames += 1; statSegMs += (t1 - t0) * 1000; statRenderMs += (t2 - t1) * 1000
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            guard let self, self.session != nil, self.shownMode == .silhouette else { return }
            // Straight swaps, as Mirror did: at 24 fps a cross-fade only smears.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.maskLayer.contents = shape
            self.glowLayer.contents = glow
            CATransaction.commit()
        }
    }

    /// The person mask → (the shadow's alpha, its inner glow), both at `tune.size`.
    static func outline(mask raw: CIImage, tune: Tune, context: CIContext) -> (CGImage?, CGImage?) {
        let size = tune.size
        let bounds = CGRect(origin: .zero, size: size)
        var m = raw.samplingLinear()
            .transformed(by: CGAffineTransform(scaleX: size.width / raw.extent.width,
                                               y: size.height / raw.extent.height))
        if tune.mirror {
            m = m.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0))
        }
        // Inward (off by default, Mirror had none): Zoom segments with its own model,
        // so a thinner shadow never shows a gap. Softened only when eroded.
        let radius = size.height * tune.inset
        if radius >= 0.5 {
            m = m.clampedToExtent()
                .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: radius])
                .applyingGaussianBlur(sigma: 1.5)
        }
        m = m.cropped(to: bounds)
        let shape = m.applyingFilter("CIMaskToAlpha")

        var glow: CGImage?
        if tune.glowSigma > 0 {
            // White just inside the contour, nothing deep inside or outside (Mirror's
            // inner glow: a 20 % shadow alone vanishes on a black slide).
            let pad = tune.glowSigma * 4
            let open = CGRect(x: -pad, y: -pad, width: size.width + 2 * pad, height: size.height + pad)
            let blurred = shape.clampedToExtent().cropped(to: open)
                .applyingGaussianBlur(sigma: tune.glowSigma).cropped(to: bounds)
            let edge = shape.applyingFilter("CISourceOutCompositing",
                                            parameters: [kCIInputBackgroundImageKey: blurred])
            glow = context.createCGImage(edge, from: bounds)
        }
        return (context.createCGImage(shape, from: bounds), glow)
    }

    // MARK: - Test hook

    /// `/test/face-shadow` — every knob, then the state as JSON.
    func handleTest(_ q: [String: String]) -> String {
        if let m = q["mode"].flatMap(FaceShadowMode.init) { FaceShadowSettings.mode = m }
        if let v = q["mirror"] { FaceShadowSettings.mirror = v == "1" }
        if let v = q["inset"].flatMap(Double.init) { FaceShadowSettings.inset = CGFloat(v) }
        lock.lock()
        if let v = q["fps"].flatMap(Double.init), v > 0 { tune.fps = v }
        if let v = q["alpha"].flatMap(Double.init) { tune.alpha = CGFloat(v) }
        if let v = q["glow"].flatMap(Double.init) { tune.glowAlpha = Float(v) }
        if let v = q["sigma"].flatMap(Double.init) { tune.glowSigma = CGFloat(v) }
        switch q["quality"] {
        case "fast": tune.quality = .fast
        case "balanced": tune.quality = .balanced
        case "accurate": tune.quality = .accurate
        default: break
        }
        lock.unlock()
        // Proof only: let `screencapture` see it. `.none` hides it from every capture.
        if let v = q["capturable"] { ensurePanel().sharingType = v == "1" ? .readOnly : .none }
        if q["calibrate"] == "clear" {
            FaceShadowSettings.calibrated = nil
        } else if q["w"] != nil || q["right"] != nil || q["bottom"] != nil {
            var f = FaceShadowSettings.frame
            if let v = q["w"].flatMap(Double.init) { f.width = CGFloat(v) }
            if let v = q["right"].flatMap(Double.init) { f.right = CGFloat(v) }
            if let v = q["bottom"].flatMap(Double.init) { f.bottom = CGFloat(v) }
            FaceShadowSettings.calibrated = f
        }
        if let f = q["force"] {
            setForced(f == "auto" ? nil : f == "1", external: q["screen"] == "ext")
        } else {
            apply()
        }
        return snapshotJSON()
    }

    func snapshotJSON() -> String {
        lock.lock()
        let secs = max(0.001, CACurrentMediaTime() - statSince)
        let n = statFrames
        let fps = Double(n) / secs
        let seg = n > 0 ? statSegMs / Double(n) : 0
        let render = n > 0 ? statRenderMs / Double(n) : 0
        statFrames = 0; statSegMs = 0; statRenderMs = 0; statSince = CACurrentMediaTime()
        let t = tune
        lock.unlock()
        let f = FaceShadowSettings.frame
        let rect = panel?.isVisible == true ? panel!.frame : .zero
        let quality = t.quality == .fast ? "fast" : t.quality == .balanced ? "balanced" : "accurate"
        return "{\"mode\":\"\(FaceShadowSettings.mode.rawValue)\",\"zoomSharing\":\(zoomSharing),"
            + "\"forced\":\(forced.map { "\($0)" } ?? "null"),\"shown\":\(panel?.isVisible ?? false),"
            + "\"rect\":[\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))],"
            + "\"frame\":{\"w\":\(f.width),\"right\":\(f.right),\"bottom\":\(f.bottom),"
            + "\"source\":\"\(FaceShadowSettings.calibrated != nil ? "calibrated" : FaceShadowSettings.measured != nil ? "measured" : "standard")\"},"
            + "\"camera\":\(session != nil ? "\"\(cameraName ?? "starting")\"" : "null"),"
            + "\"mirror\":\(FaceShadowSettings.mirror),\"inset\":\(FaceShadowSettings.inset),"
            + "\"quality\":\"\(quality)\",\"fpsAsked\":\(t.fps),"
            + "\"fps\":\(String(format: "%.1f", fps)),\"segMs\":\(String(format: "%.1f", seg)),"
            + "\"renderMs\":\(String(format: "%.1f", render))}"
    }
}
