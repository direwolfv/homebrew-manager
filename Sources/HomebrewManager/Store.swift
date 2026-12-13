import Foundation
import Observation

private struct Info: Decodable {
    struct Formula: Decodable {
        struct Inst: Decodable {
            let version: String, time: Double?, installed_on_request: Bool?
        }
        struct Versions: Decodable { let stable: String? }
        struct URLs: Decodable { struct U: Decodable { let url: String? }; let stable: U? }
        let name: String, full_name: String?, desc: String?, installed: [Inst], versions: Versions
        let homepage: String?, license: String?, tap: String?, caveats: String?, dependencies: [String]?
        let urls: URLs?
    }
    struct Cask: Decodable {
        let token: String, full_token: String?, desc: String?, installed: String?, version: String
        let name: [String]?, homepage: String?, tap: String?, caveats: String?
        let installed_time: Double?, auto_updates: Bool?, url: String?
    }
    let formulae: [Formula], casks: [Cask]
}

private struct VulnReport: Decodable {
    struct Finding: Decodable { let formula: String, vulnerabilities: [Vuln] }
    let findings: [Finding]
    let checked: Int?
}

private struct Outdated: Decodable {
    struct Item: Decodable { let name: String }
    let formulae: [Item], casks: [Item]
}

/// Where one package is in an upgrade, read from brew's `==>` step lines (it prints no byte progress without a TTY).
struct Step: Equatable {
    var label: String, fraction: Double
    static let queued = Step(label: "Queued", fraction: 0)
    static let starting = Step(label: "Starting", fraction: 0.1)
    static let downloading = Step(label: "Downloading", fraction: 0.3)
    static let installing = Step(label: "Installing", fraction: 0.65)
    static let finishing = Step(label: "Finishing", fraction: 0.9)
    static let done = Step(label: "Done", fraction: 1)
}

/// What one brew output line says: a package starting, or the current one reaching a step.
enum StepLine: Equatable {
    case starts(String), reached(Step)

    static func parse(_ line: String) -> StepLine? {
        let l = line.trimmingCharacters(in: .whitespaces)
        if l.hasPrefix("==> Upgrading "), !l.hasSuffix(":") {   // "...N outdated packages:" is the summary
            let name = l.dropFirst(14).split(separator: " ").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`.")) }
            return name.map { .starts($0) }
        }
        // brew prints "✔︎" (✔ + U+FE0E), a different Character from "✔": compare the scalar.
        if l.hasPrefix("==> Fetching") || l.hasPrefix("==> Downloading") || l.unicodeScalars.first == "✔" {
            return .reached(.downloading)
        }
        if ["==> Pouring", "==> Installing", "==> Moving", "==> Backing", "==> Linking"].contains(where: l.hasPrefix) {
            return .reached(.installing)
        }
        if l.contains("brew cleanup") || l.hasPrefix("==> Caveats") || l.hasPrefix("🍺") { return .reached(.finishing) }
        return nil
    }

    #if DEBUG
    static func check() {
        assert(parse("==> Upgrading 2 outdated packages:") == nil)
        assert(parse("==> Upgrading libngtcp2") == .starts("libngtcp2"))
        assert(parse("==> Upgrading snyk/tap/snyk") == .starts("snyk/tap/snyk"))
        assert(parse("==> Fetching downloads for: libngtcp2") == .reached(.downloading))
        assert(parse("✔︎ Bottle libngtcp2 (1.26.0)") == .reached(.downloading))
        assert(parse("==> Pouring libngtcp2--1.26.0.arm64_tahoe.bottle.tar.gz") == .reached(.installing))
        assert(parse("==> Running `brew cleanup libngtcp2`...") == .reached(.finishing))
        assert(parse("  1.25.0_1 -> 1.26.0") == nil)
    }
    #endif
}

@MainActor @Observable
final class Store {
    var pkgs: [Pkg] = []
    /// What brew is doing right now: package names, or "*load" / "*update" / "*upgrade" (no package has a "*").
    var working: Set<String> = []
    /// brew takes a lock, so actions wait while anything runs.
    var busy: Bool { !working.isEmpty }
    var error: String?
    /// Upgrade progress per package name, and "k of N" for Upgrade All.
    var steps: [String: Step] = [:]
    var batch: (done: Int, total: Int)?
    private var current: String?
    /// Last `brew vulns` result by formula name; nil until the first scan finishes.
    var vulns: [String: [Vuln]]?
    var vulnsCheckedAt: Date?
    var vulnsChecked = 0   // brew skips formulae it can't map to a source (no URL, untrusted tap)
    var scanning = false

    #if DEBUG
    init() { StepLine.check(); UnusedView.check() }
    #endif

    func refresh() async {
        await run("*load") {
            async let infoJSON = brew(["info", "--json=v2", "--installed"])
            async let outJSON = brew(["outdated", "--json=v2", "--greedy-auto-updates"])   // include self-updating apps
            let info = try JSONDecoder().decode(Info.self, from: Data(try await infoJSON.utf8))
            let out = try JSONDecoder().decode(Outdated.self, from: Data(try await outJSON.utf8))
            self.pkgs = packages(info, outdated: Set(out.formulae.map(\.name) + out.casks.map(\.name)))
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    /// brew's `info --json=v2` as rows; shared by the installed list and search results.
    private func packages(_ info: Info, outdated old: Set<String> = []) -> [Pkg] {
        var usedBy: [String: [String]] = [:]
        for f in info.formulae { for d in f.dependencies ?? [] { usedBy[d, default: []].append(f.name) } }
        let f = info.formulae.map { f in
            let inst = f.installed.last
            return Pkg(name: f.name, installed: inst?.version ?? "", latest: f.versions.stable ?? "",
                       isCask: false, desc: f.desc ?? "", outdated: old.contains(f.name), fullName: f.full_name,
                       homepage: f.homepage, license: f.license, tap: f.tap, caveats: f.caveats,
                       source: f.urls?.stable?.url,
                       deps: f.dependencies ?? [], usedBy: usedBy[f.name] ?? [],
                       installedAt: inst?.time.map { Date(timeIntervalSince1970: $0) },
                       onRequest: inst?.installed_on_request, vulns: vulns?[f.name] ?? [])
        }
        let c = info.casks.map { c in
            Pkg(name: c.token, installed: c.installed ?? "", latest: c.version,
                isCask: true, desc: c.desc ?? "", outdated: old.contains(c.token), fullName: c.full_token,
                displayName: c.name?.first, homepage: c.homepage, tap: c.tap, caveats: c.caveats, source: c.url,
                installedAt: c.installed_time.map { Date(timeIntervalSince1970: $0) },
                autoUpdates: c.auto_updates)
        }
        return f + c
    }

    /// `brew search` for both kinds, then `brew info` on the top hits for descriptions and versions.
    func search(_ q: String) async throws -> [Pkg] {
        // brew search exits 1 when nothing matches, and prints no "==> Formulae" headers without a TTY.
        @Sendable func names(_ kind: String) async throws -> [String] {
            let out = try await brew(["search", kind, q], check: false)
            return Array(out.split(separator: "\n").map(String.init)
                .filter { !$0.isEmpty && !$0.contains(" ") && !$0.hasPrefix("==>") }
                .prefix(25))   // ponytail: top 25 per kind; paging if people search broad terms
        }
        async let fNames = names("--formula")
        async let cNames = names("--cask")
        let (f, c) = try await (fNames, cNames)
        @Sendable func info(_ kind: String, _ names: [String]) async -> Info? {
            guard !names.isEmpty else { return Info(formulae: [], casks: []) }
            guard let json = try? await brew(["info", "--json=v2", kind] + names) else { return nil }
            return try? JSONDecoder().decode(Info.self, from: Data(json.utf8))
        }
        /// brew info is all-or-nothing: one broken or untrusted result fails the whole call. Then show
        /// the names anyway, just without descriptions, rather than "no results".
        func bare(_ names: [String], cask: Bool) -> [Pkg] {
            names.map { n in
                Pkg(name: String(n.split(separator: "/").last ?? Substring(n)), installed: "", latest: "",
                    isCask: cask, desc: "", outdated: false, fullName: n)
            }
        }
        async let fInfo = info("--formula", f)
        async let cInfo = info("--cask", c)
        let (fi, ci) = await (fInfo, cInfo)
        let all = packages(Info(formulae: fi?.formulae ?? [], casks: ci?.casks ?? []))
            + (fi == nil ? bare(f, cask: false) : []) + (ci == nil ? bare(c, cask: true) : [])
        let key = q.lowercased()
        func rank(_ p: Pkg) -> Int { p.name == key ? 0 : p.name.hasPrefix(key) ? 1 : 2 }
        return all.sorted { (rank($0), $0.name) < (rank($1), $1.name) }
    }

    /// Runs `brew <verb> [flags] [--cask] [name]`, then reloads (unless `reload` is false: the queue reloads
    /// once at the end). Returns whether brew succeeded.
    @discardableResult
    func act(_ verb: String, _ p: Pkg?, flags: [String] = [], reload: Bool = true) async -> Bool {
        var args = [verb] + flags
        if let p { args += (p.isCask ? ["--cask"] : []) + [p.fullName ?? p.name] }
        var onLine: (@Sendable (String) -> Void)?
        var targets: [Pkg] = []
        if verb == "upgrade" || (verb == "install" && p != nil) {
            targets = p.map { [$0] } ?? pkgs.filter(\.outdated)
            for t in targets { steps[t.name] = p == nil ? .queued : .starting }   // keep other queued rows
            current = p?.name
            batch = p == nil ? (0, targets.count) : nil
            // Main queue is FIFO, so lines are tracked in the order brew printed them.
            onLine = { line in DispatchQueue.main.async { MainActor.assumeIsolated { self.track(line) } } }
        }
        let ok = await run(p?.name ?? "*\(verb)") { _ = try await brew(args, onLine: onLine) }
        // Let queued line updates land before clearing, so they can't re-add steps afterwards.
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        for t in targets where !isQueued(t.name) { steps[t.name] = nil }
        batch = nil; current = nil
        guard reload else {
            // Show the result now; the real versions come with the queue's reload.
            if ok, let p, verb == "upgrade" || verb == "install" {
                if let i = pkgs.firstIndex(where: { $0.id == p.id }) {
                    pkgs[i].outdated = false; pkgs[i].installed = pkgs[i].latest
                } else { var n = p; n.installed = p.latest; pkgs.append(n) }
            }
            return ok
        }
        if ok || p == nil { await refresh() }
        if ok && verb != "update" { await scanVulns() }   // upgrades and uninstalls change what's exposed
        return ok
    }

    /// Per-package upgrades/installs clicked while brew is busy. brew runs one install at a time (a second
    /// one fails on its lock), so they wait here and run one app at a time, in click order; each row shows
    /// "Queued" meanwhile.
    private(set) var queue: [(verb: String, p: Pkg)] = []
    private var draining = false

    func enqueue(_ verb: String, _ p: Pkg) {
        guard !working.contains(p.name), !isQueued(p.name) else { return }
        queue.append((verb, p))
        steps[p.name] = .queued
        guard !draining else { return }
        draining = true
        Task {
            while !queue.isEmpty {
                // ponytail: polls every 0.3 s for brew to go idle; an idle continuation if this ever matters
                while busy { try? await Task.sleep(for: .milliseconds(300)) }
                let next = queue.removeFirst()
                await act(next.verb, next.p, reload: false)   // the next app starts right away
            }
            draining = false
            await refresh()
            await scanVulns()
        }
    }

    func isQueued(_ name: String) -> Bool { queue.contains { $0.p.name == name } }

    /// "Purge": casks also delete their app data (`--zap`); formulae also drop dependencies nothing needs now.
    func purge(_ p: Pkg) async {
        if p.isCask {
            await act("uninstall", p, flags: ["--zap"])
        } else if await act("uninstall", p) {
            await act("autoremove", nil)
        }
    }

    /// Checks installed formulae against OSV.dev. Runs outside `working` so it never blocks actions.
    func scanVulns() async {
        guard !scanning else { return }
        scanning = true
        defer { scanning = false }
        do {
            let json = try await brew(["vulns", "--json"], check: false)
            let report = try JSONDecoder().decode(VulnReport.self, from: Data(json.utf8))
            let found = Dictionary(report.findings.map { ($0.formula, $0.vulnerabilities) }, uniquingKeysWith: +)
            vulns = found
            vulnsCheckedAt = Date()
            vulnsChecked = report.checked ?? 0
            for i in pkgs.indices where !pkgs[i].isCask { pkgs[i].vulns = found[pkgs[i].name] ?? [] }
        } catch {
            self.error = "Vulnerability check failed: \(error.localizedDescription)"
        }
    }

    private func track(_ line: String) {
        switch StepLine.parse(line) {
        case .starts(let name)?:
            // Tap formulae print their full name ("snyk/tap/snyk"); dependents brew adds aren't rows: skip them.
            guard let key = steps.keys.first(where: { name == $0 || name.hasSuffix("/" + $0) }) else { return }
            if let current, current != key {
                steps[current] = .done
                if let b = batch { batch = (min(b.done + 1, b.total), b.total) }
            }
            current = key
            if (steps[key]?.fraction ?? 0) < Step.starting.fraction { steps[key] = .starting }   // never back from Downloading
        case .reached(let step)?:
            if let current, let now = steps[current], now.fraction < step.fraction { steps[current] = step }
            // Several packages: brew fetches all their downloads together before the first "Upgrading" line,
            // so every row in this run (not ones queued for a later run) is downloading.
            if current == nil, step == .downloading {
                for (name, now) in steps where now.fraction < step.fraction && !isQueued(name) { steps[name] = step }
            }
        case nil: break
        }
    }

    @discardableResult
    private func run(_ key: String, _ body: () async throws -> Void) async -> Bool {
        working.insert(key)
        defer { working.remove(key) }
        do { try await body(); return true } catch { self.error = error.localizedDescription; return false }
    }
}
