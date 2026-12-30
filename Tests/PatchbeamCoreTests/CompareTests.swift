import Foundation
import Testing
@testable import PatchbeamCore

/// DemoAgent with switches: the second probe or the second run can be made to fail.
private final class FlakyDemo: AgentAdapter, @unchecked Sendable {
    private let demo = DemoAgentAdapter(scenario: .approval, stepDelay: .zero)
    private let lock = NSLock()
    private var probes = 0
    private var starts = 0
    let failProbe: Int?
    let failStart: Int?

    init(failProbe: Int? = nil, failStart: Int? = nil) {
        self.failProbe = failProbe
        self.failStart = failStart
    }

    var descriptor: ProviderDescriptor { demo.descriptor }

    func probe() async -> ProviderAvailability {
        var a = await demo.probe()
        if lock.withLock({ probes += 1; return probes == failProbe }) { a.state = .notAuthenticated }
        return a
    }

    func start(_ request: AgentRunRequest) async throws -> any AgentSession {
        if lock.withLock({ starts += 1; return starts == failStart }) {
            throw PatchbeamError(.providerFailed, "Scripted failure.")
        }
        return try await demo.start(request)
    }
}

/// As in QueueTests, the approval scenario is the gate: an attempt stays active until it's answered or stopped.
@Suite("Compare two fixes", .serialized, .timeLimit(.minutes(3)))
struct CompareTests {
    private struct Env {
        let o: RepairOrchestrator
        let repo: URL
        let paths: AppPaths
        let git: GitClient
    }

    private func env(_ adapter: any AgentAdapter = DemoAgentAdapter(scenario: .approval, stepDelay: .zero)) async throws -> Env {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("pb-compare-\(UUID().uuidString.prefix(8))")
        let paths = AppPaths(root: base.appendingPathComponent("Support"))
        let git = try GitClient.locate()
        let repo = try await FixtureLibrary.makeBrokenPythonRepo(in: base, git: git)
        let o = try await RepairOrchestrator(paths: paths, adapters: [adapter])
        return Env(o: o, repo: repo, paths: paths, git: git)
    }

    private func draft(_ repo: URL, recipe: VerificationRecipe? = nil) -> RepairDraft {
        RepairDraft(diagnostic: FixtureLibrary.sampleTraceback, repoRoot: repo, providerID: DemoAgentAdapter.id, recipe: recipe, runBaseline: false)
    }

    private func pair(_ e: Env, recipe: VerificationRecipe? = nil) async throws -> (a: UUID, b: UUID) {
        let p = try await e.o.submitPair(draft(e.repo, recipe: recipe))
        return (p.a.id, p.b.id)
    }

    private func wait(_ o: RepairOrchestrator, _ id: UUID, for status: CapsuleStatus) async {
        let updates = await o.updates()
        if await o.capsule(id)?.status == status { return }
        for await update in updates {
            if case .capsule(let c) = update, c.id == id, c.status == status { return }
        }
    }

    private func finish(_ e: Env, _ id: UUID) async throws {
        await wait(e.o, id, for: .awaitingApproval)
        try await e.o.respond(id, decision: .deny)
        await e.o.waitUntilIdle(id)
    }

    private func status(_ e: Env, _ id: UUID) async -> CapsuleStatus? { await e.o.capsule(id)?.status }

    private func commit(_ e: Env) async throws -> String {
        try Data("notes\n".utf8).write(to: e.repo.appendingPathComponent("NOTES.md"))
        try await e.git.checked(["add", "NOTES.md"], in: e.repo)
        try await e.git.checked(["commit", "-q", "-m", "later work"], in: e.repo)
        return try await e.git.checked(["rev-parse", "HEAD"], in: e.repo)
    }

    private func source(_ e: Env) throws -> String {
        try String(contentsOf: e.repo.appendingPathComponent("calculator.py"), encoding: .utf8)
    }

    private func refused(_ code: PatchbeamError.Code, _ body: () async throws -> Void) async {
        do {
            try await body()
            Issue.record("expected a refusal")
        } catch let error as PatchbeamError {
            #expect(error.code == code)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func bothRunAtOnceFromTheSameBase() async throws {
        let e = try await env()
        let holder = try await e.o.submit(draft(e.repo)).capsule.id
        let p = try await e.o.submitPair(draft(e.repo))
        #expect(p.outcome == .waiting(position: 1))
        let head = try await commit(e)
        try await finish(e, holder)

        await wait(e.o, p.a.id, for: .awaitingApproval)
        await wait(e.o, p.b.id, for: .awaitingApproval)
        let a = try #require(await e.o.capsule(p.a.id))
        let b = try #require(await e.o.capsule(p.b.id))
        #expect(a.baseCommit == head && b.baseCommit == head)
        #expect(a.worktreePath != b.worktreePath && a.branchName != b.branchName)
        #expect(a.comparisonID == b.comparisonID && a.comparisonSide == .a && b.comparisonSide == .b)
        #expect(a.pendingApproval?.providerRequestID != b.pendingApproval?.providerRequestID)

        // Answering one leaves the other still asking.
        try await e.o.respond(a.id, decision: .allowOnce)
        #expect(await status(e, b.id) == .awaitingApproval)
        await e.o.waitUntilIdle(a.id)
        try await e.o.respond(b.id, decision: .deny)
        await e.o.waitUntilQueueIdle()
        #expect(await status(e, a.id) == .reviewReadyUnverified)
        #expect(await status(e, b.id) == .reviewReadyUnverified)
    }

    @Test func headMovingAfterTheStartNeverSplitsTheBases() async throws {
        let e = try await env()
        let before = try await e.git.checked(["rev-parse", "HEAD"], in: e.repo)
        let p = try await pair(e)
        await wait(e.o, p.a, for: .awaitingApproval)
        await wait(e.o, p.b, for: .awaitingApproval)
        _ = try await commit(e)
        for id in [p.a, p.b] {
            let c = try #require(await e.o.capsule(id))
            #expect(c.baseCommit == before)
            #expect(try await e.git.checked(["rev-parse", "HEAD"], in: URL(fileURLWithPath: c.worktreePath!)) == before)
        }
        try await finish(e, p.a)
        try await finish(e, p.b)
    }

    @Test func stoppingOrFailingOneLeavesTheOther() async throws {
        let e = try await env()
        let p = try await pair(e)
        await wait(e.o, p.a, for: .awaitingApproval)
        await wait(e.o, p.b, for: .awaitingApproval)
        try await e.o.stop(p.a)
        await e.o.waitUntilIdle(p.a)
        #expect(await status(e, p.a) == .cancelled)
        #expect(await status(e, p.b) == .awaitingApproval)
        try await finish(e, p.b)
        #expect(await status(e, p.b) == .reviewReadyUnverified)

        let failing = try await env(FlakyDemo(failStart: 2))
        let q = try await pair(failing)
        var survivor: UUID?
        let updates = await failing.o.updates()
        for id in [q.a, q.b] where await status(failing, id) == .failed { survivor = id == q.a ? q.b : q.a }
        if survivor == nil {
            for await update in updates {
                if case .capsule(let c) = update, c.status == .failed { survivor = c.id == q.a ? q.b : q.a; break }
            }
        }
        let other = try #require(survivor)
        try await finish(failing, other)
        #expect(await status(failing, other) == .reviewReadyUnverified)
    }

    @Test func nothingUnrelatedRunsBesideAPair() async throws {
        let e = try await env()
        let failing = VerificationRecipe(argv: ["python3", "-c", "raise SystemExit(1)"], display: "fails").approving()
        let old = try await e.o.submit(draft(e.repo, recipe: failing)).capsule.id
        try await finish(e, old)
        let p = try await pair(e, recipe: failing)
        let third = try await e.o.submit(draft(e.repo)).capsule.id
        await wait(e.o, p.a, for: .awaitingApproval)
        await wait(e.o, p.b, for: .awaitingApproval)

        await refused(.invalidTransition) { try await e.o.start(third) }
        await refused(.invalidTransition) { try await e.o.retry(old) }
        await refused(.invalidTransition) { try await e.o.rerunVerification(old) }

        // One half finishing doesn't free the queue, and it may be retried beside the other.
        try await finish(e, p.a)
        #expect(await status(e, third) == .ready)
        await refused(.invalidTransition) { try await e.o.retry(old) }
        try await e.o.rerunVerification(p.a)
        await e.o.waitUntilIdle(p.a)
        try await e.o.retry(p.a)
        await e.o.waitUntilIdle(p.a)
        #expect(await e.o.capsule(p.a)?.attemptCount == 2)
        #expect(await status(e, p.b) == .awaitingApproval)
        #expect(await status(e, third) == .ready)

        try await finish(e, p.b)
        try await finish(e, third)
    }

    @Test func manyCallsAtOnceNeverRunTwoUnrelatedOrThree() async throws {
        let e = try await env(DemoAgentAdapter(scenario: .fix, stepDelay: .zero))
        let o = e.o
        let updates = await o.updates()
        let failing = VerificationRecipe(argv: ["python3", "-c", "raise SystemExit(1)"], display: "fails").approving()
        let pairDraft = draft(e.repo, recipe: failing)
        let single = draft(e.repo)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                group.addTask { _ = try? await o.submitPair(pairDraft) }
                group.addTask { _ = try? await o.submit(single) }
            }
        }
        let ids = await o.allCapsules().map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for (i, id) in ids.enumerated() {
                group.addTask { try? await o.start(id) }
                group.addTask { _ = try? await o.submit(id) }
                if i.isMultiple(of: 3) { group.addTask { try? await o.stop(id) } }
                group.addTask { await o.resumeQueue() }
            }
        }
        await o.waitUntilQueueIdle()
        await withTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask { try? await o.retry(id) }
                group.addTask { try? await o.rerunVerification(id) }
            }
        }
        await o.waitUntilQueueIdle()
        #expect(await o.queueState() == QueueState())

        let marker = try await o.createCapsule(single).id
        var active: [UUID: UUID] = [:]  // repair -> what it belongs to
        var sawBoth = false
        for await update in updates {
            guard case .capsule(let c) = update else { continue }
            if c.id == marker { break }
            active[c.id] = c.status.isActive ? (c.comparisonID ?? c.id) : nil
            #expect(active.count <= 2)
            #expect(Set(active.values).count <= 1)
            if active.count == 2 { sawBoth = true }
        }
        #expect(sawBoth)
    }

    @Test func onlyOneOfTheTwoIsEverApplied() async throws {
        let e = try await env()
        let p = try await pair(e, recipe: GoldenPathTests.recipe)
        try await finish(e, p.a)
        await wait(e.o, p.b, for: .awaitingApproval)
        await refused(.invalidTransition) { _ = try await e.o.apply(p.a) }
        try await finish(e, p.b)
        #expect(await status(e, p.a) == .reviewReadyVerified)
        #expect(await status(e, p.b) == .reviewReadyVerified)

        // A failed apply gives the claim back, so either one can still be applied.
        let original = try source(e)
        try Data((original + "# mine\n").utf8).write(to: e.repo.appendingPathComponent("calculator.py"))
        await refused(.destinationDirty) { _ = try await e.o.apply(p.a) }
        #expect(await e.o.capsule(p.b)?.otherAttemptApplied == nil)
        try Data(original.utf8).write(to: e.repo.appendingPathComponent("calculator.py"))

        let o = e.o
        let winners = await withTaskGroup(of: UUID?.self) { group in
            for id in [p.a, p.b, p.a, p.b] {
                group.addTask { (try? await o.apply(id)).map { _ in id } }
            }
            return await group.reduce(into: [UUID]()) { if let id = $1 { $0.append(id) } }
        }
        let applied = try #require(winners.first)
        let other = applied == p.a ? p.b : p.a
        #expect(winners.count == 1)
        #expect(try source(e).components(separatedBy: "base + tax").count == 2)
        #expect(await status(e, other) == .reviewReadyVerified)
        await refused(.otherAttemptApplied) { _ = try await e.o.apply(other) }

        // Still refused after a restart, and after the applied record is gone.
        try await e.git.checked(["checkout", "-q", "--", "calculator.py"], in: e.repo)
        let reopened = try await RepairOrchestrator(paths: e.paths, adapters: [DemoAgentAdapter()])
        await refused(.otherAttemptApplied) { _ = try await reopened.apply(other) }
        try await reopened.cleanUpWorktree(applied)
        try await reopened.deleteRecord(applied)
        #expect(await reopened.capsule(applied) == nil)
        await refused(.otherAttemptApplied) { _ = try await reopened.apply(other) }
        #expect(try source(e) == original)
        #expect(await reopened.capsule(other)?.comparisonNote?.contains("other attempt was applied") == true)
        try await reopened.discard(other)
        #expect(await reopened.capsule(other)?.status == .discarded)
    }

    /// Only "nothing was changed" may free the other attempt, so the two endings need different codes.
    @Test func applyTellsUntouchedFromUnconfirmed() async throws {
        let e = try await env()
        let p = try await pair(e)
        try await finish(e, p.a)
        try await finish(e, p.b)
        let c = try #require(await e.o.capsule(p.a))
        let patch = try #require(c.patch)
        let original = try source(e)

        func apply(failing step: String) async throws {
            let fake = e.paths.root.appendingPathComponent("git-\(UUID().uuidString)")
            let script = """
            #!/bin/sh
            case "$*" in \(step)) echo "scripted failure" >&2; exit 1;; esac
            exec "\(e.git.executable.path)" "$@"
            """
            try Data(script.utf8).write(to: fake)
            chmod(fake.path, 0o755)
            _ = try await ApplyService(git: GitClient(executable: fake)).apply(
                patchFile: URL(fileURLWithPath: patch.diffPath), changedFiles: patch.changedFiles, repoRoot: e.repo, expectedBase: c.baseCommit!)
        }
        await refused(.applyConflict) { try await apply(failing: "*--check*) ;; *apply*") }
        #expect(try source(e) == original)
        await refused(.applyUnconfirmed) { try await apply(failing: "*-R*--check*") }
        #expect(try source(e) != original)
    }

    @Test func aPairWaitsMovesAndLeavesAsOne() async throws {
        let e = try await env()
        let holder = try await e.o.submit(draft(e.repo)).capsule.id
        let p = try await pair(e)
        let single = try await e.o.submit(draft(e.repo))
        #expect(single.outcome == .waiting(position: 2))
        #expect(await e.o.queueState().waiting == [p.a, single.capsule.id])

        try await e.o.moveWaiting(p.b, by: 1)
        #expect(await e.o.queueState().waiting == [single.capsule.id, p.a])
        #expect(await e.o.capsule(p.a)?.queuePosition == e.o.capsule(p.b)?.queuePosition)
        try await e.o.removeWaiting(p.b)
        #expect(await e.o.queueState().waiting == [single.capsule.id])
        #expect(try await e.o.store.capsule(p.a) == nil)
        #expect(try await e.o.store.capsule(p.b) == nil)

        await e.o.clearQueue()
        await wait(e.o, holder, for: .awaitingApproval)
        try await e.o.stop(holder)
        await e.o.waitUntilQueueIdle()
    }

    @Test func restartStartsNothingAndKeepsThePair() async throws {
        let e = try await env()
        let holder = try await e.o.submit(draft(e.repo)).capsule.id
        let p = try await pair(e)
        await wait(e.o, holder, for: .awaitingApproval)

        let next = try await RepairOrchestrator(paths: e.paths, adapters: [DemoAgentAdapter(scenario: .approval, stepDelay: .zero)])
        await next.reconcileOnLaunch()
        await next.removeExpired(olderThanDays: 1, now: Date().addingTimeInterval(90 * 86_400))
        await next.waitUntilQueueIdle()
        let state = await next.queueState()
        #expect(state.waiting == [p.a] && state.isPaused && !state.isBusy)
        for id in [p.a, p.b] {
            #expect(await next.capsule(id)?.isWaiting == true)
            #expect(await next.capsule(id)?.worktreePath == nil)
        }
        #expect(await next.capsule(p.a)?.comparisonID == next.capsule(p.b)?.comparisonID)

        await next.clearQueue()
        await e.o.clearQueue()
        try await e.o.stop(holder)
        await e.o.waitUntilQueueIdle()
    }

    @Test func halfAPairThatCannotBeCreatedLeavesNothing() async throws {
        let e = try await env(FlakyDemo(failProbe: 2))
        await refused(.providerUnauthenticated) { _ = try await pair(e) }
        #expect(await e.o.allCapsules().isEmpty)
        #expect(try await e.o.store.allCapsules().isEmpty)
    }

    /// The JSON written before repairs could be compared.
    @Test func databaseFromBeforeComparisonsStillOpens() async throws {
        let paths = AppPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("pb-compare-\(UUID().uuidString.prefix(8))"))
        try paths.ensureExists()
        let id = UUID()
        do {
            _ = try CapsuleStore(path: paths.database)
            let db = try SQLiteDatabase(path: paths.database.path)
            let json = """
            {"attemptCount":1,"createdAt":0,"id":"\(id.uuidString)","isScriptedProvider":true,"projectID":"\(UUID().uuidString)",
             "providerDisplayName":"Demo","providerID":"demo","repoDisplayName":"old","repoRoot":"/nowhere","sanitizedDiagnostic":"x",
             "sourceWasDirty":false,"status":"kept","title":"Old repair","updatedAt":0,"warnings":[]}
            """
            try db.run("INSERT INTO capsules(id, project_id, status, created_at, updated_at, json) VALUES (?,?,?,?,?,?)",
                       [.text(id.uuidString), .text("p"), .text("kept"), .double(0), .double(0), .text(json)])
        }
        let o = try await RepairOrchestrator(paths: paths, adapters: [DemoAgentAdapter()])
        let c = try #require(await o.capsule(id))
        #expect(c.comparisonID == nil && c.comparisonSide == nil && c.otherAttemptApplied == nil && c.comparisonNote == nil)
    }
}
