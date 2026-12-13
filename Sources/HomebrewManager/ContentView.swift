import SwiftUI

struct ContentView: View {
    @State private var store = Store()
    @State private var search = ""
    @State private var filter: Filter? = .all
    @State private var confirmUninstall: Pkg?
    @State private var selection: Pkg.ID?
    @State private var showInfo = false
    @AppStorage("theme") private var theme = Theme.system

    private var current: Filter { filter ?? .all }
    private var outdatedCount: Int { store.pkgs.filter(\.outdated).count }

    private var shown: [Pkg] {
        store.pkgs.filter {
            current.matches($0) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                || $0.desc.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            switch current {
            case .cache: CacheView().navigationTitle(Filter.cache.rawValue)
            case .search: SearchView(store: store).navigationTitle(Filter.search.rawValue)
            case .unused: UnusedView(store: store).navigationTitle("Unused Dependencies")
            case .commands: CommandsView().navigationTitle(Filter.commands.rawValue)
            default: packages
            }
        }
        .confirmationDialog("Uninstall \(confirmUninstall?.name ?? "")?",
                            isPresented: .init(get: { confirmUninstall != nil }, set: { if !$0 { confirmUninstall = nil } }),
                            presenting: confirmUninstall) { p in
            Button("Uninstall") { Task { await store.act("uninstall", p) } }
            Button(p.isCask ? "Uninstall and Remove App Data" : "Uninstall and Remove Unused Dependencies",
                   role: .destructive) { Task { await store.purge(p) } }
        } message: { p in
            Text(p.isCask
                 ? "Uninstall: brew uninstall --cask \(p.name)\nRemove App Data also deletes its settings, caches and "
                   + "support files (brew uninstall --zap). This can't be undone and may remove files other apps share."
                 : "Uninstall: brew uninstall \(p.name)\nRemove Unused Dependencies then runs brew autoremove, which "
                   + "removes every dependency no installed formula needs, including ones left over from earlier "
                   + "uninstalls, not only this package's. Maintenance › Unused lists what's unused right now.")
        }
        .sheet(item: .init(get: { Sudo.shared.request }, set: { if $0 == nil { Sudo.shared.submit(nil) } })) { r in
            PasswordSheet(request: r)
        }
        .alert("brew failed", isPresented: .init(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
        } message: { Text(store.error ?? "") }
        .onChange(of: theme, initial: true) { NSApp.appearance = theme.appearance }
        .frame(minWidth: 900, minHeight: 520)
        // Show installed packages right away, then `brew update` and reload so "outdated" is current.
        .task { await store.refresh(); await store.act("update", nil); await store.scanVulns() }
    }

    private var sidebar: some View {
        List(selection: $filter) {
            Section("Homebrew") {
                Label(Filter.search.rawValue, systemImage: Filter.search.icon).padding(.vertical, 3).tag(Filter.search)
            }
            Section("Library") {
                ForEach(Filter.library, id: \.self) { f in
                    Label(f.rawValue, systemImage: f.icon)
                        .badge(store.pkgs.filter(f.matches).count)
                        .padding(.vertical, 3)
                }
            }
            Section("Maintenance") {
                ForEach([Filter.cache, .unused], id: \.self) { f in
                    Label(f.rawValue, systemImage: f.icon).padding(.vertical, 3).tag(f)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Text("Appearance").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Appearance", selection: $theme) {
                    ForEach(Theme.allCases, id: \.self) { t in
                        Label(t.rawValue.capitalized, systemImage: t.icon).labelStyle(.iconOnly).tag(t)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(12)
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 230)
    }

    private var packages: some View {
        // No List selection: its solid accent highlight is too loud. Each row is a plain Button instead
        // (onTapGesture inside a macOS List misses clicks); the row's own buttons still take their clicks.
        List {
            ForEach(shown) { p in
                Button { selection = selection == p.id ? nil : p.id } label: {
                    PkgRow(p: p,
                           working: store.working.contains(p.name) || store.isQueued(p.name)
                               || (p.outdated && store.working.contains("*upgrade")),
                           locked: store.busy, step: store.steps[p.name], compact: showInfo,
                           upgrade: { store.enqueue("upgrade", p) }, uninstall: { confirmUninstall = p })
                }
                .buttonStyle(.plain)
                .listRowBackground(selection == p.id
                    ? RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12)).padding(.horizontal, 6)
                    : nil)
                .contextMenu {
                    Group {
                        // Upgrade queues behind whatever brew is doing; Uninstall waits for brew to be idle.
                        Button("Upgrade", systemImage: "arrow.up") { store.enqueue("upgrade", p) }
                            .disabled(!p.outdated || store.working.contains(p.name) || store.isQueued(p.name))
                        Button("Uninstall…", systemImage: "trash", role: .destructive) { confirmUninstall = p }
                            .disabled(store.busy)
                    }
                    .labelStyle(.titleAndIcon)   // menus drop icons unless asked
                }
            }
        }
        // A fresh list per section: one shared List keeps its scroll offset, so a short section
        // opened after scrolling a long one shows only its last rows.
        .id(current)
        // Two-finger pull down at the top: brew update + reload, same as the Update button.
        .modifier(PullToRefresh(enabled: !store.busy) { Task { await store.act("update", nil) } })
        .overlay {
            if store.pkgs.isEmpty && store.working.contains("*load") {
                ProgressView("Loading packages…")
            } else if shown.isEmpty && !store.working.contains("*load") {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if current == .vulnerable {
                    if store.scanning {
                        ProgressView("Checking for known vulnerabilities…")
                    } else {
                        ContentUnavailableView("No known vulnerabilities", systemImage: "checkmark.shield",
                                               description: Text("Installed formulae checked against OSV.dev. Casks aren't checked."))
                    }
                } else if current == .outdated {
                    ContentUnavailableView("You're all up to date", systemImage: "checkmark.circle",
                                           description: Text("Nothing to upgrade."))
                }
            }
        }
        .inspector(isPresented: $showInfo) {
            InfoView(p: store.pkgs.first { $0.id == selection })
                .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
        }
        // Clicking the selected row again (or switching sections) deselects, which closes the panel.
        .onChange(of: selection) { showInfo = selection != nil }
        .onChange(of: filter) { selection = nil }
        .searchable(text: $search)
        .navigationTitle(current.rawValue)
        .navigationSubtitle(current == .vulnerable
            ? (store.scanning ? "Checking OSV.dev…"
               : store.vulnsCheckedAt.map { "\(store.vulnsChecked) formulae checked at \($0.formatted(date: .omitted, time: .shortened)) · casks not checked" }
               ?? "Not checked yet")
            : store.batch.map { "Upgrading \(min($0.done + 1, $0.total)) of \($0.total)…" }
            ?? (store.working.contains("*update") ? "Checking for updates…"
            : store.working.contains("*load") ? "Refreshing packages…"
            : "\(shown.count) shown · " + (outdatedCount > 0 ? "\(outdatedCount) updates available" : "everything up to date")))
        .toolbar {
            ToolbarItemGroup {
                Button("Update", systemImage: "arrow.clockwise") { Task { await store.act("update", nil) } }
                    .symbolEffect(.pulse, isActive: store.working.contains("*update"))
                .help("brew update: fetch latest package definitions")
                .disabled(store.busy)
                Button(store.batch.map { "Upgrade All \($0.done)/\($0.total)" } ?? "Upgrade All", systemImage: "arrow.up") {
                    // Everything in Updates, including apps that update themselves (plain brew upgrade skips those).
                    Task { await store.act("upgrade", nil, flags: ["--greedy-auto-updates"]) }
                }
                .symbolEffect(.pulse, isActive: store.working.contains("*upgrade"))
                .help("brew upgrade --greedy-auto-updates: upgrade everything in Updates, including apps that update themselves")
                .disabled(store.busy || outdatedCount == 0)
                if current == .vulnerable {
                    Button("Check Again", systemImage: "exclamationmark.shield") { Task { await store.scanVulns() } }
                        .symbolEffect(.pulse, isActive: store.scanning)
                    .help("brew vulns: check installed formulae against OSV.dev")
                    .disabled(store.scanning)
                }
                Button(Filter.commands.rawValue, systemImage: Filter.commands.icon) { filter = .commands }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .help("See the brew commands this app runs and their output (⇧⌘T)")
                Button("Info", systemImage: "info.circle") { showInfo.toggle() }
                    .help("Show package details")
            }
        }
    }
}

/// Pull-to-refresh for a macOS List: macOS has no built-in one (`.refreshable` adds no gesture there), so this
/// watches the trackpad's rubber-band overscroll at the top. A small ring fills as you pull; past `threshold`
/// it runs `action` once per pull. Needs macOS 15 for scroll geometry; on 14 it does nothing (use Update).
struct PullToRefresh: ViewModifier {
    var enabled: Bool
    private let threshold: CGFloat = 60
    let action: () -> Void
    @State private var pull: CGFloat = 0
    @State private var fired = false

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
                .onScrollGeometryChange(for: CGFloat.self) { max(0, -($0.contentOffset.y + $0.contentInsets.top)) } action: { _, now in
                    pull = now
                    if now == 0 { fired = false }   // back at rest: the next pull can fire again
                    if enabled, !fired, now >= threshold { fired = true; action() }
                }
                .overlay(alignment: .top) {
                    if pull > 8 {
                        ProgressView(value: min(pull / threshold, 1))
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .padding(.top, 6)
                            .accessibilityLabel("Pull to refresh")
                    }
                }
        } else {
            content
        }
    }
}
