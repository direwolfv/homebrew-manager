import AppKit
import SwiftUI

struct Pkg: Identifiable, Hashable {
    let name: String
    var installed: String
    let latest: String, isCask: Bool, desc: String
    var outdated: Bool
    /// Tap-qualified name ("hashicorp/tap/terraform"); brew needs it to install from a tap.
    var fullName: String?
    var displayName: String?
    var homepage: String?, license: String?, tap: String?, caveats: String?
    /// Download URL; with the homepage, tells us if the project is on GitHub (for release notes).
    var source: String?
    var deps: [String] = [], usedBy: [String] = []
    var installedAt: Date?
    var onRequest: Bool?, autoUpdates: Bool?
    /// Open advisories from `brew vulns` (formulae only; casks aren't scanned).
    var vulns: [Vuln] = []
    var id: String { (isCask ? "cask:" : "formula:") + name }
    var kind: String { isCask ? "Cask" : "Formula" }
    /// An app that updates itself: plain `brew upgrade` skips it, so Upgrade All adds --greedy-auto-updates.
    var selfUpdating: Bool { isCask && autoUpdates == true }
}

/// One open advisory from `brew vulns --json` (OSV.dev).
struct Vuln: Decodable, Hashable {
    let id: String, severity: String, summary: String?, fixed_versions: [String]?
    var url: URL? { URL(string: "https://osv.dev/vulnerability/\(id)") }
    /// Fixes are versions or, for unreleased ones, 40-character commit hashes: shorten those.
    var fixes: [String] {
        (fixed_versions ?? []).map { $0.count == 40 && $0.allSatisfy(\.isHexDigit) ? "commit \($0.prefix(7))" : $0 }
    }
    var color: Color {
        switch severity {
        case "CRITICAL", "HIGH": .red
        case "MEDIUM": .orange
        default: .secondary
        }
    }
}

enum Filter: String, CaseIterable {
    case search = "Search & Install", all = "All packages", outdated = "Updates", vulnerable = "Vulnerable", formulae = "Formulae", casks = "Casks", cache = "Cache", unused = "Unused", commands = "Commands"
    static let library: [Filter] = [.all, .outdated, .vulnerable, .formulae, .casks]
    var icon: String {
        switch self {
        case .search: "magnifyingglass"
        case .all: "shippingbox"
        case .outdated: "arrow.up.circle"
        case .vulnerable: "exclamationmark.shield"
        case .formulae: "terminal"
        case .casks: "macwindow"
        case .cache: "internaldrive"
        case .unused: "shippingbox.and.arrow.backward"
        case .commands: "apple.terminal"
        }
    }
    func matches(_ p: Pkg) -> Bool {
        switch self {
        case .all: true
        case .outdated: p.outdated
        case .vulnerable: !p.vulns.isEmpty
        case .formulae: !p.isCask
        case .casks: p.isCask
        case .search, .cache, .unused, .commands: false
        }
    }
}

enum Theme: String, CaseIterable {
    case system, light, dark
    var icon: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
