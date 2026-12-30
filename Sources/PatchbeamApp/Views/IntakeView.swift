import PatchbeamCore
import SwiftUI

struct IntakeView: View {
    @Bindable var model: AppModel
    @FocusState private var diagnosticFocused: Bool
    @FocusState private var ciLinkFocused: Bool

    private var draft: DiagnosticDraft? { model.intake.draft }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                PatchbeamGlyph(size: 15)
                Text("What broke?").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                if model.intake.isDemo || model.intake.providerID == DemoAgentAdapter.id { DemoBadge() }
                Spacer()
                if !model.capsules.isEmpty {
                    Button { model.presentation = .expanded } label: { Image(systemName: "rectangle.stack") }
                        .buttonStyle(PanelButtonStyle(kind: .quiet)).help("Back to repairs").accessibilityLabel("Back to repairs")
                }
                Button { model.collapse() } label: { Image(systemName: "xmark") }
                    .buttonStyle(PanelButtonStyle(kind: .quiet)).accessibilityLabel("Close")
            }
            diagnosticEditor
            repositoryRow
            providerRow
            checkRow
            DisclosureGroup(isExpanded: $model.intake.showAdvanced) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Optional note for the agent (e.g. “don't change the public API”)", text: $model.intake.goal)
                        .textFieldStyle(.roundedBorder).font(.system(size: 11.5))
                    Toggle("Run the check on the untouched base first (red-before proof)", isOn: $model.intake.runBaseline)
                        .font(.system(size: 11.5)).toggleStyle(.checkbox)
                    Toggle("Compare two attempts", isOn: $model.intake.compare)
                        .font(.system(size: 11.5)).toggleStyle(.checkbox)
                        .accessibilityHint(compareCost)
                    Text(compareCost).font(.system(size: 10.5)).foregroundStyle(model.intake.compare ? Theme.warning : Theme.textSubdued)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
            } label: {
                Text("Advanced").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
            disclosure
            HStack {
                if model.capsules.isEmpty && !model.intake.isDemo {
                    Button("Try the Demo") { Task { await model.prepareDemo() } }.buttonStyle(PanelButtonStyle(kind: .quiet))
                }
                Spacer()
                Button {
                    Task { await model.startRepair() }
                } label: {
                    if model.queue.wouldQueue {
                        Label(model.isBusy ? "Adding…" : "Add to Queue", systemImage: "text.badge.plus")
                    } else {
                        Label(model.isBusy ? "Starting…" : model.intake.compare ? "Start Two Attempts" : "Start Repair", systemImage: "play.fill")
                    }
                }
                .buttonStyle(PanelButtonStyle(kind: .primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canStart)
                .opacity(model.canStart ? 1 : 0.45)
                .accessibilityLabel(model.intake.compare ? (model.queue.wouldQueue ? "Add two attempts to the queue" : "Start two attempts in separate worktrees") : model.queue.wouldQueue ? "Add repair to the queue" : "Start repair in a separate worktree")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { MessageBanner(model: model).padding(.bottom, 50) }
        .onAppear { diagnosticFocused = model.intake.diagnostic.isEmpty }
        .onChange(of: model.intake.screenText?.isReading) { was, _ in
            if was == true { diagnosticFocused = true }
        }
    }

    private var diagnosticEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.intake.diagnostic)
                    .font(Theme.mono(11))
                    .scrollContentBackground(.hidden)
                    .focused($diagnosticFocused)
                    .padding(6)
                    .accessibilityLabel("Diagnostic text")
                if model.intake.diagnostic.isEmpty {
                    Text("Paste a stack trace or failing test output, or drop a .log file…")
                        .font(Theme.mono(11)).foregroundStyle(Theme.textSubdued).padding(.horizontal, 11).padding(.vertical, 6)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: editorHeight)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.background))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(diagnosticFocused ? Theme.accent.opacity(0.6) : Theme.separator, lineWidth: 0.75))
            if readFromScreen {
                Label("Read from a picture, so it can contain mistakes. Check it before starting.", systemImage: "text.viewfinder")
                    .font(.system(size: 11)).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem = model.intake.screenText?.problem {
                HStack(alignment: .top, spacing: 6) {
                    Label(problem, systemImage: "xmark.octagon")
                        .font(.system(size: 11)).foregroundStyle(Theme.failed)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .help(problem).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button { model.cancelScreenText() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(Theme.textSecondary).accessibilityLabel("Dismiss message")
                }
            }
            if let ci = model.intake.ciImport {
                ciImportRow(ci)
            } else if let screen = model.intake.screenText, screen.isBusy {
                screenTextRow(screen)
            } else {
                HStack(spacing: 8) {
                    Button("Paste") { model.pasteFromClipboard() }.buttonStyle(PanelButtonStyle(kind: .quiet)).keyboardShortcut("v", modifiers: [.command, .shift])
                    Button("Choose Log…") { model.pickLogFile() }.buttonStyle(PanelButtonStyle(kind: .quiet))
                    // The less common sources share a menu so the row still fits the secret button.
                    Menu("From…") {
                        Button("CI Run Link…") {
                            model.cancelScreenText()
                            model.openCIImport()
                        }
                        Button("A Window or Screen…") { model.readScreenText() }
                    }
                    .menuStyle(.button).buttonStyle(PanelButtonStyle(kind: .quiet)).fixedSize()
                    .help("Fetch a GitHub Actions log, or read the text in a window you pick")
                    .accessibilityLabel("Import from a CI run link or from a window")
                    Spacer()
                    if let d = draft { sizeLabel(d) }
                }
                .font(.system(size: 11))
                // On its own line: beside the other buttons it runs past the panel's edge.
                if let d = draft { redactButton(d).font(.system(size: 11)) }
            }
        }
    }

    /// Gives up some height to the rows that come and go, so the panel doesn't overflow.
    private var editorHeight: CGFloat {
        var height: CGFloat = 118
        if model.intake.showAdvanced { height -= 46 }
        if readFromScreen { height -= 20 }
        if model.intake.screenText?.problem != nil { height -= 34 }
        if model.intake.ciImport?.problem != nil { height -= 40 }
        if !(draft?.findings.isEmpty ?? true) { height -= 30 }
        return max(height, 36)
    }

    private var readFromScreen: Bool {
        model.intake.sourceName == ScreenTextRecognizer.sourceName && !model.intake.diagnostic.isEmpty
    }

    private func screenTextRow(_ screen: ScreenTextState) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(screen.isReading ? "Reading text on this Mac…" : "Pick a window or screen…")
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button("Cancel") { model.cancelScreenText() }.buttonStyle(PanelButtonStyle(kind: .quiet))
            }
            // Start Repair still works meanwhile, so the warning has to stay visible.
            if let d = draft { redactButton(d) }
        }
        .font(.system(size: 11))
    }

    private func sizeLabel(_ d: DiagnosticDraft) -> some View {
        Text("\(d.lineCount) lines · \(ByteCountFormatter.string(fromByteCount: Int64(d.byteCount), countStyle: .file))\(d.truncated ? " · trimmed" : "")")
            .font(Theme.mono(10.5)).foregroundStyle(Theme.textSubdued).lineLimit(1).fixedSize()
    }

    @ViewBuilder private func redactButton(_ d: DiagnosticDraft) -> some View {
        if !d.findings.isEmpty {
            Button {
                model.redactDiagnostic()
            } label: {
                Label("\(d.findings.count) possible secret\(d.findings.count == 1 ? "" : "s") — Redact", systemImage: "eye.slash")
                    .lineLimit(1).fixedSize()
            }
            .buttonStyle(PanelButtonStyle(kind: .destructive))
            .help("Local pattern match: \(Set(d.findings).sorted().joined(separator: ", ")). The scanner can miss things.")
        }
    }

    private func ciImportRow(_ ci: CIImportState) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                TextField("GitHub Actions run or job link", text: Binding(
                    get: { model.intake.ciImport?.link ?? "" },
                    set: { model.intake.ciImport?.link = $0 }))
                    .textFieldStyle(.roundedBorder).font(Theme.mono(11))
                    .focused($ciLinkFocused)
                    .disabled(ci.isFetching)
                    .onSubmit { model.fetchCILog() }
                    .accessibilityLabel("GitHub Actions run or job link")
                if ci.isFetching {
                    ProgressView().controlSize(.small).accessibilityLabel("Fetching log")
                } else {
                    Button("Fetch") { model.fetchCILog() }.buttonStyle(PanelButtonStyle())
                        .disabled(ci.link.trimmingCharacters(in: .whitespaces).isEmpty)
                        .help("Runs `gh` to read the failed log. Nothing is fetched before you press this.")
                }
                Button("Cancel") { model.cancelCIImport() }.buttonStyle(PanelButtonStyle(kind: .quiet))
            }
            .font(.system(size: 11))
            if let problem = ci.problem {
                Label(problem, systemImage: "xmark.octagon")
                    .font(.system(size: 11)).foregroundStyle(Theme.failed)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .help(problem).textSelection(.enabled)
            }
            // Start Repair still works while this is open, so the warning has to stay visible.
            if let d = draft { redactButton(d).font(.system(size: 11)) }
        }
        .onAppear { ciLinkFocused = true }
        .onExitCommand { model.cancelCIImport() }
    }

    private var repositoryRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Repository").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(width: 74, alignment: .leading)
                Button {
                    model.pickRepository()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder")
                        Text(model.intake.repo?.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "Choose repository…")
                            .lineLimit(1).truncationMode(.head)
                    }
                    .font(.system(size: 11.5))
                }
                .buttonStyle(PanelButtonStyle())
                .help(model.intake.repo?.root.path ?? "Patchbeam only uses folders you choose")
                .accessibilityLabel("Repository: \(model.intake.repo?.displayName ?? "none chosen"). Choose repository")
                if !model.recentProjects.isEmpty {
                    Menu {
                        ForEach(model.recentProjects) { p in
                            Button(p.displayName) { Task { await model.chooseRepository(URL(fileURLWithPath: p.canonicalRoot), recipe: p.recipe) } }
                        }
                    } label: { Image(systemName: "clock") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Recent repositories")
                }
                Spacer(minLength: 0)
                if let repo = model.intake.repo, repo.head != nil {
                    Chip(text: "\(repo.branch ?? "detached") @ \(repo.shortHead)", symbol: "arrow.triangle.branch", mono: true)
                }
            }
            if let err = model.intake.repoError {
                Label(err, systemImage: "xmark.octagon").font(.system(size: 11)).foregroundStyle(Theme.failed).padding(.leading, 80)
            } else if let repo = model.intake.repo, repo.isDirty {
                Label("Your uncommitted edits (\(repo.dirtyPaths.count) file\(repo.dirtyPaths.count == 1 ? "" : "s")) are not in this repair worktree. It starts from \(repo.shortHead).",
                      systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(Theme.warning).padding(.leading, 80)
            }
        }
    }

    private var providerRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Agent").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(width: 74, alignment: .leading)
                Picker("Agent", selection: $model.intake.providerID) {
                    ForEach(model.descriptors, id: \.id) { d in
                        Text(d.isScripted ? "DemoAgent (no model)" : d.displayName).tag(d.id)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                Spacer()
                Button { Task { await model.refreshProviders() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(PanelButtonStyle(kind: .quiet)).help("Re-check provider").accessibilityLabel("Re-check provider")
            }
            if let p = model.providers[model.intake.providerID] {
                HStack(spacing: 5) {
                    Image(systemName: p.isReady ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle(p.isReady ? Theme.ready : Theme.warning)
                    Text(p.message + (p.setupHint.map { " " + $0 } ?? "")).foregroundStyle(p.isReady ? Theme.textSecondary : Theme.warning).textSelection(.enabled)
                }
                .font(.system(size: 11)).padding(.leading, 80)
            }
        }
    }

    private var checkRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Check").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(width: 74, alignment: .leading)
                TextField("e.g. python3 -m unittest -v", text: $model.intake.checkCommand)
                    .textFieldStyle(.roundedBorder).font(Theme.mono(11.5))
                    .onChange(of: model.intake.checkCommand) { _, new in
                        if new != model.intake.approvedCommand { model.intake.checkApproved = false }
                    }
                    .accessibilityLabel("Verification command")
            }
            switch model.intake.parsedCheck {
            case .failure(let e):
                Label(e.message, systemImage: "xmark.octagon").font(.system(size: 11)).foregroundStyle(Theme.failed).padding(.leading, 80)
            case .success(let argv) where argv.isEmpty:
                Label("Not verified — no check configured. You can still review the patch.", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(Theme.warning).padding(.leading, 80)
            case .success(let argv):
                Toggle(isOn: $model.intake.checkApproved) {
                    Text("Approve running \(Text(argv.joined(separator: " ")).font(Theme.mono(11))) in the worktree (no shell; it runs your repo's code)")
                        .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                }
                .toggleStyle(.checkbox).padding(.leading, 80)
                .accessibilityLabel("Approve verification command")
            }
        }
    }

    /// Said before starting, because a second attempt isn't free.
    private var compareCost: String {
        if model.intake.providerID == DemoAgentAdapter.id {
            return "Runs the scripted demo twice from the same commit. No model is used, so both are likely to match."
        }
        let budget = UserDefaults.standard.object(forKey: "budgetUSD") as? Double ?? 1.0
        return "Uses two agent runs from the same commit. The \(budget.formatted(.currency(code: "USD"))) budget applies to each attempt, so up to twice that."
    }

    private var disclosure: some View {
        let provider = model.descriptors.first { $0.id == model.intake.providerID }
        let text = provider?.isScripted == true
            ? "Fix in a separate worktree with the scripted DemoAgent: no model is contacted and nothing leaves this Mac."
            : "Fix in a separate worktree. \(provider?.displayName ?? "The agent") receives the text above and can read and edit files in that worktree under its own account and policy. A worktree isn't a sandbox. Nothing touches your branch until you click Apply."
        let twice = model.intake.compare ? "Two attempts, so two runs. " : ""
        return Label(twice + text, systemImage: "shield.lefthalf.filled")
            .font(.system(size: 10.5)).foregroundStyle(Theme.textSubdued)
            .fixedSize(horizontal: false, vertical: true)
    }
}
