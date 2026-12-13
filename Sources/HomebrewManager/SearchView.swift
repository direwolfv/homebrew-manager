import SwiftUI

/// Search all of Homebrew (formulae and casks) and install from the results.
struct SearchView: View {
    let store: Store
    @State private var query = ""
    @State private var results: [Pkg]?
    @State private var searching = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search Homebrew formulae and casks", text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)

            if let results, !results.isEmpty {
                List(results) { p in row(p) }
                    .listStyle(.bordered)
            } else if searching {
                ProgressView("Searching…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results != nil {
                ContentUnavailableView.search(text: query).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Find something to install", systemImage: "magnifyingglass",
                                       description: Text("Type a name or a word from its description, like ripgrep or browser."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Debounce: a new keystroke cancels the pending search before it starts brew.
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { results = nil; return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            searching = true
            defer { searching = false }
            do {
                let found = try await store.search(q)
                if !Task.isCancelled { results = found; error = nil }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func row(_ p: Pkg) -> some View {
        let installed = store.pkgs.contains { $0.name == p.name && $0.isCask == p.isCask }
        return HStack(spacing: 12) {
            PkgIcon(p: p, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(p.displayName ?? p.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if p.displayName != nil { Text(p.name).font(.caption).foregroundStyle(.secondary) }
                }
                Text(p.desc).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer()
            Text(p.latest).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            Group {
                if store.working.contains(p.name) || store.isQueued(p.name), let step = store.steps[p.name] {
                    StepBar(step: step, name: p.name)
                } else if installed {
                    Label("Installed", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Install", systemImage: "arrow.down") { store.enqueue("install", p) }   // queues if brew is busy
                        .labelStyle(.titleAndIcon)
                        .buttonStyle(.bordered).controlSize(.small)
                        .help("brew install \(p.isCask ? "--cask " : "")\(p.fullName ?? p.name)")
                }
            }
            .frame(width: 100, alignment: .trailing)
        }
        .padding(.vertical, 3)
    }
}
