import PatchbeamCore
import SwiftUI

/// Names the repair that needs you when the cockpit is showing a different one.
struct AttentionRow: View {
    var model: AppModel

    var body: some View {
        // The other attempt of the selected comparison already shows its status in the switcher.
        if let c = model.attentionCapsule, c.id != model.selected?.id,
           c.comparisonID == nil || c.comparisonID != model.selected?.comparisonID {
            let style = StatusStyle(c.status)
            HStack(spacing: 6) {
                Image(systemName: style.symbol).foregroundStyle(style.color)
                Text("\(style.label): \(c.attemptName.map { "\($0), " } ?? "")\(c.repoDisplayName) — \(c.title)")
                    .foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button("Show") { model.select(c.id) }.buttonStyle(PanelButtonStyle(kind: .quiet))
                    .accessibilityLabel("Show \(c.title)")
            }
            .font(.system(size: 11))
        }
    }
}

/// The waiting repairs, in the order they'll start.
struct QueueList: View {
    @Bindable var model: AppModel

    private static let rowHeight: CGFloat = 22

    var body: some View {
        let waiting = model.waitingCapsules
        if !waiting.isEmpty {
            // Folded away while an approval card needs the room.
            let open = model.showQueue && model.selected?.status != .awaitingApproval
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Button { model.showQueue.toggle() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                            Text("\(waiting.count) waiting\(model.queue.isPaused ? " · Queue paused" : "")")
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.queue.isPaused ? Theme.warning : Theme.textSecondary)
                    .accessibilityLabel("\(waiting.count) waiting. \(model.queue.isPaused ? "Queue paused. " : "")\(open ? "Hide" : "Show") the list")
                    Spacer()
                    if model.queue.isPaused {
                        Button("Resume Queue") { model.resumeQueue() }.buttonStyle(PanelButtonStyle(kind: .quiet))
                    } else {
                        Button("Pause Queue") { model.pauseQueue() }.buttonStyle(PanelButtonStyle(kind: .quiet))
                    }
                }
                if let reason = model.queue.pauseReason {
                    Text(reason).foregroundStyle(Theme.warning).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(reason)
                }
                if open {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(waiting.enumerated()), id: \.element.id) { index, c in
                                row(c, position: index + 1, count: waiting.count)
                            }
                        }
                    }
                    .frame(height: CGFloat(min(waiting.count, 3)) * Self.rowHeight)
                }
            }
            .font(.system(size: 11, weight: .medium))
        }
    }

    private func row(_ c: Capsule, position: Int, count: Int) -> some View {
        HStack(spacing: 6) {
            Button { model.select(c.id) } label: {
                Text("\(position). \(c.comparisonID == nil ? "" : "Two attempts · ")\(c.repoDisplayName) — \(c.title)").lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Theme.text)
            .accessibilityLabel("Waiting, number \(position): \(c.comparisonID == nil ? "" : "two attempts at ")\(c.title) in \(c.repoDisplayName)")
            Button { model.moveWaiting(c, by: -1) } label: { Image(systemName: "arrow.up") }
                .disabled(position == 1).help("Move up").accessibilityLabel("Move \(c.title) up")
            Button { model.moveWaiting(c, by: 1) } label: { Image(systemName: "arrow.down") }
                .disabled(position == count).help("Move down").accessibilityLabel("Move \(c.title) down")
            Button { model.removeWaiting(c) } label: { Image(systemName: "xmark") }
                .help("Remove from queue").accessibilityLabel("Remove \(c.title) from the queue")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.textSecondary)
        .frame(height: Self.rowHeight)
    }
}
