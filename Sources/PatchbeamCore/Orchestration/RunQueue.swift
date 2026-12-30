import Foundation

/// Who may run. Claiming is a plain mutation, so inside the orchestrator actor the check and
/// the claim are one step. This is the only place that rule lives.
struct RunTurns {
    private(set) var held: Set<UUID> = []

    /// `live` are the repairs whose status says something may be running; `pair` names the comparison
    /// a repair belongs to. One repair runs at a time. The only two that may ever be active together
    /// are the two attempts of one comparison, so never two unrelated ones and never three.
    func admits(_ ids: [UUID], live: Set<UUID>, pair: (UUID) -> UUID?) -> Bool {
        let occupied = held.union(live)
        guard !ids.isEmpty, Set(ids).count == ids.count, occupied.isDisjoint(with: ids) else { return false }
        let all = Array(occupied.union(ids))
        if all.count == 1 { return true }
        guard all.count == 2, let first = pair(all[0]) else { return false }
        return pair(all[1]) == first
    }

    /// All of `ids` or none of them.
    mutating func claim(_ ids: [UUID], live: Set<UUID>, pair: (UUID) -> UUID?) -> Bool {
        guard admits(ids, live: live, pair: pair) else { return false }
        held.formUnion(ids)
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
