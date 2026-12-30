import PatchbeamCore
import SwiftUI

/// Sits near the top of the cockpit when the selected repair is one of two attempts.
struct AttemptSwitcher: View {
    var model: AppModel
    var capsule: Capsule

    var body: some View {
        if let key = capsule.comparisonID {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    ForEach(ComparisonSide.allCases, id: \.self) { side in
                        segment(side, model.attempt(side, of: key))
                    }
                    Button { model.showComparison(key) } label: { Image(systemName: "rectangle.split.2x1") }
                        .buttonStyle(PanelButtonStyle(kind: .quiet))
                        .keyboardShortcut("d", modifiers: .command)
                        .help("Compare side by side (⌘D)")
                        .accessibilityLabel("Compare both attempts side by side")
                }
                if capsule.otherAttemptApplied == true {
                    Label("Can't be applied: the other attempt was, or may have been.", systemImage: "nosign")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .font(.system(size: 11, weight: .medium))
        }
    }

    @ViewBuilder
    private func segment(_ side: ComparisonSide, _ c: Capsule?) -> some View {
        let selected = c?.id == capsule.id
        let style = c.map { StatusStyle($0.status) }
        let status = c?.statusLabel ?? "No longer in history"
        Button {
            if let c { model.select(c.id) }
        } label: {
            HStack(spacing: 4) {
                Text(side.rawValue).fontWeight(.bold)
                Image(systemName: style?.symbol ?? "trash").foregroundStyle(style?.color ?? Theme.textSubdued)
                Text(status).lineLimit(1).truncationMode(.tail)
            }
            .foregroundStyle(selected ? Theme.text : Theme.textSecondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Theme.surfaceRaised : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Theme.accent : Theme.separator.opacity(0.6), lineWidth: selected ? 1.2 : Theme.edgeWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(c == nil)
        .keyboardShortcut(side == .a ? "[" : "]", modifiers: .command)
        .help("Attempt \(side.rawValue): \(status)")
        .accessibilityLabel("Attempt \(side.rawValue): \(status)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Both attempts side by side in their own window: facts, then each diff. Neither is ranked.
struct ComparisonWindowView: View {
    var model: AppModel
    var comparisonID: UUID
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Two attempts at one problem. Passing checks doesn't show that one fix is better; read both diffs.")
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                ForEach(ComparisonSide.allCases, id: \.self) { side in
                    column(side, model.attempt(side, of: comparisonID))
                }
            }
        }
        .padding(14)
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .background(Button("", action: close).keyboardShortcut("w", modifiers: .command).opacity(0).accessibilityHidden(true))
        .preferredColorScheme(.dark)
    }

    private func column(_ side: ComparisonSide, _ c: Capsule?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Attempt \(side.rawValue)").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                if let c {
                    Image(systemName: StatusStyle(c.status).symbol).foregroundStyle(StatusStyle(c.status).color).accessibilityHidden(true)
                    if c.isScriptedProvider { DemoBadge() }
                    Spacer()
                    Button("Show in Panel") { model.showInPanel(c) }.buttonStyle(PanelButtonStyle())
                        .accessibilityLabel("Show attempt \(side.rawValue) in the panel")
                }
            }
            if let c {
                Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 3) {
                    ForEach(model.comparisonFacts(c), id: \.label) { fact in
                        GridRow {
                            Text(fact.label).foregroundStyle(Theme.textSubdued)
                            Text(fact.value).foregroundStyle(Theme.text).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.system(size: 11.5))
                if c.otherAttemptApplied == true {
                    Label("Can't be applied: the other attempt was, or may have been.", systemImage: "nosign")
                        .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                }
                ChangesView(model: model, capsule: c)
                    .id(c.id)
                    .frame(maxHeight: .infinity)
                    .accessibilityLabel("Changes in attempt \(side.rawValue)")
            } else {
                Text("This attempt is no longer in history.").font(.system(size: 12)).foregroundStyle(Theme.textSubdued)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: c?.id) { if let id = c?.id, model.verifications[id] == nil { await model.loadDetails(id) } }
    }
}
