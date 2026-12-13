import Darwin
import Foundation
import Observation
import SwiftUI

/// Admin password for casks whose install/upgrade runs `sudo` (pkg installers, root-owned files).
///
/// brew has no terminal here, so it calls `sudo -A`, and sudo runs app/askpass.sh, which asks this app over a
/// private Unix socket. The first request in a brew action shows a sheet; the password is checked with
/// `sudo -k`, then kept in memory only, reused for later sudo calls, and forgotten as soon as no brew command
/// is running (`Console.finish`). Nothing is written to disk.
@MainActor @Observable
final class Sudo {
    static let shared = Sudo()

    /// The password sheet, while it's open.
    struct Request: Identifiable { let id = UUID(); var error: String?; var checking = false }
    var request: Request?

    private var password: String?
    private var answer: CheckedContinuation<String?, Never>?
    private var waiting: [CheckedContinuation<String?, Never>] = []

    /// What askpass gets: the cached password, or a new one from the sheet; nil when cancelled.
    func passwordForSudo() async -> String? {
        if let password { return password }
        if request != nil { return await withCheckedContinuation { waiting.append($0) } }   // sheet already open
        request = Request()
        while true {
            guard let typed = await withCheckedContinuation({ answer = $0 }) else { return done(nil) }
            request?.checking = true
            switch await Sudo.check(typed) {
            case .ok: password = typed; return done(typed)
            case .wrong: request?.error = "That password is incorrect. Try again."
            case .notAdmin: request?.error = "This Mac account isn't an administrator, so it can't approve this step."
            }
            request?.checking = false
        }
    }

    /// From the sheet: the typed password, or nil for Cancel.
    func submit(_ typed: String?) {
        answer?.resume(returning: typed)
        answer = nil
    }

    /// Called when no brew command is running any more.
    func forget() { password = nil }

    private func done(_ pw: String?) -> String? {
        request = nil
        waiting.forEach { $0.resume(returning: pw) }
        waiting = []
        return pw
    }

    private enum Check { case ok, wrong, notAdmin }

    /// Tries the password with `sudo -S -k true`: -k ignores sudo's cached login, so only a correct password passes.
    nonisolated private static func check(_ pw: String) async -> Check {
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            p.arguments = ["-S", "-k", "-p", "", "/usr/bin/true"]
            let input = Pipe(), err = Pipe()
            p.standardInput = input
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return .wrong }
            input.fileHandleForWriting.write(Data((pw + "\n").utf8))
            try? input.fileHandleForWriting.close()   // EOF: sudo can't retry, it just fails
            let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            if p.terminationStatus == 0 { return .ok }
            return text.contains("not in the sudoers") || text.contains("not allowed") ? .notAdmin : .wrong
        }.value
    }
}

/// The socket askpass connects to, in a fresh owner-only (0700) temp folder; removed when the app quits.
/// Each connection gets the password and a newline, or nothing if the user cancelled.
let askpassSocket: String? = {
    var template = Array((NSTemporaryDirectory() + "hm.XXXXXX").utf8CString)
    guard let dir = mkdtemp(&template) else { return nil }
    let path = String(cString: dir) + "/askpass.sock"

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { close(fd); return nil }
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
        raw.copyBytes(from: bytes)
        raw[bytes.count] = 0
    }
    let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard bound == 0, listen(fd, 8) == 0 else { close(fd); return nil }

    Thread.detachNewThread {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }   // interrupted by a signal: just wait again
                close(fd)                        // the socket is broken: stop rather than spin
                return
            }
            // Same user only (the folder is 0700 too), and only our askpass started by sudo under this app:
            // any other program of yours could otherwise read the password or raise the sheet.
            var uid = uid_t(), gid = gid_t()
            var peer = pid_t(0)
            var len = socklen_t(MemoryLayout<pid_t>.size)
            guard getpeereid(client, &uid, &gid) == 0, uid == getuid(),
                  getsockopt(client, SOL_LOCAL, LOCAL_PEERPID, &peer, &len) == 0,
                  let askpassPath, askpassChainOK(peer: peer, script: askpassPath)
            else { close(client); continue }
            Task { @MainActor in
                // Only while the app is running brew: an idle app never asks for a password.
                let brewRunning = Console.shared.runs.contains { $0.ended == nil }
                if brewRunning, let pw = await Sudo.shared.passwordForSudo() {
                    let line = Array((pw + "\n").utf8)
                    _ = line.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
                }
                close(client)
            }
        }
    }
    return path
}()

/// True when `peer` is `nc` run by our askpass script (`script`), which `sudo` started, under this app:
/// nc → sh (maybe a subshell, then the script itself) → /usr/bin/sudo → … → this app.
func askpassChainOK(peer: pid_t, script: String) -> Bool {
    guard executable(peer) == "/usr/bin/nc", var p = parent(peer) else { return false }
    let shells: Set<String> = ["/bin/sh", "/bin/bash", "/bin/zsh", "/bin/dash"]
    var ranScript = false
    for _ in 0..<3 {   // the script, plus the subshell `$(…)` may fork
        guard let exe = executable(p), shells.contains(exe), let up = parent(p) else { break }
        if arguments(p).contains(script) { ranScript = true }
        p = up
    }
    guard ranScript, executable(p) == "/usr/bin/sudo" else { return false }
    for _ in 0..<32 {   // walk up from sudo to this app
        if p == getpid() { return true }
        guard let up = parent(p), up > 1 else { return false }
        p = up
    }
    return false
}

private func parent(_ pid: pid_t) -> pid_t? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.size
    var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return info.kp_eproc.e_ppid
}

private func executable(_ pid: pid_t) -> String? {
    var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
    return String(cString: buf)
}

/// The process's argv only (KERN_PROCARGS2 is argc, exec path, padding, argv…, then the environment,
/// which must not count: anyone can put our script's path in an environment variable).
private func arguments(_ pid: pid_t) -> [String] {
    var mib = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
    let argc = buf.withUnsafeBytes { $0.load(as: Int32.self) }
    var i = MemoryLayout<Int32>.size
    while i < size, buf[i] != 0 { i += 1 }   // exec path
    while i < size, buf[i] == 0 { i += 1 }   // padding
    var args: [String] = []
    while args.count < argc, i < size {
        let start = i
        while i < size, buf[i] != 0 { i += 1 }
        args.append(String(decoding: buf[start..<i], as: UTF8.self))
        i += 1
    }
    return args
}

/// Removes the socket and its folder (app quit).
func removeAskpassSocket() {
    guard let askpassSocket else { return }
    unlink(askpassSocket)
    rmdir((askpassSocket as NSString).deletingLastPathComponent)
}

/// Asks for the admin password when a brew step runs sudo.
struct PasswordSheet: View {
    let request: Sudo.Request
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Administrator password needed", systemImage: "lock.shield").font(.headline)
            Text("A Homebrew step needs your Mac password to run with administrator rights. "
                 + "It's kept in memory only until Homebrew finishes, then forgotten.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Password", text: $typed)
                .textFieldStyle(.roundedBorder)
                .onSubmit(send)
                .disabled(request.checking)
            if let error = request.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                if request.checking { ProgressView().controlSize(.small); Text("Checking…").foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", role: .cancel) { Sudo.shared.submit(nil) }.keyboardShortcut(.cancelAction)
                Button("Continue", action: send)
                    .keyboardShortcut(.defaultAction)
                    .disabled(typed.isEmpty || request.checking)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onChange(of: request.error) { typed = "" }   // wrong password: clear the field for another try
    }

    private func send() {
        guard !typed.isEmpty, !request.checking else { return }
        Sudo.shared.submit(typed)
    }
}
