import AppKit
import CoreAudio

/// 🔊🎙️ **Zoom audio at max on launch**: the moment Zoom starts, the default
/// microphone's input volume and the default output's volume go to 100 %.
///
/// Victor, 2026-12-10 (relayed from another session): *"when I start Zoom, put the
/// microphone volume at max and the Zoom volume at max too — the sliders in Zoom
/// Settings › Audio"*. Those two sliders **are** the CoreAudio device volumes
/// (`kAudioDevicePropertyVolumeScalar`): the Elgato Wave XLR read 0.90 with Zoom's
/// Input slider at ~90 %, the MacBook Pro Speakers 1.00 with Output at max. So
/// this sets the devices and Zoom's sliders follow, without touching Zoom.
///
/// Which devices: the **system defaults** at launch (Zoom's own choice lives in an
/// encrypted database; "Same as system" is the usual one). Zoom's virtual
/// `ZoomAudioDevice` — the default output *while a share carries sound* — is never
/// touched. Launch edge only, a beat after it (Zoom reopens its devices first), so
/// a volume Victor turns down mid-meeting stays down.
///
/// Switch: `ZoomAudioMaxSettings.isEnabled` (📡 row), default **on**.
/// Hook: `GET /test/zoom-audio-max?run=1&on=1|0`.
enum ZoomAudioMaxSettings {
    static let key = "ZoomAudioMax.enabled"
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

final class ZoomAudioMax {
    static let zoomBundleID = "us.zoom.xos"
    /// Devices this must never raise: Zoom's own share-sound loopback.
    static func isOwnedByZoom(_ name: String) -> Bool { name.hasPrefix("ZoomAudioDevice") }

    private(set) var lastReport = "{}"

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == Self.zoomBundleID, ZoomAudioMaxSettings.isEnabled else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.run(reason: "Zoom launched") }
        }
    }

    /// Main thread. Both defaults to 100 %; returns (and keeps) a JSON report.
    @discardableResult
    func run(reason: String) -> String {
        let input = Self.raise(Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice),
                               scope: kAudioDevicePropertyScopeInput)
        let output = Self.raise(Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice),
                                scope: kAudioDevicePropertyScopeOutput)
        overlayInfo("🔊🎙️ Zoom audio max (\(reason)): input \(input.log), output \(output.log)")
        lastReport = "{\"enabled\":\(ZoomAudioMaxSettings.isEnabled),\"input\":\(input.json),\"output\":\(output.json)}"
        return lastReport
    }

    struct Outcome {
        var name = "?", before: Float?, after: Float?, skipped: String?
        var log: String {
            if let skipped { return "\(name) skipped (\(skipped))" }
            return "\(name) \(before.map { String(format: "%.2f", $0) } ?? "?") → \(after.map { String(format: "%.2f", $0) } ?? "?")"
        }
        var json: String {
            "{\"name\":\"\(name)\",\"before\":\(before.map { "\($0)" } ?? "null"),"
                + "\"after\":\(after.map { "\($0)" } ?? "null"),\"skipped\":\(skipped.map { "\"\($0)\"" } ?? "null")}"
        }
    }

    static func raise(_ device: AudioDeviceID?, scope: AudioObjectPropertyScope) -> Outcome {
        guard let device else { return Outcome(skipped: "no default device") }
        var out = Outcome(name: name(device))
        if isOwnedByZoom(out.name) { out.skipped = "Zoom's own device"; return out }
        out.before = volume(device, scope: scope)
        var wrote = false
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                  mScope: scope, mElement: element)
            guard AudioObjectHasProperty(device, &addr) else { continue }
            var settable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue else { continue }
            var one: Float = 1
            if AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float>.size), &one) == noErr {
                wrote = true
                // The main control moves every channel; per-channel ones each need a write.
                if element == kAudioObjectPropertyElementMain { break }
            }
        }
        if !wrote { out.skipped = "no settable volume" }
        out.after = volume(device, scope: scope)
        return out
    }

    static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return id
    }

    static func volume(_ device: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float? {
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                  mScope: scope, mElement: element)
            guard AudioObjectHasProperty(device, &addr) else { continue }
            var v: Float = 0
            var size = UInt32(MemoryLayout<Float>.size)
            if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &v) == noErr { return v }
        }
        return nil
    }

    static func name(_ device: AudioDeviceID) -> String {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &name) == noErr,
              let value = name?.takeRetainedValue() else { return "?" }
        return value as String
    }
}
