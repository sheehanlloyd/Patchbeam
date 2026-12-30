import Foundation
import PatchbeamCore

/// The app side of comparing two attempts. It only reflects what the orchestrator allows; it never
/// picks or ranks one.
extension AppModel {
    /// The attempt on one side, if its record is still around.
    func attempt(_ side: ComparisonSide, of comparisonID: UUID) -> Capsule? {
        capsules.first { $0.comparisonID == comparisonID && $0.comparisonSide == side }
    }

    func showComparison(_ comparisonID: UUID) {
        // The panel floats above ordinary windows, so it gets out of the way.
        collapse()
        AppDelegate.shared?.showComparison(comparisonID)
    }

    func showInPanel(_ c: Capsule) {
        select(c.id)
        open(.expanded)
    }

    /// Facts for one attempt, in the same order for both sides.
    func comparisonFacts(_ c: Capsule) -> [(label: String, value: String)] {
        let records = verifications[c.id] ?? []
        let check = records.last { $0.kind == .patch }
        let proven = EvidenceExport.isVerified(c, records: records)
        var result = "No check configured"
        if c.recipe != nil { result = "Not run" }
        if let check {
            let exit = check.exitCode.map { "exit \($0)" } ?? check.signal.map { "signal \($0)" } ?? "no exit code"
            result = "\(check.headline) · \(exit) · \(String(format: "%.1f", check.durationSeconds)) s"
        }
        return [
            ("Status", c.statusLabel),
            ("Check", result),
            ("Passed on this exact patch", proven ? "Yes" : "No — not verified"),
            ("Changes", c.patch?.statsLine ?? "None yet"),
            ("Agent", c.isScriptedProvider ? "\(c.providerDisplayName) — demo" : c.providerDisplayName),
        ]
    }
}
