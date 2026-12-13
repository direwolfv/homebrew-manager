import AppKit
import SwiftUI

/// The Commands page: every brew command the app has run, newest first; click one to show its log under it.
struct CommandsView: View {
    private let console = Console.shared
    @State private var open: Set<UUID> = []
    @State private var full: Set<UUID> = []
    @State private var hovered: UUID?
    private static let preview = 8_000   // characters shown before "Show all": huge Text makes the list sluggish

    var body: some View {
        List(console.runs.reversed()) { r in
            let isOpen = open.contains(r.id)
            VStack(alignment: .leading, spacing: 8) {
                // A plain Button, not onTapGesture: List swallows taps on macOS, buttons always fire.
                Button {
                    if isOpen { open.remove(r.id) } else { open.insert(r.id) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                        row(r)
                    }
                    .padding(.vertical, 4).padding(.horizontal, 6)
                    .contentShape(.rect)
                    .background(hovered == r.id ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? r.id : (hovered == r.id ? nil : hovered) }
                .accessibilityLabel("\(r.command), \(isOpen ? "collapse" : "expand") log")
                if isOpen { log(r) }
            }
            .contextMenu {
                Button("Copy Command") { copy(r.command) }
                Button("Copy Output") { copy("$ \(r.command)\n\(r.output)") }
            }
        }
        .overlay {
            if console.runs.isEmpty {
                ContentUnavailableView("No commands yet", systemImage: "terminal",
                                       description: Text("brew commands the app runs show up here."))
            }
        }
        .toolbar {
            Button("Collapse All", systemImage: "rectangle.compress.vertical") { open.removeAll() }
                .disabled(open.isEmpty)
            Button("Clear", systemImage: "trash") { console.clear() }
                .help("Remove finished commands")
                .disabled(console.runs.allSatisfy { $0.ended == nil })
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func row(_ r: BrewRun) -> some View {
        HStack(spacing: 10) {
            status(r).frame(width: 18)
            Text(r.command).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            Spacer()
            if let end = r.ended {
                Text(Duration.seconds(end.timeIntervalSince(r.started))
                    .formatted(.units(allowed: [.minutes, .seconds, .milliseconds], width: .narrow, maximumUnitCount: 2)))
                    .foregroundStyle(.secondary)
            } else {
                Text(r.started, style: .timer).foregroundStyle(.secondary)
            }
            Text(r.started, format: .dateTime.hour().minute().second()).foregroundStyle(.tertiary)
        }
        .font(.caption.monospacedDigit())
    }

    @ViewBuilder private func status(_ r: BrewRun) -> some View {
        switch r.status {
        case nil where r.ended == nil: ProgressView().controlSize(.mini).help("Running")
        case 0: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Finished")
        case let s?: Image(systemName: "xmark.circle.fill").foregroundStyle(.red).help("Exited with \(s)")
        case nil: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("brew didn't start")
        }
    }

    /// One command's own output, inline under its row, like a terminal. The list scrolls; collapse long ones.
    private func log(_ r: BrewRun) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let cut = !full.contains(r.id) && r.output.count > Self.preview
            Text(r.output.isEmpty ? (r.ended == nil ? "Running…" : "(no output)")
                 : cut ? String(r.output.prefix(Self.preview)) + "…" : r.output)
                .foregroundStyle(r.output.isEmpty ? .secondary : .primary)
            if cut {
                Button("Show all \(r.output.utf8.count.formatted(.byteCount(style: .file)))") { full.insert(r.id) }
                    .buttonStyle(.link)
            }
            if r.dropped > 0 {
                Text("… \(r.dropped.formatted(.byteCount(style: .file))) more not kept").foregroundStyle(.secondary)
            }
            if let s = r.status, s != 0 { Text("[exit \(s)]").foregroundStyle(.red) }
        }
        .font(.system(size: 12, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
        .padding(.leading, 22)
    }
}
