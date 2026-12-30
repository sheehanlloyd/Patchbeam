import PatchbeamCore

/// The app side of the repair queue. The orchestrator decides what runs; this reflects it.
extension AppModel {
    var waitingCapsules: [Capsule] {
        queue.waiting.compactMap { id in capsules.first { $0.id == id && $0.isWaiting } }
    }

    /// The repair that needs you: one waiting for approval, else a finished one you haven't looked at.
    var attentionCapsule: Capsule? {
        capsules.first { $0.status == .awaitingApproval }
            ?? capsules.first { needsReview.contains($0.id) && $0.status.isReviewReady }
    }

    /// A finished repair stops asking for attention once it's on screen.
    func markSeen() {
        guard presentation == .expanded, let id = selected?.id else { return }
        needsReview.remove(id)
    }

    /// Opens the cockpit, on the repair that needs you if there is one.
    func openRepairs() {
        if let id = attentionCapsule?.id { select(id) }
        open(.expanded)
    }

    /// Shows a repair that was just submitted. One that has to wait doesn't take over the selection.
    func show(_ c: Capsule, _ outcome: Submission) {
        if !capsules.contains(where: { $0.id == c.id }) { capsules.insert(c, at: 0) }
        switch outcome {
        case .started:
            selectedID = c.id
            tab = .activity
        case .waiting(let position):
            if selectedID == nil { selectedID = activeCapsule?.id }
            show("Added to the queue", "Number \(position) in line: \(c.title)", error: false)
        }
    }

    func pauseQueue() { perform { await $0.pauseQueue() } }
    func resumeQueue() { perform { await $0.resumeQueue() } }
    func moveWaiting(_ c: Capsule, by offset: Int) { perform { try await $0.moveWaiting(c.id, by: offset) } }
    func removeWaiting(_ c: Capsule) { perform { try await $0.removeWaiting(c.id) } }
}
