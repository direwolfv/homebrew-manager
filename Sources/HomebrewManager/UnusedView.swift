import SwiftUI

/// Formulae installed only as dependencies that nothing needs any more (`brew autoremove`).
struct UnusedView: View {
    let store: Store
    @State private var names: [String]?
    @State private var error: String?
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Formulae that were installed as dependencies and are no longer needed by anything you installed.")
                .foregroundStyle(.secondary)

            if let names, !names.isEmpty {
                List(names, id: \.self) { n in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n).font(.system(size: 13, weight: .semibold))
                        if let d = store.pkgs.first(where: { $0.name == n && !$0.isCask })?.desc, !d.isEmpty {
                            Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.bordered)
            } else if names != nil {
                ContentUnavailableView("Nothing unused", systemImage: "checkmark.circle",
                                       description: Text("Every dependency is still needed."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if error == nil {
                ProgressView("Checking…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }

            HStack {
                Spacer()
                Button("Remove \(names?.count ?? 0) Unused…", role: .destructive) { confirm = true }
                    .help("brew autoremove: uninstall these formulae")
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(names?.isEmpty != false || store.busy)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog("Remove \(names?.count ?? 0) unused formulae?", isPresented: $confirm) {
            Button("Remove", role: .destructive) {
                Task { await store.act("autoremove", nil); await load() }
            }
        } message: {
            Text((names ?? []).joined(separator: ", "))
        }
        .task { await load() }
    }

    private func load() async {
        error = nil
        do { names = UnusedView.parse(try await brew(["autoremove", "-n"])) } catch { self.error = error.localizedDescription }
    }

    /// `brew autoremove -n` prints "==> Would autoremove N unneeded formulae:" then one name per line.
    static func parse(_ out: String) -> [String] {
        let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let head = lines.firstIndex(where: { $0.hasPrefix("==>") && $0.contains("unneeded") }) else { return [] }
        return Array(lines[(head + 1)...].prefix { !$0.isEmpty && !$0.hasPrefix("==>") })
    }

    #if DEBUG
    static func check() {
        assert(parse("") == [])
        assert(parse("==> Would autoremove 2 unneeded formulae:\nlibfoo\nlibbar\n") == ["libfoo", "libbar"])
        assert(parse("Warning: x\n==> Would autoremove 1 unneeded formula:\nlibfoo\n==> Other\nnope") == ["libfoo"])
    }
    #endif
}
