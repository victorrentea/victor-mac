import AVFoundation
import CoreAudio
import Foundation

/// 🗣️ The other side of a Zoom/Teams call, straight from the app's output, for
/// whisper's call channel (2026-12-02).
///
/// **Why a process tap.** The `From Zoom` loopback device whisper used to read
/// is gone from this Mac, so on 20 Nov 2026 there was no call channel at all:
/// the participants reached Victor's mic through the speakers, as loud as he is
/// (−16 vs −17…−19 dBFS on the XLR). macOS 14.4+ can tap one *process's* output
/// (`AudioHardwareCreateProcessTap`), so the remote voices arrive clean, without
/// a virtual device to install, route or keep alive — and without Victor's own
/// voice, which Zoom/Teams never play back to him.
///
/// **Only Zoom and Teams, only in a call.** The tap targets processes whose
/// bundle id starts with Zoom's or Teams' prefix (helpers included), and runs
/// only while one of them is capturing the mic — `MeetingDetector`'s signal.
/// Browsers are deliberately left out: tapping Chrome for a web meeting would
/// also transcribe every YouTube video as 👥.
///
/// **Why this process and not whisper.** Tapping needs the "System Audio
/// Recording" permission, granted per app. Victor Mac has a stable bundle id
/// and signature; the Python interpreter does not. So the tap lives here and
/// whisper reads the audio over a Unix socket — one prompt, once, to the right app.
///
/// **The wire.** `~/.victor-addons/call-audio.sock`, a stream of float32 mono
/// samples at 16 kHz, native endian. Every 100 ms whatever the tap produced is
/// sent, and **zeros when no call is live**, so the reader's stall watchdog
/// still means "Victor Mac stopped talking to me" and never "nobody is in a call".
@available(macOS 14.2, *)
final class CallAudioTap {
    static let socketPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".victor-addons/call-audio.sock").path
    static let sampleRate: Double = 16_000
    static let bundlePrefixes = ["us.zoom.xos", "com.microsoft.teams"]

    private let queue = DispatchQueue(label: "ro.victorrentea.call-audio-tap", qos: .userInitiated)
    private var pollTimer: DispatchSourceTimer?
    private var sendTimer: DispatchSourceTimer?
    private var listenFD: Int32 = -1
    private var clientFD: Int32 = -1

    // Tap state — touched only on `queue`, except `pending` (IOProc thread, locked).
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tappedProcesses: [AudioObjectID] = []
    private var converter: AVAudioConverter?
    private var inFormat: AVAudioFormat?
    private let outFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: CallAudioTap.sampleRate,
        channels: 1, interleaved: false)!

    private let pendingLock = NSLock()
    private var pending: [Float] = []

    /// 💬 A second reader beside whisper's socket: `CallCaptions` (2026-12-11).
    /// Called on the IOProc thread with each converted chunk (16 kHz mono float),
    /// so it must only copy and hand off. Set and cleared under `listenerLock`.
    private let listenerLock = NSLock()
    private var _listener: (([Float]) -> Void)?
    var listener: (([Float]) -> Void)? {
        get { listenerLock.lock(); defer { listenerLock.unlock() }; return _listener }
        set { listenerLock.lock(); _listener = newValue; listenerLock.unlock() }
    }
    /// Whether a Zoom/Teams process is being tapped right now (read off `queue`, best effort).
    var isTapping: Bool { queue.sync { !tappedProcesses.isEmpty } }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.openListener()
            let poll = DispatchSource.makeTimerSource(queue: self.queue)
            poll.schedule(deadline: .now() + 1, repeating: 3)
            poll.setEventHandler { [weak self] in self?.reconcile() }
            poll.resume()
            self.pollTimer = poll
            let send = DispatchSource.makeTimerSource(queue: self.queue)
            send.schedule(deadline: .now() + 0.1, repeating: 0.1)
            send.setEventHandler { [weak self] in self?.pump() }
            send.resume()
            self.sendTimer = send
        }
    }

    // MARK: - Which processes, and whether a call is live

    /// Zoom/Teams audio process objects, and whether any of them holds the mic.
    static func callProcesses() -> (ids: [AudioObjectID], inCall: Bool) {
        var ids: [AudioObjectID] = []
        var inCall = false
        for p in processObjects() {
            guard let bundle = stringProperty(p, kAudioProcessPropertyBundleID),
                  bundlePrefixes.contains(where: { bundle.hasPrefix($0) }) else { continue }
            ids.append(p)
            if uint32Property(p, kAudioProcessPropertyIsRunningInput) != 0 { inCall = true }
        }
        return (ids.sorted(), inCall)
    }

    /// Pure: what the tap should cover right now. Empty means "no tap".
    static func desiredTargets(ids: [AudioObjectID], inCall: Bool) -> [AudioObjectID] {
        inCall ? ids.sorted() : []
    }

    private func reconcile() {
        let (ids, inCall) = Self.callProcesses()
        let want = Self.desiredTargets(ids: ids, inCall: inCall)
        guard want != tappedProcesses else { return }
        teardownTap()
        if !want.isEmpty { buildTap(for: want) }
    }

    // MARK: - The tap

    private func buildTap(for processes: [AudioObjectID]) {
        let desc = CATapDescription(monoMixdownOfProcesses: processes)
        desc.name = "Victor Mac call tap"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(desc, &tap)
        guard err == noErr else {
            overlayError("CallAudioTap: AudioHardwareCreateProcessTap failed (\(err))")
            return
        }
        tapID = tap
        guard let tapUID = Self.stringProperty(tap, kAudioTapPropertyUID) else {
            overlayError("CallAudioTap: tap has no UID"); teardownTap(); return
        }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Victor Mac call tap",
            kAudioAggregateDeviceUIDKey: "ro.victorrentea.call-tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg)
        guard err == noErr else {
            overlayError("CallAudioTap: aggregate device failed (\(err))"); teardownTap(); return
        }
        aggregateID = agg

        guard var asbd = Self.tapFormat(tap), let fmt = AVAudioFormat(streamDescription: &asbd),
              let conv = AVAudioConverter(from: fmt, to: outFormat) else {
            overlayError("CallAudioTap: unusable tap format"); teardownTap(); return
        }
        inFormat = fmt
        converter = conv

        var procID: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&procID, agg, nil) { [weak self] _, inData, _, _, _ in
            self?.ingest(inData)
        }
        guard err == noErr, let procID else {
            overlayError("CallAudioTap: IOProc failed (\(err))"); teardownTap(); return
        }
        ioProcID = procID
        err = AudioDeviceStart(agg, procID)
        guard err == noErr else {
            overlayError("CallAudioTap: AudioDeviceStart failed (\(err))"); teardownTap(); return
        }
        tappedProcesses = processes
        overlayInfo("CallAudioTap: tapping \(processes.count) Zoom/Teams process(es) at \(fmt.sampleRate) Hz")
    }

    private func teardownTap() {
        if aggregateID != kAudioObjectUnknown, let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        if !tappedProcesses.isEmpty { overlayInfo("CallAudioTap: tap stopped") }
        tappedProcesses = []
        converter = nil
        inFormat = nil
        pendingLock.lock(); pending.removeAll(); pendingLock.unlock()
    }

    /// IOProc thread: convert to 16 kHz mono and park it for `pump`.
    private func ingest(_ inData: UnsafePointer<AudioBufferList>) {
        guard let inFormat, let converter,
              let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, bufferListNoCopy: inData, deallocator: nil),
              inBuf.frameLength > 0 else { return }
        let ratio = outFormat.sampleRate / inFormat.sampleRate
        let cap = AVAudioFrameCount(Double(inBuf.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return inBuf
        }
        guard error == nil, out.frameLength > 0, let ch = out.floatChannelData?[0] else { return }
        let samples = UnsafeBufferPointer(start: ch, count: Int(out.frameLength))
        listener?(Array(samples))
        pendingLock.lock()
        pending.append(contentsOf: samples)
        // Never hold more than 10 s if nobody is reading.
        if pending.count > Int(Self.sampleRate) * 10 { pending.removeFirst(pending.count - Int(Self.sampleRate) * 10) }
        pendingLock.unlock()
    }

    // MARK: - The socket

    private func openListener() {
        unlink(Self.socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { overlayError("CallAudioTap: socket() failed"); return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = Array(Self.socketPath.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: addr.sun_path) else { close(fd); return }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            path.withUnsafeBytes { raw.copyMemory(from: $0) }
        }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        guard ok, listen(fd, 2) == 0 else {
            overlayError("CallAudioTap: bind/listen failed (\(errno))"); close(fd); return
        }
        chmod(Self.socketPath, 0o600)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listenFD = fd
    }

    /// Every 100 ms: take a new reader if one knocked, then send what we have
    /// (or 100 ms of zeros).
    private func pump() {
        if listenFD >= 0 {
            let c = accept(listenFD, nil, nil)
            if c >= 0 {
                if clientFD >= 0 { close(clientFD) }
                var one: Int32 = 1
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) | O_NONBLOCK)
                clientFD = c
            }
        }
        guard clientFD >= 0 else { return }
        var samples: [Float]
        if tappedProcesses.isEmpty {
            samples = [Float](repeating: 0, count: Int(Self.sampleRate / 10))
        } else {
            pendingLock.lock(); samples = pending; pending.removeAll(keepingCapacity: true); pendingLock.unlock()
            if samples.isEmpty { return }
        }
        let n = samples.withUnsafeBytes { write(clientFD, $0.baseAddress, $0.count) }
        if n < 0 && errno != EAGAIN && errno != EWOULDBLOCK {
            close(clientFD); clientFD = -1
        }
        // A partial write would misalign the float stream; the reader is told
        // nothing, so drop the client and let it reconnect cleanly.
        else if n >= 0 && n != samples.count * MemoryLayout<Float>.size {
            close(clientFD); clientFD = -1
        }
    }

    // MARK: - CoreAudio helpers

    private static func processObjects() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let sys = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func stringProperty(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func uint32Property(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        return AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &asbd) == noErr ? asbd : nil
    }
}
