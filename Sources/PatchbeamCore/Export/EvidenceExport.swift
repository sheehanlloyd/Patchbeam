import Foundation

/// A shareable record of one repair: what changed and what the checks reported. Built from
/// stored data only, and scrubbed before it leaves the app.
public struct EvidenceReport: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public struct Provider: Codable, Sendable, Equatable {
        public var name: String
        public var scriptedDemo: Bool
        public var note: String?
    }

    public struct Check: Codable, Sendable, Equatable {
        public var kind: VerificationRecord.Kind
        public var argv: [String]
        public var result: VerificationRecord.Result
        public var exitCode: Int32?
        public var signal: Int32?
        public var durationSeconds: Double
        public var parsed: ParsedTestSummary?
        public var warnings: [String]
        /// False for the baseline run and for runs against an earlier version of the patch.
        public var ranOnCurrentPatch: Bool
    }

    public var schemaVersion: Int
    public var verified: Bool
    public var verification: String
    public var title: String
    public var repository: String
    public var baseCommit: String?
    public var provider: Provider
    public var status: CapsuleStatus
    public var statusLabel: String
    public var changedFiles: [ChangedFile]
    public var checks: [Check]
    public var warnings: [String]
    public var diff: String
    /// Set for one of two attempts at the same problem.
    public var comparison: String?
}

public enum EvidenceExport {
    public static func isVerified(_ capsule: Capsule, records: [VerificationRecord]) -> Bool {
        guard capsule.status == .reviewReadyVerified || capsule.status == .applied,
              let current = capsule.patch?.fingerprint,
              capsule.verifiedFingerprint == current else { return false }
        return records.contains {
            $0.capsuleID == capsule.id && $0.kind == .patch && $0.patchFingerprint == current
                && $0.result == .passed && $0.exitCode == 0
        }
    }

    /// Every free-text field is scrubbed here, so both formats start from clean values.
    public static func report(capsule: Capsule, records: [VerificationRecord], diff: String,
                              scrubber: ExportScrubber = ExportScrubber()) -> EvidenceReport {
        let clean = scrubber.scrub
        let verified = isVerified(capsule, records: records)
        // A status that claims a pass must not survive without the proof behind it.
        let claimsPass = capsule.status == .reviewReadyVerified
        let checks = records.filter { $0.capsuleID == capsule.id }.map { r in
            var parsed = r.parsed
            parsed?.framework = clean(r.parsed?.framework ?? "")
            return EvidenceReport.Check(
                kind: r.kind, argv: r.argv.map(clean), result: r.result, exitCode: r.exitCode, signal: r.signal,
                durationSeconds: (r.durationSeconds * 1000).rounded() / 1000, parsed: parsed, warnings: r.warnings.map(clean),
                ranOnCurrentPatch: r.kind == .patch && r.patchFingerprint != nil && r.patchFingerprint == capsule.patch?.fingerprint)
        }
        let files = (capsule.patch?.changedFiles ?? []).map { file in
            var copy = file
            copy.path = clean(file.path)
            copy.oldPath = file.oldPath.map(clean)
            return copy
        }
        return EvidenceReport(
            schemaVersion: EvidenceReport.currentSchemaVersion,
            verified: verified,
            verification: verified
                ? "Selected checks passed for this patch. That does not prove the fix is correct or complete."
                : "Not verified. There is no passing check for this patch in its current state.",
            title: clean(capsule.title),
            repository: clean(capsule.repoDisplayName),
            baseCommit: capsule.baseCommit,
            provider: .init(name: clean(capsule.providerDisplayName), scriptedDemo: capsule.isScriptedProvider,
                            note: capsule.isScriptedProvider ? "Scripted demo, no model used." : nil),
            status: capsule.status,
            statusLabel: claimsPass && !verified ? "Not verified" : capsule.statusLabel,
            changedFiles: files,
            checks: checks,
            warnings: capsule.warnings.map(clean),
            diff: clean(diff),
            comparison: capsule.comparisonNote)
    }

    public static func json(capsule: Capsule, records: [VerificationRecord], diff: String,
                            scrubber: ExportScrubber = ExportScrubber()) throws -> Data {
        // Values are scrubbed before encoding: rewriting encoded JSON could break its escapes.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(report(capsule: capsule, records: records, diff: diff, scrubber: scrubber))
    }

    public static func markdown(capsule: Capsule, records: [VerificationRecord], diff: String,
                                scrubber: ExportScrubber = ExportScrubber()) -> String {
        let r = report(capsule: capsule, records: records, diff: diff, scrubber: scrubber)
        // The verdict comes first so nothing from the diagnostic can precede or hide it.
        var lines = [
            "**\(r.verified ? "Selected checks passed" : "Not verified")**",
            "",
            r.verified ? r.verification : String(r.verification.dropFirst("Not verified. ".count)),
            "",
            "# Patchbeam evidence: \(inline(r.title))",
            "",
            "- Repository: \(inline(r.repository))",
            "- Base commit: \(r.baseCommit.map(code) ?? "unknown")",
            "- Provider: \(inline(r.provider.name))\(r.provider.scriptedDemo ? " (scripted demo, no model used)" : "")",
            "- Status: \(r.statusLabel)",
            "",
            "## Changed files",
            "",
        ]
        if let comparison = r.comparison, let at = lines.firstIndex(of: "## Changed files") {
            lines.insert("- Comparison: \(comparison)", at: at - 1)
        }
        if r.changedFiles.isEmpty { lines.append("None.") }
        for f in r.changedFiles {
            let counts = f.isBinary ? "binary" : "+\(f.additions ?? 0) −\(f.deletions ?? 0)"
            let from = f.oldPath.map { "\(code($0)) → " } ?? ""
            lines.append("- \(from)\(code(f.path)) (\(f.kind.rawValue), \(counts))")
        }
        lines += ["", "## Checks", ""]
        if r.checks.isEmpty { lines.append("No check was run.") }
        for c in r.checks {
            let when = c.kind == .baseline ? "Before the change" : c.ranOnCurrentPatch ? "After the change" : "On an earlier version of the patch"
            let exit = c.exitCode.map { "exit \($0)" } ?? c.signal.map { "signal \($0)" } ?? "no exit code"
            lines.append("- \(when): \(code(CommandLineParser.display(c.argv)))")
            lines.append("  - Result: \(c.result.rawValue), \(exit), \(String(format: "%.2f", c.durationSeconds)) s")
            if let parsed = c.parsed { lines.append("  - Parsed: \(inline(parsed.line))") }
            for w in c.warnings { lines.append("  - Warning: \(inline(w))") }
        }
        if !r.warnings.isEmpty {
            lines += ["", "## Warnings", ""]
            lines += r.warnings.map { "- \(inline($0))" }
        }
        lines += ["", "## Diff", "", "Home paths and recognized secrets are replaced, so this diff may not apply as written.", ""]
        if r.diff.isEmpty {
            lines.append("No changes.")
        } else {
            let fence = String(repeating: "`", count: max(3, longestBacktickRun(r.diff) + 1))
            lines += ["\(fence)diff", r.diff.hasSuffix("\n") ? String(r.diff.dropLast()) : r.diff, fence]
        }
        return scrubber.scrub(lines.joined(separator: "\n") + "\n")
    }

    private static func longestBacktickRun(_ s: String) -> Int {
        var longest = 0, run = 0
        for ch in s.unicodeScalars {
            run = ch == "`" ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }

    private static func singleLine(_ s: String) -> String {
        s.components(separatedBy: .newlines).joined(separator: " ")
    }

    /// Untrusted text in prose: one line, with no HTML, links or code spans of its own.
    private static func inline(_ s: String) -> String {
        var out = singleLine(s)
        for ch in ["\\", "`", "[", "]"] { out = out.replacingOccurrences(of: ch, with: "\\" + ch) }
        return out.replacingOccurrences(of: "<", with: "&lt;")
    }

    private static func code(_ s: String) -> String {
        let text = singleLine(s)
        let ticks = String(repeating: "`", count: longestBacktickRun(text) + 1)
        let pad = text.hasPrefix("`") || text.hasSuffix("`") ? " " : ""
        return ticks + pad + text + pad + ticks
    }
}
