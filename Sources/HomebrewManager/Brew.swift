import Foundation

struct BrewError: LocalizedError {
    let errorDescription: String?
}

let brewPath = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }

/// One brew invocation and what it printed, for the Commands page.
struct BrewRun: Identifiable {
    let id: UUID, command: String, started = Date()
    var ended: Date?, status: Int32?
    var output = ""
    var dropped = 0   // bytes past the cap, not kept
}

/// Every brew command the app runs, each with its own output.
@MainActor @Observable
final class Console {
    static let shared = Console()
    private(set) var runs: [BrewRun] = []
    static let cap = 64_000   // ponytail: per-run output cap; JSON dumps can be MBs

    func start(_ id: UUID, _ command: String) {
        runs.append(BrewRun(id: id, command: command))
        if runs.count > 300 { runs.removeFirst(runs.count - 300) }
    }
    func append(_ id: UUID, _ s: String) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        if runs[i].output.utf8.count < Console.cap { runs[i].output += s } else { runs[i].dropped += s.utf8.count }
    }
    func finish(_ id: UUID, _ status: Int32?) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[i].ended = Date()
        runs[i].status = status
        // Every brew command passes through here, from any page: once none is left running,
        // the admin password (if one was given) is dropped.
        if runs.allSatisfy({ $0.ended != nil }) { Sudo.shared.forget() }
    }
    /// Clears finished runs; running ones stay.
    func clear() { runs.removeAll { $0.ended != nil } }
}

/// Updates the console in call order (main queue is FIFO), from any thread.
private func onConsole(_ f: @escaping @MainActor (Console) -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated { f(Console.shared) } }
}

/// Reads a pipe to EOF, passing each chunk on as it arrives, and each complete line to `line`.
private func pump(_ h: FileHandle, line: ((String) -> Void)?, _ chunk: (String) -> Void) -> Data {
    var all = Data(), pending = ""
    while case let d = h.availableData, !d.isEmpty {
        all.append(d)
        let s = String(decoding: d, as: UTF8.self)
        chunk(s)
        guard let line else { continue }
        pending += s
        while let nl = pending.firstIndex(of: "\n") {
            line(String(pending[..<nl]))
            pending.removeSubrange(...nl)
        }
    }
    if let line, !pending.isEmpty { line(pending) }
    return all
}

/// Some casks run `sudo`; brew has no terminal here, so it calls `sudo -A` and sudo runs this script
/// (app/askpass.sh, in the app bundle), which gets the password from the app (Sudo.swift). A bare
/// `swift build` binary has no bundle, so its sudo steps fail as before.
let askpassPath = Bundle.main.path(forResource: "askpass", ofType: nil)

/// Runs brew. `onLine` gets each output line (stdout and stderr) as it arrives, on a background thread.
/// `check: false` returns stdout even on a non-zero exit (`brew vulns` exits 1 when it finds something).
func brew(_ args: [String], check: Bool = true, onLine: (@Sendable (String) -> Void)? = nil) async throws -> String {
    guard let brewPath else { throw BrewError(errorDescription: "Homebrew not found.") }
    let command = "brew " + args.joined(separator: " "), id = UUID()
    onConsole { $0.start(id, command) }
    return try await Task.detached {
        var status: Int32?   // stays nil if brew never launched
        defer { onConsole { [status] in $0.finish(id, status) } }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: brewPath)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        if let askpassPath, let askpassSocket {
            env["SUDO_ASKPASS"] = askpassPath
            env["HOMEBREW_MANAGER_ASKPASS_SOCKET"] = askpassSocket   // brew keeps HOMEBREW_* vars, drops the rest
        }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        // Read stderr concurrently so a full pipe can't deadlock stdout.
        async let errData = Task.detached { pump(err.fileHandleForReading, line: onLine) { s in onConsole { $0.append(id, s) } } }.value
        let outData = pump(out.fileHandleForReading, line: onLine) { s in onConsole { $0.append(id, s) } }
        let errText = String(decoding: await errData, as: UTF8.self)
        p.waitUntilExit()
        status = p.terminationStatus
        guard p.terminationStatus == 0 || !check else {
            throw BrewError(errorDescription: errText.isEmpty ? "brew exited \(p.terminationStatus)" : errText)
        }
        return String(decoding: outData, as: UTF8.self)
    }.value
}
