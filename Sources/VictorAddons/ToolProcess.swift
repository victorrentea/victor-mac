import Foundation

/// Runs one of the CLIs in `~/.local/bin` (`gmail-cli`, `gwscli`) from inside
/// the app. Shared by ✈️ `CheckInMailWatch` and 📅 `CalendarReminder`.
enum ToolProcess {
    /// Run a command with a PATH that finds `node` and `playwright-cli` (the
    /// LaunchAgent starts this app with launchd's bare PATH), killed after
    /// `timeout` so a wedged child can't hold its caller forever.
    /// Blocking: call it off the main thread.
    static func run(_ argv: [String], timeout: TimeInterval) -> (Int32, Data, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do { try p.run() } catch { return (-1, Data(), "\(error)") }
        // Drain both pipes while it runs: a full pipe buffer would block the child.
        var out = Data(), err = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { out = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { err = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        p.waitUntilExit()
        killer.cancel()
        group.wait()
        return (p.terminationStatus, out, String(data: err, encoding: .utf8) ?? "")
    }

    /// The last three lines, on one line — for a log entry.
    static func tail(_ s: String) -> String {
        s.split(separator: "\n").suffix(3).joined(separator: " | ")
    }
}
