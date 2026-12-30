import AppKit
import OSLog
import PatchbeamCore

/// The app side of the `patchbeam` terminal tool. It can fill the intake, open the panel and list
/// repairs, and nothing else.
extension AppModel {
    /// Nil if the socket can't be set up; the app carries on without the terminal tool.
    /// - Parameter isHidden: whether the user hid the panel from the menu. A terminal command never
    ///   brings it back, since it may be hidden for a shared screen.
    func startTerminalHelper(isHidden: @escaping @MainActor @Sendable () -> Bool) -> IPCServer? {
        do {
            let server = IPCServer(location: try IPCLocation.resolve(paths)) { [weak self] request in
                await self?.handleHelper(request, isHidden: isHidden) ?? .failed(.unavailable, "Patchbeam is quitting.")
            }
            try server.start()
            return server
        } catch {
            Logger(subsystem: "app.patchbeam.Patchbeam", category: "ipc").error("Terminal helper unavailable: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    private func handleHelper(_ request: IPCRequest, isHidden: @MainActor () -> Bool) async -> IPCResponse {
        switch request {
        case .status:
            let repairs = capsules.filter { $0.status != .discarded }.prefix(IPCProtocol.maxRepairs)
            return .success(repairs: repairs.map { IPCRepair(title: $0.title + ($0.attemptName.map { " (\($0.lowercased()))" } ?? ""), status: $0.statusLabel, repo: $0.repoDisplayName) })
        case .open:
            guard !isHidden() else {
                return .failed(.unavailable, "The panel is hidden. Turn off Hide Notch Panel in the menu bar item first.")
            }
            if presentation != .expanded && presentation != .intake {
                if capsules.isEmpty { beginIntake() } else { open(.expanded) }
            }
            return .success()
        case .capture(let text, let repo, let replace):
            return await capture(text, repo: repo, replace: replace, isHidden: isHidden)
        }
    }

    /// Fills the editable box and opens the intake. Never starts a repair or approves a check.
    private func capture(_ text: String, repo: String?, replace: Bool, isHidden: @MainActor () -> Bool) async -> IPCResponse {
        guard let o = orchestrator else { return .failed(.unavailable, startupError ?? "Patchbeam is still starting.") }
        let draft: DiagnosticDraft
        do { draft = try DiagnosticIntake.fromText(text, sourceName: "Terminal") } catch {
            return .failed(.emptyText, "There's no text to capture.")
        }
        // Text the demo put there isn't the user's own.
        func holdsUserText() -> Bool {
            let current = intake.diagnostic
            if current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || current == draft.text { return false }
            return !(intake.isDemo && current == FixtureLibrary.sampleTraceback)
        }
        let kept = "The intake already has text, so it was left alone. Run again with --replace to overwrite it."
        guard !isBusy else { return .failed(.busy, "Patchbeam is starting a repair. Try again in a moment.") }
        guard replace || !holdsUserText() else { return .failed(.textPresent, kept) }

        // Keeps Start Repair off while the repository and the text could disagree.
        isBusy = true
        defer { isBusy = false }
        var url: URL?
        if let repo {
            let folder = URL(fileURLWithPath: repo, isDirectory: true)
            do { _ = try await o.inspect(folder) } catch {
                return .failed(.badRepository, (error as? PatchbeamError)?.message ?? "Couldn't use that repository.")
            }
            url = folder
        }
        // Don't attach the user's log to the demo's repository, agent and check.
        if intake.isDemo {
            intake = IntakeState()
            if providers[ClaudeCodeAdapter.id]?.isReady == true { intake.providerID = ClaudeCodeAdapter.id }
        }
        if let url { await chooseRepository(url) }
        // The user may have typed while the repository was being read.
        guard replace || !holdsUserText() else { return .failed(.textPresent, kept) }
        intake.diagnostic = draft.text
        intake.compare = false
        intake.sourceName = draft.sourceName
        let chosen = intake.repo.map { "Repository: \($0.displayName)." } ?? "No repository selected."
        guard !isHidden() else {
            return .success("Sent to the Patchbeam intake, but the panel is hidden, so it stays hidden. \(chosen) Nothing has started.")
        }
        open(.intake)
        return .success("Sent to the Patchbeam intake. \(chosen) Nothing has started.")
    }
}
