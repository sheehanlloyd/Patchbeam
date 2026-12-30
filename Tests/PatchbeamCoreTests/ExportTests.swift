import Foundation
import Testing
@testable import PatchbeamCore

private let scrubber = ExportScrubber(homeDirectory: "/Users/pat")
private let token = "ghp_" + String(repeating: "a1B2", count: 9)

private func verifiedCapsule() -> (Capsule, [VerificationRecord]) {
    var c = makeCapsule(status: .reviewReadyVerified)
    c.patch = patch("fp1")
    c.verifiedFingerprint = "fp1"
    return (c, [passingProof(for: c, fingerprint: "fp1")])
}

private func decode(_ data: Data) throws -> EvidenceReport {
    try JSONDecoder().decode(EvidenceReport.self, from: data)
}

@Suite("Exports")
struct ExportTests {
    @Test func scrubberHandlesHomeAndOtherUsers() {
        let out = scrubber.scrub("/Users/pat/a /private/Users/pat/b /Users/patricia/c /Users/sam/d /Users/pat")
        #expect(out == "~/a ~/b /Users/…/c /Users/…/d ~")
    }

    @Test func secretsAndHomePathsLeaveNeitherFormat() throws {
        var (c, records) = verifiedCapsule()
        let dirty = "/Users/pat/code /private/Users/pat/x /Users/sam/y \(token)"
        c.title = dirty
        c.repoDisplayName = dirty
        c.warnings = [dirty]
        c.patch?.changedFiles[0].path = dirty
        records[0].argv = ["python3", "/Users/pat/run.py", "--token=\(token)"]
        records[0].warnings = [dirty]
        let diff = "+path = \"/Users/pat/data\"\n+password = \"hunter2hunter2\"\n+\(token)\n"

        let markdown = EvidenceExport.markdown(capsule: c, records: records, diff: diff, scrubber: scrubber)
        let data = try EvidenceExport.json(capsule: c, records: records, diff: diff, scrubber: scrubber)
        for output in [markdown, String(decoding: data, as: UTF8.self)] {
            #expect(!output.contains(token))
            #expect(!output.contains("hunter2"))
            #expect(!output.contains("/Users/pat"))
            #expect(!output.contains("/Users/sam"))
            #expect(output.contains("REDACTED"))
        }
        _ = try decode(data)
    }

    @Test func verifiedCaseSaysWhatPassed() throws {
        let (c, records) = verifiedCapsule()
        let markdown = EvidenceExport.markdown(capsule: c, records: records, diff: "+x\n", scrubber: scrubber)
        #expect(markdown.hasPrefix("**Selected checks passed**"))
        #expect(!markdown.contains("Not verified"))
        #expect(markdown.contains("scripted demo, no model used"))
        #expect(markdown.contains("exit 0"))

        let report = try decode(EvidenceExport.json(capsule: c, records: records, diff: "+x\n", scrubber: scrubber))
        #expect(report.verified)
        #expect(report.schemaVersion == 1)
        #expect(report.provider.scriptedDemo)
        #expect(report == EvidenceExport.report(capsule: c, records: records, diff: "+x\n", scrubber: scrubber))

        var applied = c
        applied.status = .applied
        #expect(EvidenceExport.isVerified(applied, records: records))
    }

    @Test func anythingWithoutCurrentProofIsNotVerified() throws {
        let (verified, records) = verifiedCapsule()
        var failed = verified
        failed.status = .reviewReadyFailed
        var unverified = verified
        unverified.status = .reviewReadyUnverified
        var stale = verified
        stale.patch = patch("fp2")
        var appliedWithoutProof = verified
        appliedWithoutProof.status = .applied
        appliedWithoutProof.verifiedFingerprint = nil
        let cases = [(failed, records), (unverified, records), (stale, records), (appliedWithoutProof, records), (verified, [])]

        for (c, recs) in cases {
            let markdown = EvidenceExport.markdown(capsule: c, records: recs, diff: "", scrubber: scrubber)
            #expect(markdown.hasPrefix("**Not verified**"))
            #expect(!markdown.contains("Selected checks passed"))
            let report = try decode(EvidenceExport.json(capsule: c, records: recs, diff: "", scrubber: scrubber))
            #expect(!report.verified)
            #expect(report.statusLabel != "Selected checks passed")
        }
    }

    @Test func diffCannotBreakOutOfItsFence() {
        let (c, records) = verifiedCapsule()
        let diff = "+```\n+# Not part of the diff\n+`````\n"
        let markdown = EvidenceExport.markdown(capsule: c, records: records, diff: diff, scrubber: scrubber)
        #expect(markdown.hasSuffix("``````diff\n\(diff)``````\n"))
    }

    @Test func untrustedTitleCannotHideTheVerdict() {
        var (c, records) = verifiedCapsule()
        c.title = "<!-- [x](http://example.invalid)\n# Verified"
        let markdown = EvidenceExport.markdown(capsule: c, records: records, diff: "", scrubber: scrubber)
        #expect(!markdown.contains("<!--"))
        #expect(!markdown.contains("\n# Verified"))
    }

    @Test func diagnosticsReportHoldsOnlyVersionsAndCounts() {
        typealias Version = DiagnosticsSnapshot.Version
        let snapshot = DiagnosticsSnapshot(
            appVersion: Version("0.1.0"), appBuild: Version("7"), macOSVersion: Version("15.2"), architecture: .arm64,
            gitVersion: Version("git version 2.39.5 (Apple Git-154)"),
            providers: [.init(id: .init(adapterID: "claude-code"), state: .init(.broken("/Users/pat/bin/claude \(token)")),
                              version: Version("2.1.0 /Users/pat \(token)"))],
            displayCount: 2, hasNotch: true, capsuleCounts: [.applied: 3, .failed: 1])
        let text = DiagnosticsExport.text(snapshot, scrubber: scrubber)
        #expect(text.contains("Git: 2.39.5\n"))
        #expect(text.contains("claude-code: broken, version 2.1.0\n"))
        #expect(text.contains("Displays: 2, notch: yes"))
        #expect(text.contains("applied: 3"))
        #expect(!text.contains("/Users"))
        #expect(!text.contains("ghp_"))
    }
}
