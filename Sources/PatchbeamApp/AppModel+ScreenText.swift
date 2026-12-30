import AppKit
import PatchbeamCore
@preconcurrency import ScreenCaptureKit

/// "From a Window…" in Intake.
struct ScreenTextState {
    var problem: String?
    /// Set while picking or reading; a result is only used if this still matches.
    var requestID: UUID?
    var isReading = false
    var isBusy: Bool { requestID != nil }
}

extension AppModel {
    /// Only ever called from the menu item. Nothing is captured until the user picks
    /// something in the system picker.
    func readScreenText() {
        guard intake.screenText?.isBusy != true else { return }
        let request = UUID()
        let textBefore = intake.diagnostic
        intake.screenText = ScreenTextState(requestID: request)
        screenTextTask?.cancel()
        // Out of the way of the window being picked, and out of a whole-display picture.
        collapse()
        screenTextTask = Task { [weak self] in
            do {
                let picked = try await ScreenPickerSession().pick()
                guard let self, self.intake.screenText?.requestID == request else { return }
                if self.presentation != .dormant {
                    // Reopened while picking: let the panel close before the picture is taken.
                    self.collapse()
                    try await Task.sleep(for: .milliseconds(450))
                }
                let image = try await captureStill(picked)
                try Task.checkCancellation()
                guard self.intake.screenText?.requestID == request else { return }
                self.intake.screenText?.isReading = true
                self.returnToIntake()
                let draft = try await ScreenTextRecognizer().draft(from: image)
                self.finishScreenText(draft, request: request, textBefore: textBefore)
            } catch {
                // Cancelled here, or the form was replaced: nobody is waiting for this any more.
                guard !Task.isCancelled, let self, self.intake.screenText?.requestID == request else { return }
                self.failScreenText(screenTextProblem(error))
                self.returnToIntake()
            }
        }
    }

    func cancelScreenText() {
        screenTextTask?.cancel()
        screenTextTask = nil
        intake.screenText = nil
    }

    /// Brings Intake back with keyboard focus, unless the user has moved on to the cockpit.
    private func returnToIntake() {
        if presentation != .expanded { open(.intake) }
    }

    private func finishScreenText(_ draft: DiagnosticDraft, request: UUID, textBefore: String) {
        guard !Task.isCancelled, intake.screenText?.requestID == request else { return }
        guard intake.diagnostic == textBefore else {
            failScreenText("The text changed while reading, so it was left alone. Try again to replace it.")
            return
        }
        intake.diagnostic = draft.text
        intake.sourceName = draft.sourceName
        intake.screenText = nil
        announceScreenText("Read \(draft.lineCount) lines. Recognized text can contain mistakes, so check it before starting a repair.")
        if draft.truncated { show("Large text trimmed", "Patchbeam kept the beginning and end (\(draft.byteCount / 1000) KB).", error: false) }
    }

    private func failScreenText(_ message: String) {
        intake.screenText = ScreenTextState(problem: message)
        announceScreenText(message)
    }

    private func announceScreenText(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

private enum ScreenPickerError: Error {
    case cancelled
    case unavailable
}

private func screenTextProblem(_ error: any Error) -> String {
    if let e = error as? PatchbeamError { return [e.message, e.recovery].compactMap { $0 }.joined(separator: " ") }
    switch error {
    case ScreenPickerError.cancelled: return "Cancelled. Nothing was captured."
    case ScreenPickerError.unavailable: return "macOS couldn't open its window picker. You can paste the text instead."
    case let e as SCStreamError where e.code == .userDeclined:
        return "macOS didn't allow the capture. Check System Settings → Privacy & Security → Screen Recording, or paste the text instead."
    default: return "Couldn't read that window. You can paste the text instead."
    }
}

/// The filter the user chose. It isn't marked Sendable, but it is only handed on, never changed.
private struct PickedContent: @unchecked Sendable {
    let filter: SCContentFilter
}

/// One still image of exactly what was picked.
private func captureStill(_ picked: PickedContent) async throws -> CGImage {
    let size = ScreenTextRecognizer.captureSize(points: picked.filter.contentRect.size, scale: CGFloat(picked.filter.pointPixelScale))
    let configuration = SCStreamConfiguration()
    configuration.width = size.width
    configuration.height = size.height
    configuration.showsCursor = false
    configuration.ignoreShadowsSingleWindow = true
    return try await SCScreenshotManager.captureImage(contentFilter: picked.filter, configuration: configuration)
}

/// One trip through the system's content picker. The picker is active only while this waits.
/// Its callbacks don't promise a thread, so each one hops to the main actor.
@MainActor
private final class ScreenPickerSession: NSObject, SCContentSharingPickerObserver {
    private static weak var current: ScreenPickerSession?
    private var continuation: CheckedContinuation<PickedContent, any Error>?

    func pick() async throws -> PickedContent {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(throwing: CancellationError()) }
                self.continuation = continuation
                Self.current = self
                var configuration = SCContentSharingPickerConfiguration()
                configuration.allowedPickerModes = [.singleWindow, .singleDisplay]
                configuration.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap { $0 }
                configuration.allowsChangingSelectedContent = false
                let picker = SCContentSharingPicker.shared
                picker.defaultConfiguration = configuration
                picker.add(self)
                picker.isActive = true
                picker.present()
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<PickedContent, any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        // A newer session may already be using the picker.
        if Self.current === self { picker.isActive = false }
        continuation.resume(with: result)
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        let picked = PickedContent(filter: filter)
        Task { @MainActor in self.finish(.success(picked)) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finish(.failure(ScreenPickerError.cancelled)) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor in self.finish(.failure(ScreenPickerError.unavailable)) }
    }
}
