import Foundation

/// Notices when a running agent has gone quiet (PRD §23). This is information only: a quiet agent
/// may still be thinking, so nothing is stopped and the repair's state doesn't change.
public enum QuietAgent {
    public static let threshold: TimeInterval = 180

    /// Whole minutes since the last sign of life, or nil when there's nothing to report.
    /// Only `running` counts: checks have their own timeout, and an approval is waiting on the user.
    public static func minutes(status: CapsuleStatus, lastEventAt: Date?, now: Date = Date()) -> Int? {
        guard status == .running, let lastEventAt else { return nil }
        let quiet = now.timeIntervalSince(lastEventAt)
        return quiet >= threshold ? Int(quiet / 60) : nil
    }

    public static func message(minutes: Int) -> String {
        "No agent update for \(minutes) minutes. It may still be working. You can wait, check Activity, or stop it."
    }
}
