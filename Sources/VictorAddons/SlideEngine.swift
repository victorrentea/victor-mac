import Foundation

/// 🔍 The slide engine (`~/.local/bin/slide-search serve`, 127.0.0.1:55131) is
/// this app's child since 2026-12-12, not a permanent LaunchAgent: started when
/// Victor Search opens, if nothing answers on its port. It holds a pipe from us
/// on its stdin and exits when that closes — this app quit, crashed or was
/// redeployed — and by itself after 10 minutes without a query. An engine left
/// by a previous instance (inside its idle window) is simply used; never two.
/// Main thread only. Decisions: `SlideEnginePolicy`.
final class SlideEngine {
    static let shared = SlideEngine()

    static let binary = NSHomeDirectory() + "/.local/bin/slide-search"
    static let logPath = "/tmp/slide-search-server.log"

    private var child: Process?
    private var stdinPipe: Pipe?
    private var lastSpawn: Date?
    private var lastExit: Date?
    private var checking = false
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.6
        return URLSession(configuration: config)
    }()

    var childPid: Int32? { child?.isRunning == true ? child?.processIdentifier : nil }

    /// `/health`: does anything answer, and is the model in memory?
    func health(_ done: @escaping (_ answers: Bool, _ semantic: SemanticState) -> Void) {
        guard let url = URL(string: SlideSearch.baseURL + "/health") else { return done(false, .ready) }
        session.dataTask(with: url) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let semantic = SemanticState(healthBody: data)
            DispatchQueue.main.async { done(ok, semantic) }
        }.resume()
    }

    /// The panel opened (or a query found nobody home): make sure an engine is
    /// up or coming up.
    func ensureRunning() {
        guard !checking else { return }
        checking = true
        health { [weak self] answers, _ in
            guard let self else { return }
            self.checking = false
            switch SlideEnginePolicy.onPanelOpen(healthAnswers: answers, childRunning: self.childPid != nil) {
            case .use, .wait: break
            case .spawn: self.spawn()
            }
        }
    }

    private func spawn() {
        guard SlideEnginePolicy.maySpawn(lastSpawn: lastSpawn, lastExit: lastExit) else { return }
        guard FileManager.default.isExecutableFile(atPath: Self.binary) else {
            return overlayError("🔍 slide engine: \(Self.binary) is missing — slides stay off, apps work")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.binary)
        process.arguments = SlideEnginePolicy.arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:\(NSHomeDirectory())/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        // Our end of this pipe is never written to: it only has to close when we die.
        let pipe = Pipe()
        process.standardInput = pipe
        if !FileManager.default.fileExists(atPath: Self.logPath) {
            FileManager.default.createFile(atPath: Self.logPath, contents: nil)
        }
        if let log = FileHandle(forWritingAtPath: Self.logPath) {
            log.seekToEndOfFile()
            process.standardOutput = log
            process.standardError = log
        }
        process.terminationHandler = { [weak self] p in
            let pid = p.processIdentifier, status = p.terminationStatus
            DispatchQueue.main.async {
                overlayInfo("🔍 slide engine: pid \(pid) exited (status \(status))")
                guard let self, self.child === p else { return }
                self.lastExit = Date()
                self.child = nil
                self.stdinPipe = nil
            }
        }
        do {
            try process.run()
            child = process
            stdinPipe = pipe
            lastSpawn = Date()
            overlayInfo("🔍 slide engine: spawned pid \(process.processIdentifier) (\(SlideEnginePolicy.arguments.joined(separator: " ")))")
        } catch {
            overlayError("🔍 slide engine: could not start: \(error.localizedDescription)")
        }
    }

    /// This app is going away: the child we spawned goes first (by its pid —
    /// never by name). An engine we only found is left to its own idle exit.
    func terminate() {
        guard let child, child.isRunning else { return }
        overlayInfo("🔍 slide engine: stopping pid \(child.processIdentifier) with the app")
        child.terminate()
    }
}
