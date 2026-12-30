import Foundation

/// Who may run. Claiming is a plain mutation, so inside the orchestrator actor the check and
/// the claim are one step. This is the only place that rule lives.
struct RunTurns {
    private(set) var held: Set<UUID> = []

    /// `live` are the repairs whose status says something may be running. Today any one of
    /// them, or any held turn, keeps everything else out.
    func admits(_ id: UUID, live: Set<UUID>) -> Bool {
        held.isEmpty && live.isEmpty
    }

    mutating func claim(_ id: UUID, live: Set<UUID>) -> Bool {
        guard admits(id, live: live) else { return false }
        held.insert(id)
        return true
    }

    mutating func release(_ id: UUID) { held.remove(id) }
}

/// What the UI needs to know about the line of waiting repairs.
public struct QueueState: Sendable, Equatable {
    public static let capacity = 20

    /// In the order they will start. The one currently being started isn't listed.
    public var waiting: [UUID] = []
    public var isPaused = false
    public var pauseReason: String?
    /// Something has the turn, so a new repair would have to wait.
    public var isBusy = false

    /// Whether a new repair joins the line instead of starting.
    public var wouldQueue: Bool { isBusy || !waiting.isEmpty }

    public init() {}
}

public enum Submission: Sendable, Equatable {
    case started
    /// 1 is next.
    case waiting(position: Int)
}
