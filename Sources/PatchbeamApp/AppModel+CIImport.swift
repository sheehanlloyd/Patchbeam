import AppKit
import PatchbeamCore

/// The inline "From CI…" field in Intake.
struct CIImportState {
    var link = ""
    var problem: String?
    /// Set while a fetch is running; a result is only used if this still matches.
    var requestID: UUID?
    var isFetching: Bool { requestID != nil }
}

extension AppModel {
    func openCIImport() {
        intake.ciImport = CIImportState()
    }

    func cancelCIImport() {
        ciImportTask?.cancel()
        ciImportTask = nil
        intake.ciImport = nil
    }

    /// Only ever called from the Fetch button or Return in the link field.
    func fetchCILog() {
        guard let state = intake.ciImport, !state.isFetching, !state.link.isEmpty else { return }
        let link: CIRunLink
        do {
            link = try CIRunLink.parse(state.link)
        } catch {
            failCIImport(error)
            return
        }
        let request = UUID()
        let textBefore = intake.diagnostic
        intake.ciImport?.problem = nil
        intake.ciImport?.requestID = request
        ciImportTask?.cancel()
        ciImportTask = Task { [weak self] in
            do {
                let draft = try await CILogFetcher().fetch(link)
                self?.finishCIImport(draft, request: request, textBefore: textBefore)
            } catch {
                // Cancelled, or the form was replaced: nobody is waiting for this any more.
                guard !Task.isCancelled, self?.intake.ciImport?.requestID == request else { return }
                self?.failCIImport(error)
            }
        }
    }

    private func finishCIImport(_ draft: DiagnosticDraft, request: UUID, textBefore: String) {
        guard !Task.isCancelled, intake.ciImport?.requestID == request else { return }
        guard intake.diagnostic == textBefore else {
            failCIImport(message: "The text changed while fetching, so it was left alone. Press Fetch again to replace it.")
            return
        }
        intake.diagnostic = draft.text
        intake.sourceName = draft.sourceName
        intake.ciImport = nil
        announceCIImport("Fetched \(draft.lineCount) lines. Review them before starting a repair.")
        if draft.truncated { show("Large log trimmed", "Patchbeam kept the beginning and end (\(draft.byteCount / 1000) KB).", error: false) }
    }

    private func failCIImport(_ error: any Error) {
        if let e = error as? PatchbeamError {
            failCIImport(message: [e.message, e.recovery].compactMap { $0 }.joined(separator: " "))
        } else {
            failCIImport(message: "Couldn't fetch that log. You can paste it instead.")
        }
    }

    private func failCIImport(message: String) {
        intake.ciImport?.requestID = nil
        intake.ciImport?.problem = message
        announceCIImport(message)
    }

    private func announceCIImport(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
