import Foundation
import Testing
@testable import PatchbeamCore

/// Records the specs it was given and answers from a canned script. No network, no `gh`.
private actor FakeGH {
    private var results: [ProcessResult]
    private(set) var specs: [ProcessSpec] = []

    init(_ results: [ProcessResult]) { self.results = results }

    func run(_ spec: ProcessSpec) -> ProcessResult {
        specs.append(spec)
        return results.isEmpty ? result() : results.removeFirst()
    }

    nonisolated var fetcher: CILogFetcher {
        CILogFetcher(locate: { URL(fileURLWithPath: "/fake/gh") }, run: { await self.run($0) })
    }
}

private func result(_ exit: Int32 = 0, out: String = "", err: String = "", truncated: Bool = false,
                    timedOut: Bool = false, cancelled: Bool = false) -> ProcessResult {
    ProcessResult(termination: .exited(exit), stdout: Data(out.utf8), stderr: Data(err.utf8), stdoutTruncated: truncated,
                  stderrTruncated: false, duration: 0, timedOut: timedOut, cancelled: cancelled)
}

private let link = CIRunLink(owner: "octo", repo: "app", runID: 42)

private func code(_ gh: FakeGH) async -> PatchbeamError.Code? {
    do {
        _ = try await gh.fetcher.fetch(link)
        return nil
    } catch {
        return (error as? PatchbeamError)?.code
    }
}

@Suite struct CIRunLinkTests {
    @Test(arguments: [
        ("https://github.com/octo/app/actions/runs/42", CIRunLink(owner: "octo", repo: "app", runID: 42)),
        ("  https://github.com/octo/app/actions/runs/42/\n", CIRunLink(owner: "octo", repo: "app", runID: 42)),
        ("https://GitHub.com/octo/my.app_2/actions/runs/42?pr=7#step:3:1", CIRunLink(owner: "octo", repo: "my.app_2", runID: 42)),
        ("https://github.com/o-c/app/actions/runs/42/job/9?x=/../-1", CIRunLink(owner: "o-c", repo: "app", runID: 42, jobID: 9)),
        ("https://github.com/octo/.github/actions/runs/42/attempts/2", CIRunLink(owner: "octo", repo: ".github", runID: 42, attempt: 2)),
        ("https://github.com/octo/app/actions/runs/42/attempts/2/job/9", CIRunLink(owner: "octo", repo: "app", runID: 42, attempt: 2, jobID: 9)),
    ])
    func accepts(_ text: String, _ expected: CIRunLink) throws {
        #expect(try CIRunLink.parse(text) == expected)
    }

    @Test(arguments: [
        "", "42", "github.com/octo/app/actions/runs/42",
        "http://github.com/octo/app/actions/runs/42",
        "file://github.com/octo/app/actions/runs/42",
        "https://github.com.evil.com/octo/app/actions/runs/42",
        "https://evil.com/github.com/octo/app/actions/runs/42",
        "https://github.com@evil.com/octo/app/actions/runs/42",
        "https://evil.com@github.com/octo/app/actions/runs/42",
        "https://github.com:443/octo/app/actions/runs/42",
        "https://github.com./octo/app/actions/runs/42",
        "https://www.github.com/octo/app/actions/runs/42",
        "https://github.com\\@evil.com/octo/app/actions/runs/42",
        "https://github.com/octo/app",
        "https://github.com/octo/app/pull/42",
        "https://github.com/octo/app/actions/runs/",
        "https://github.com/octo/app/actions/runs/42/logs",
        "https://github.com/octo/app/actions/runs/42/job/9/extra",
        "https://github.com/octo/app/actions/runs/42/job",
        "https://github.com/octo/app/actions/runs/42/job/9/attempts/2",
        "https://github.com//app/actions/runs/42",
        "https://github.com/octo//app/actions/runs/42",
        "https://github.com/octo/app/actions/runs/42//",
        "https://github.com/octo/../actions/runs/42",
        "https://github.com/octo/app/actions/runs/abc",
        "https://github.com/octo/app/actions/runs/0",
        "https://github.com/octo/app/actions/runs/-1",
        "https://github.com/octo/app/actions/runs/+1",
        "https://github.com/octo/app/actions/runs/١٢",
        "https://github.com/octo/app/actions/runs/99999999999999999999",
        "https://github.com/octo/app/actions/runs/42/job/--web",
        "https://github.com/-octo/app/actions/runs/42",
        "https://github.com/octo/--web/actions/runs/42",
        "https://github.com/octo/a%2Fb/actions/runs/42",
        "https://github.com/octo/app/actions/runs/%34%32",
        "https://github.com/octo/a b/actions/runs/42",
        "https://github.com/octo/àpp/actions/runs/42",
        "https://github.com/octo/app;rm/actions/runs/42",
    ])
    func rejects(_ text: String) {
        #expect(throws: PatchbeamError.self) { try CIRunLink.parse(text) }
    }
}

@Suite struct CILogFetcherTests {
    @Test func runsExactArgv() async throws {
        let gh = FakeGH([result(), result(out: "boom")])
        let full = CIRunLink(owner: "octo", repo: "app", runID: 42, attempt: 2, jobID: 9)
        _ = try await gh.fetcher.fetch(full)
        let specs = await gh.specs
        #expect(specs.map(\.arguments) == [
            ["auth", "status", "--hostname", "github.com", "--active"],
            ["run", "view", "42", "--repo", "octo/app", "--log-failed", "--job", "9", "--attempt", "2"],
        ])
        #expect(specs.allSatisfy { $0.executable.path == "/fake/gh" && $0.timeout != nil && $0.stdin == nil })
        #expect(specs.last?.outputLimitBytes == CILogFetcher.outputLimitBytes)
        #expect(CILogFetcher.arguments(for: link) == ["run", "view", "42", "--repo", "octo/app", "--log-failed"])
    }

    @Test func environmentDisablesPromptsAndForwardsNoToken() {
        let env = CILogFetcher.environment(source: ["GH_TOKEN": "x", "GITHUB_TOKEN": "y", "GH_CONFIG_DIR": "/c"])
        #expect(env["GH_PROMPT_DISABLED"] == "1")
        #expect(env["GH_HOST"] == "github.com")
        #expect(env["GH_CONFIG_DIR"] == "/c")
        #expect(env["GH_TOKEN"] == nil && env["GITHUB_TOKEN"] == nil)
    }

    @Test func missingToolRunsNothing() async {
        let fetcher = CILogFetcher(locate: { nil }, run: { _ in
            Issue.record("ran without gh")
            return result()
        })
        await #expect { try await fetcher.fetch(link) } throws: { ($0 as? PatchbeamError)?.code == .ciToolMissing }
    }

    @Test func signedOutStopsBeforeFetching() async {
        let gh = FakeGH([result(1, err: "You are not logged into any GitHub hosts. To log in, run: gh auth login")])
        #expect(await code(gh) == .ciNotSignedIn)
        #expect(await gh.specs.count == 1)
    }

    @Test func oldGHWithoutActiveFlagStillFetches() async {
        #expect(await code(FakeGH([result(1, err: "unknown flag: --active"), result(out: "boom")])) == nil)
    }

    @Test(arguments: [
        ("run 42 is still in progress; logs will be available when it is complete", PatchbeamError.Code.ciStillRunning),
        ("job 9 is still in progress; logs will be available when it is complete", .ciStillRunning),
        ("failed to get run: HTTP 404: Not Found (https://api.github.com/…)", .ciNoAccess),
        ("failed to get run: HTTP 403: Resource protected by organization SAML enforcement.", .ciNoAccess),
        ("failed to get run log: log not found", .ciLogExpired),
        ("failed to get run log: HTTP 410: Gone", .ciLogExpired),
        ("HTTP 401: Bad credentials", .ciNotSignedIn),
        ("HTTP 403: API rate limit exceeded", .ciFailed),
        ("failed to get run: Get \"https://api.github.com\": dial tcp: connection refused", .ciUnreachable),
        ("something new", .ciFailed),
    ])
    func readsErrors(_ stderr: String, _ expected: PatchbeamError.Code) async {
        #expect(await code(FakeGH([result(), result(1, err: stderr)])) == expected)
    }

    @Test func emptyOutputMeansNothingFailed() async {
        #expect(await code(FakeGH([result(), result(out: "\n")])) == .ciNothingFailed)
    }

    @Test func timeoutAndCancellation() async {
        #expect(await code(FakeGH([result(), result(1, timedOut: true)])) == .ciTimeout)
        #expect(await code(FakeGH([result(1, timedOut: true)])) == .ciTimeout)
        let gh = FakeGH([result(), result(1, cancelled: true)])
        await #expect(throws: CancellationError.self) { try await gh.fetcher.fetch(link) }
    }

    @Test func stripsPrefixesAndNamesSteps() {
        let raw = """
        build\tRun tests\t\u{FEFF}2026-01-02T03:04:05.1234567Z ##[group]Run
        build\tRun tests\t2026-01-02T03:04:06Z \tindented\twith tabs
        build\tRun tests\tno timestamp
        lint\tUNKNOWN STEP\t2026-01-02T03:04:07.0Z bad\r
        a\tb\tc
        plain line
        """
        #expect(CILogFetcher.tidy(raw) == """
        == build › Run tests ==
        ##[group]Run
        \tindented\twith tabs
        no timestamp

        == lint ==
        bad
        a\tb\tc
        plain line
        """)
    }

    @Test func secretsAreStillFlagged() async throws {
        let prefix = "build\ttest\t2026-01-02T03:04:05Z "
        let out = prefix + "\u{1B}[31mtoken ghp_" + String(repeating: "a", count: 36) + "\u{1B}[0m\n"
        let draft = try await FakeGH([result(), result(out: out)]).fetcher.fetch(link)
        #expect(draft.findings.contains("github-token"))
        #expect(!draft.text.contains("\u{1B}"))
        #expect(draft.sourceName == "GitHub Actions · octo/app run 42")
    }

    @Test func longLogsKeepTheEnd() async throws {
        let out = String(repeating: "build\ttest\t2026-01-02T03:04:05Z noise\n", count: 60_000)
            + "build\ttest\t2026-01-02T03:04:05Z AssertionError: last line\n"
        let draft = try await FakeGH([result(), result(out: out)]).fetcher.fetch(link)
        #expect(draft.truncated)
        #expect(draft.byteCount <= DiagnosticIntake.maxBytes)
        #expect(draft.text.hasSuffix("AssertionError: last line"))
    }

    @Test func outputPastTheCapIsRefused() async {
        #expect(await code(FakeGH([result(), result(out: "head only", truncated: true)])) == .diagnosticTooLarge)
    }
}
