import SwiftUI

struct PkgRow: View {
    let p: Pkg
    /// brew is acting on this package.
    var working = false
    /// brew is busy with something else: Uninstall waits (Upgrade still queues).
    var locked = false
    /// Upgrade progress, when brew is upgrading this package.
    var step: Step?
    /// The info panel is open: drop the tag, counts and versions it already shows.
    var compact = false
    let upgrade: () -> Void
    let uninstall: () -> Void
    @State private var hover = false

    /// Long cask versions ("2026.2.2.9,rabbit2-patch1") keep their ends; the full one is in the tooltip.
    private func short(_ v: String) -> String {
        v.count > 14 ? "\(v.prefix(7))…\(v.suffix(6))" : v
    }

    /// A small grey capsule next to the name; never wraps.
    private func tag(_ text: String, _ tip: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(.quaternary, in: .capsule)
            .help(tip)
    }

    private func count(_ icon: String, _ n: Int, _ tip: String) -> some View {
        HStack(spacing: 3) { Image(systemName: icon); Text("\(n)") }
            .help(tip)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tip)
    }

    var body: some View {
        HStack(spacing: 14) {
            PkgIcon(p: p, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(p.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        .layoutPriority(1)   // the shield gives way first
                    if let worst = p.vulns.first(where: { $0.color == .red }) ?? p.vulns.first {
                        Label("\(p.vulns.count)", systemImage: "exclamationmark.shield.fill")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(worst.color)
                            .help("\(p.vulns.count) known \(p.vulns.count == 1 ? "vulnerability" : "vulnerabilities"): "
                                  + p.vulns.map(\.id).joined(separator: ", "))
                            .accessibilityLabel("\(p.vulns.count) known vulnerabilities")
                            .fixedSize()
                    }
                }
                // Tags sit on the description line: the description shortens, the name keeps its room.
                HStack(spacing: 6) {
                    if p.outdated && p.selfUpdating && !compact {
                        tag("updates itself", "This app updates itself, but it's behind. Upgrade it here, with Upgrade All, or from inside the app.")
                    }
                    if p.onRequest == false && !compact {
                        tag("dependency", "Installed as a dependency, not requested directly")
                    }
                    Text(p.desc).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer()
            if !compact {
                // Versions take only their own width; their right edges line up against the fixed counts column.
                HStack(spacing: 8) {
                    Text(short(p.installed))
                    if p.outdated {
                        Image(systemName: "arrow.right").font(.caption2)
                        Text(short(p.latest)).fontWeight(.semibold).foregroundStyle(.orange)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.orange.opacity(0.15), in: .capsule)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .help(p.outdated ? "\(p.installed) → \(p.latest)" : p.installed)
                // One fixed slot per count, so each icon sits at the same x on every row.
                HStack(spacing: 6) {
                    Group {
                        if !p.deps.isEmpty {
                            count("shippingbox", p.deps.count, "Depends on: " + p.deps.joined(separator: ", "))
                        } else { Color.clear }
                    }
                    .frame(width: 38, alignment: .leading)
                    Group {
                        if !p.usedBy.isEmpty {
                            count("arrow.turn.up.left", p.usedBy.count, "Used by: " + p.usedBy.joined(separator: ", "))
                        } else { Color.clear }
                    }
                    .frame(width: 38, alignment: .leading)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(height: 16)
            }
            HStack(spacing: 6) {
                if working, let step {
                    StepBar(step: step, name: p.name)
                } else if working {
                    ProgressView().controlSize(.small).help("brew is working on \(p.name)")
                } else {
                    if p.outdated {
                        Button("Upgrade", systemImage: "arrow.up", action: upgrade)   // same icon as Upgrade All
                            .labelStyle(.titleAndIcon).buttonStyle(.bordered).controlSize(.small)
                    }
                    Button(action: uninstall) { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help("Uninstall")
                        .accessibilityLabel("Uninstall \(p.name)")
                        .opacity(hover ? 1 : 0)
                        .disabled(locked)
                }
            }
            .frame(width: 110, alignment: .trailing)
        }
        .frame(minHeight: 60)
        .contentShape(.rect)
        .onHover { hover = $0 }
    }
}

/// An upgrade/install step: "Queued" as text, otherwise a small bar with the step under it.
struct StepBar: View {
    let step: Step
    let name: String

    var body: some View {
        if step.fraction == 0 {
            Text(step.label).font(.caption).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ProgressView(value: step.fraction).controlSize(.small).frame(width: 80)
                Text(step.label).font(.caption2).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name): \(step.label)")
        }
    }
}

struct PkgIcon: View {
    let p: Pkg
    let size: CGFloat

    var body: some View {
        let tint: Color = p.isCask ? .blue : .green
        Image(systemName: p.isCask ? "macwindow" : "terminal")
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.14), in: .rect(cornerRadius: size / 4))
            .help(p.kind)
            .accessibilityLabel(p.kind)
    }
}
