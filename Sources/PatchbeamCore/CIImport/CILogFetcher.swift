import Foundation

/// Fetches the failed log of a GitHub Actions run with the user's own `gh`. Patchbeam makes
/// no request itself and never reads a token; it only runs `gh` with a fixed argv.
public struct CILogFetcher: Sendable {
    public typealias Run = @Sendable (ProcessSpec) async throws -> ProcessResult

    /// `gh` output past this is refused: only the start would be kept, and failures are at the end.
    public static let outputLimitBytes = DiagnosticIntake.maxFileBytes

    private let locate: @Sendable () -> URL?
    private let run: Run

    public init(
        locate: @escaping @Sendable () -> URL? = { ExecutableLocator.find("gh") },
        run: @escaping Run = { try await ProcessRunner().run($0) }
    ) {
        self.locate = locate
        self.run = run
    }

    public static func arguments(for link: CIRunLink) -> [String] {
        var args = ["run", "view", String(link.runID), "--repo", link.repository, "--log-failed"]
        if let job = link.jobID { args += ["--job", String(job)] }
        if let attempt = link.attempt { args += ["--attempt", String(attempt)] }
        return args
    }

    public static func environment(source: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        // GH_HOST keeps `owner/repo` on github.com for people who also use another host.
        var extra = ["GH_HOST": "github.com", "GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1"]
        // Where `gh` keeps its sign-in, if moved. Token variables are deliberately not forwarded.
        for key in ["GH_CONFIG_DIR", "XDG_CONFIG_HOME"] { extra[key] = source[key] }
        return MinimalEnvironment.make(extra: extra, source: source)
    }

    public func fetch(_ link: CIRunLink) async throws -> DiagnosticDraft {
        guard let gh = locate() else {
            throw PatchbeamError(.ciToolMissing, "The GitHub CLI (gh) isn't installed.",
                                 recovery: "Install it from cli.github.com, run `gh auth login`, then try again. Or paste the log.")
        }

        let auth = try await call(gh, ["auth", "status", "--hostname", "github.com", "--active"], timeout: .seconds(20), limit: 64 * 1024)
        // An older gh without `--active` falls through; `run view` reports sign-in problems too.
        if !auth.succeeded, !auth.stderrString.contains("unknown flag") {
            let said = auth.stderrString + auth.stdoutString
            if Self.isNetworkFailure(said) { throw Self.unreachable(said) }
            throw Self.notSignedIn
        }

        let result = try await call(gh, Self.arguments(for: link), timeout: .seconds(120), limit: Self.outputLimitBytes)
        guard result.succeeded else { throw Self.failure(result) }
        guard !result.stdoutTruncated else {
            throw PatchbeamError(.diagnosticTooLarge, "That failed log is over \(Self.outputLimitBytes / 1_000_000) MB.",
                                 recovery: "Link to a single job, or paste just the failing section.")
        }
        let text = Self.tidy(result.stdoutString)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PatchbeamError(.ciNothingFailed, "GitHub has no failed step to show for that link.",
                                 recovery: "It may have passed, or been cancelled or skipped. Link to a failed job.")
        }
        let source = "GitHub Actions · \(link.repository) " + (link.jobID.map { "job \($0)" } ?? "run \(link.runID)")
        return try DiagnosticIntake.fromText(text, sourceName: source)
    }

    private func call(_ gh: URL, _ arguments: [String], timeout: Duration, limit: Int) async throws -> ProcessResult {
        try Task.checkCancellation()
        let spec = ProcessSpec(executable: gh, arguments: arguments,
                               workingDirectory: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
                               environment: Self.environment(), timeout: timeout, outputLimitBytes: limit)
        let result: ProcessResult
        do {
            result = try await run(spec)
        } catch let e as ProcessLaunchError {
            throw PatchbeamError(.ciFailed, "Couldn't start the GitHub CLI.", detail: e.description)
        }
        try Task.checkCancellation()
        if result.cancelled { throw CancellationError() }
        if result.timedOut {
            throw PatchbeamError(.ciTimeout, "GitHub didn't answer in time.", recovery: "Try again, or link to a single job.")
        }
        return result
    }

    // MARK: Reading gh's answers

    private static let notSignedIn = PatchbeamError(.ciNotSignedIn, "The GitHub CLI isn't signed in to github.com.",
                                                    recovery: "Run `gh auth login` in Terminal, then try again.")

    private static func unreachable(_ said: String) -> PatchbeamError {
        PatchbeamError(.ciUnreachable, "The GitHub CLI couldn't reach github.com.", recovery: "Check your connection and try again.",
                       detail: firstLine(said))
    }

    private static func isNetworkFailure(_ said: String) -> Bool {
        let s = said.lowercased()
        return ["error connecting to", "dial tcp", "no such host", "timeout trying", "i/o timeout", "tls handshake"].contains { s.contains($0) }
    }

    private static func firstLine(_ said: String) -> String {
        let line = said.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return String(TerminalTextSanitizer.sanitize(line).prefix(200))
    }

    static func failure(_ result: ProcessResult) -> PatchbeamError {
        let said = result.stderrString
        let s = said.lowercased()
        if s.contains("is still in progress") {
            return PatchbeamError(.ciStillRunning, "That run is still in progress.", recovery: "GitHub releases the log when it finishes.")
        }
        // Before the 404 check: an expired log can be reported as "not found" too.
        if s.contains("http 410") || s.contains("log not found") || s.contains("expired") {
            return PatchbeamError(.ciLogExpired, "GitHub no longer has the log for that run.",
                                  recovery: "Logs expire. Re-run the workflow, or paste a saved copy.", detail: firstLine(said))
        }
        if result.exitCode == 4 || s.contains("http 401") || s.contains("gh auth login") { return notSignedIn }
        if s.contains("rate limit") {
            return PatchbeamError(.ciFailed, "GitHub's rate limit is used up for now.", recovery: "Wait a while and try again.")
        }
        if s.contains("http 404") || s.contains("http 403") || s.contains("could not resolve to a repository") {
            return PatchbeamError(.ciNoAccess, "That run wasn't found, or your GitHub account can't open it.",
                                  recovery: "Check the link, and which account `gh auth status` shows.", detail: firstLine(said))
        }
        if isNetworkFailure(said) { return unreachable(said) }
        return PatchbeamError(.ciFailed, "The GitHub CLI couldn't fetch that log.", recovery: "You can paste the log instead.",
                              detail: firstLine(said))
    }

    // MARK: Tidying

    /// `gh` prints every line as `job<TAB>step<TAB>timestamp text`. Keep the text, and name the
    /// job and step once where they change.
    static func tidy(_ output: String) -> String {
        var lines: [String] = []
        var section: (job: Substring, step: Substring)?
        for piece in output.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = Substring(piece)
            if line.unicodeScalars.last == "\r" { line = Substring(line.unicodeScalars.dropLast()) }
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { lines.append(String(line)); continue }
            let stripped = withoutTimestamp(fields[2])
            let same = section.map { $0.job == fields[0] && $0.step == fields[1] } ?? false
            // A tabbed line with no timestamp is only gh's if it belongs to the current step.
            guard stripped != nil || same else { lines.append(String(line)); continue }
            if !same {
                section = (fields[0], fields[1])
                // gh says "UNKNOWN STEP" when GitHub doesn't tie lines to a step.
                let step = fields[1] == "UNKNOWN STEP" ? "" : " › \(fields[1])"
                if !lines.isEmpty { lines.append("") }
                lines.append("== \(fields[0])\(step) ==")
            }
            lines.append(String(stripped ?? fields[2]))
        }
        return lines.joined(separator: "\n")
    }

    /// The text after a leading `2026-01-02T03:04:05.1234567Z `, or nil if there's none.
    private static func withoutTimestamp(_ field: Substring) -> Substring? {
        var scalars = field.unicodeScalars[...]
        if scalars.first == "\u{FEFF}" { scalars = scalars.dropFirst() }
        for expected in "0000-00-00T00:00:00".unicodeScalars {
            guard let c = scalars.popFirst() else { return nil }
            if expected == "0" ? !("0"..."9").contains(c) : c != expected { return nil }
        }
        if scalars.first == "." { scalars = scalars.dropFirst().drop { ("0"..."9").contains($0) } }
        guard scalars.popFirst() == "Z" else { return nil }
        if scalars.first == " " { scalars = scalars.dropFirst() }
        return Substring(scalars)
    }
}
