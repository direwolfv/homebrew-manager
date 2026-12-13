import SwiftUI

struct InfoView: View {
    let p: Pkg?

    var body: some View {
        if let p {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        PkgIcon(p: p, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName ?? p.name).font(.title3.weight(.semibold))
                            Text([p.kind, p.tap].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !p.desc.isEmpty { Text(p.desc) }
                    if let home = p.homepage, let url = URL(string: home) {
                        Link(destination: url) { Label(url.host() ?? home, systemImage: "safari") }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        row("Installed", p.installed)
                        row("Latest", p.latest, highlight: p.outdated)
                        if let d = p.installedAt { row("Installed on", d.formatted(date: .abbreviated, time: .omitted)) }
                        if let r = p.onRequest { row("Installed as", r ? "Requested" : "Dependency") }
                        if let a = p.autoUpdates { row("Auto-updates", a ? "Yes" : "No") }
                        if let l = p.license { row("License", l) }
                    }
                    .font(.callout)
                    if p.outdated { ReleaseNotes(p: p) }
                    if !p.vulns.isEmpty {
                        section("Vulnerabilities · \(p.vulns.count)") {
                            ForEach(p.vulns, id: \.self) { v in vuln(v) }
                        }
                    }
                    list("Dependencies", p.deps)
                    list("Used by", p.usedBy)
                    if let c = p.caveats, !c.isEmpty {
                        section("Caveats") {
                            Text(c.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("No Selection", systemImage: "info.circle",
                                   description: Text("Select a package to see its details."))
        }
    }

    private func vuln(_ v: Vuln) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(v.severity.capitalized).font(.caption2.weight(.semibold)).foregroundStyle(v.color)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(v.color.opacity(0.15), in: .capsule)
                if let url = v.url { Link(v.id, destination: url).font(.callout.monospaced()) } else { Text(v.id) }
            }
            if let s = v.summary, !s.isEmpty { Text(s).font(.caption).fixedSize(horizontal: false, vertical: true) }
            if !v.fixes.isEmpty {
                Text("Fixed in \(v.fixes.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func row(_ k: String, _ v: String, highlight: Bool = false) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).foregroundStyle(highlight ? .orange : .primary).fontWeight(highlight ? .semibold : .regular)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder private func list(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            section("\(title) · \(items.count)") { Text(items.joined(separator: ", ")).font(.callout) }
        }
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

/// "What's new" for the version an upgrade brings: the GitHub release notes, when the project is on GitHub.
/// brew has no release notes of its own, so other projects get only their homepage link above.
struct ReleaseNotes: View {
    let p: Pkg
    @State private var release: Release?
    @State private var loading = true

    struct Release: Decodable { let html_url: URL, body: String? }

    var body: some View {
        if let repo = Self.repo(p) {
            VStack(alignment: .leading, spacing: 6) {
                Text("What's new in \(p.latest)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if loading {
                    ProgressView().controlSize(.small)
                } else if let release {
                    let text = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        // Inline Markdown only (links, bold, code); lists and headings stay as plain lines.
                        Text((try? AttributedString(markdown: String(text.prefix(3000)), options:
                                .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
                            .font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    Link("Full release notes on GitHub", destination: release.html_url).font(.caption)
                } else {
                    Link("No notes for this version · see releases on GitHub",
                         destination: URL(string: "https://github.com/\(repo)/releases")!).font(.caption)
                }
            }
            .task(id: p.id + p.latest) {
                loading = true
                release = await Self.fetch(repo: repo, version: p.latest)
                loading = false
            }
        }
    }

    /// "owner/repo" from the homepage or download URL, if either is on github.com.
    static func repo(_ p: Pkg) -> String? {
        for case let s? in [p.homepage, p.source] {
            guard let u = URL(string: s), u.host() == "github.com" else { continue }
            let parts = u.path().split(separator: "/")
            if parts.count >= 2 { return "\(parts[0])/\(parts[1])" }
        }
        return nil
    }

    // ponytail: in-memory cache only; GitHub allows 60 unauthenticated calls an hour, plenty for clicking around.
    @MainActor private static var cache: [String: Release] = [:]

    /// Tries tag "v1.2.3", then "1.2.3". Cask versions like "1.2.3,abc" use the part before the comma.
    @MainActor static func fetch(repo: String, version: String) async -> Release? {
        let key = repo + "@" + version
        if let hit = cache[key] { return hit }
        let v = String(version.split(separator: ",").first ?? "")
        var found: Release?
        for tag in ["v" + v, v] where !v.isEmpty {
            guard let t = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "https://api.github.com/repos/\(repo)/releases/tags/\(t)") else { continue }
            var req = URLRequest(url: url)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else { continue }
            found = try? JSONDecoder().decode(Release.self, from: data)
            if found != nil { break }
        }
        cache[key] = found   // misses aren't kept: offline or rate-limited can try again
        return found
    }
}
