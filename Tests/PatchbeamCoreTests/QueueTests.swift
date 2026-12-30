import Foundation
import Testing
@testable import PatchbeamCore

/// DemoAgent behind a switch, so a test can make the provider go away.
private final class SwitchableDemo: AgentAdapter, @unchecked Sendable {
    private let demo = DemoAgentAdapter(scenario: .approval, stepDelay: .zero)
    private let lock = NSLock()
    private var signedOut = false

    var descriptor: ProviderDescriptor { demo.descriptor }
    func signOut(_ value: Bool) { lock.withLock { signedOut = value } }

    func probe() async -> ProviderAvailability {
        var a = await demo.probe()
        if lock.withLock({ signedOut }) {
            a.state = .notAuthenticated
            a.message = "Sign in with your provider CLI first."
        }
        return a
    }

    func start(_ request: AgentRunRequest) async throws -> any AgentSession { try await demo.start(request) }
}

/// The approval scenario is the gate here: a repair holds the turn until the test answers or stops it.
@Suite("Repair queue", .serialized, .timeLimit(.minutes(3)))
struct QueueTests {
    private struct Env {
        let o: RepairOrchestrator
        let repo: URL
        let base: URL
        let paths: AppPaths
        let git: GitClient
    }

    private func env(_ adapter: any AgentAdapter = DemoAgentAdapter(scenario: .approval, stepDelay: .zero)) async throws -> Env {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("pb-queue-\(UUID().uuidString.prefix(8))")
        let paths = AppPaths(root: base.appendingPathComponent("Support"))
        let git = try GitClient.locate()
        let repo = try await FixtureLibrary.makeBrokenPythonRepo(in: base, git: git)
        let o = try await RepairOrchestrator(paths: paths, adapters: [adapter])
        return Env(o: o, repo: repo, base: base, paths: paths, git: git)
    }

    private func draft(_ repo: URL, recipe: VerificationRecipe? = nil, provider: String = DemoAgentAdapter.id) -> RepairDraft {
        RepairDraft(diagnostic: FixtureLibrary.sampleTraceback, repoRoot: repo, providerID: provider, recipe: recipe, runBaseline: false)
    }

    private func add(_ e: Env, recipe: VerificationRecipe? = nil) async throws -> UUID {
        try await e.o.submit(draft(e.repo, recipe: recipe)).capsule.id
    }

    private func wait(_ o: RepairOrchestrator, _ id: UUID, for status: CapsuleStatus) async {
        let updates = await o.updates()
        if await o.capsule(id)?.status == status { return }
        for await update in updates {
            if case .capsule(let c) = update, c.id == id, c.status == status { return }
        }
    }

    /// Answer the approval, which lets the repair run to the end.
    private func finish(_ e: Env, _ id: UUID) async throws {
        await wait(e.o, id, for: .awaitingApproval)
        try await e.o.respond(id, decision: .deny)
        await e.o.waitUntilIdle(id)
    }

    private func status(_ e: Env, _ id: UUID) async -> CapsuleStatus? { await e.o.capsule(id)?.status }

    @Test func runsInOrderFromTheHeadAtStartTime() async throws {
        let e = try await env()
        let a = try await e.o.submit(draft(e.repo))
        let b = try await e.o.submit(draft(e.repo))
        let c = try await e.o.submit(draft(e.repo))
        #expect(a.outcome == .started)
        #expect(b.outcome == .waiting(position: 1))
        #expect(c.outcome == .waiting(position: 2))
        #expect(await e.o.capsule(b.capsule.id)?.statusLabel == "Waiting")
        #expect(await e.o.capsule(b.capsule.id)?.baseCommit == nil)

        try Data("notes\n".utf8).write(to: e.repo.appendingPathComponent("NOTES.md"))
        try await e.git.checked(["add", "NOTES.md"], in: e.repo)
        try await e.git.checked(["commit", "-q", "-m", "later work"], in: e.repo)
        let newHead = try await e.git.checked(["rev-parse", "HEAD"], in: e.repo)

        try await finish(e, a.capsule.id)
        await wait(e.o, b.capsule.id, for: .awaitingApproval)
        #expect(await status(e, c.capsule.id) == .ready)
        #expect(await e.o.capsule(b.capsule.id)?.baseCommit == newHead)
        #expect(await e.o.capsule(a.capsule.id)?.baseCommit != newHead)
        try await finish(e, b.capsule.id)
        try await finish(e, c.capsule.id)
        #expect(await status(e, c.capsule.id) == .reviewReadyUnverified)
        #expect(await e.o.queueState() == QueueState())
    }

    @Test func oneEndingBadlyNeverBlocksTheRest() async throws {
        let e = try await env()
        let other = try await FixtureLibrary.makeBrokenPythonRepo(in: e.base, repoName: "gone", git: e.git)
        let failing = VerificationRecipe(argv: ["python3", "-c", "raise SystemExit(1)"], display: "fails").approving()
        let stopped = try await add(e)
        let moved = try await e.o.submit(draft(other)).capsule.id
        let failedCheck = try await add(e, recipe: failing)
        let last = try await add(e)
        try FileManager.default.removeItem(at: other)

        await wait(e.o, stopped, for: .awaitingApproval)
        try await e.o.stop(stopped)
        try await finish(e, failedCheck)
        try await finish(e, last)
        #expect(await status(e, stopped) == .cancelled)
        #expect(await status(e, moved) == .failed)
        #expect(await e.o.capsule(moved)?.lastError != nil)
        #expect(await status(e, failedCheck) == .reviewReadyFailed)
        #expect(await status(e, last) == .reviewReadyUnverified)
    }

    @Test func approvalKeepsTheTurnAgainstEveryWayIn() async throws {
        let e = try await env()
        let failing = VerificationRecipe(argv: ["python3", "-c", "raise SystemExit(1)"], display: "fails").approving()
        let done = try await add(e, recipe: failing)
        try await finish(e, done)
        let holder = try await add(e)
        let waiting = try await add(e)
        await wait(e.o, holder, for: .awaitingApproval)

        await #expect(throws: PatchbeamError.self) { try await e.o.start(waiting) }
        await #expect(throws: PatchbeamError.self) { try await e.o.retry(done) }
        await #expect(throws: PatchbeamError.self) { try await e.o.rerunVerification(done) }
        await e.o.resumeQueue()
        #expect(await status(e, waiting) == .ready)
        #expect(await status(e, done) == .reviewReadyFailed)
        #expect(await e.o.queueState().isBusy)

        await e.o.pauseQueue()
        try await e.o.stop(holder)
        await e.o.waitUntilQueueIdle()
    }

    @Test func pausedQueueStaysPutUntilResumed() async throws {
        let e = try await env()
        let a = try await add(e)
        let b = try await add(e)
        await e.o.pauseQueue()
        await wait(e.o, a, for: .awaitingApproval)
        try await e.o.stop(a)
        await e.o.waitUntilQueueIdle()
        #expect(await status(e, b) == .ready)
        #expect(await e.o.queueState().isPaused)
        // With something waiting, a new repair joins behind it instead of jumping ahead.
        let c = try await e.o.submit(draft(e.repo))
        #expect(c.outcome == .waiting(position: 2))

        await e.o.resumeQueue()
        try await finish(e, b)
        try await finish(e, c.capsule.id)
        #expect(await e.o.queueState() == QueueState())
    }

    @Test func reorderAndRemove() async throws {
        let e = try await env()
        let a = try await add(e)
        let b = try await add(e)
        let c = try await add(e)
        let d = try await add(e)
        try await e.o.moveWaiting(d, by: -1)
        try await e.o.moveWaiting(d, by: -1)
        try await e.o.moveWaiting(d, by: -1)  // already first
        #expect(await e.o.queueState().waiting == [d, b, c])

        try await e.o.removeWaiting(b)
        #expect(await e.o.queueState().waiting == [d, c])
        #expect(try await e.o.store.capsule(b) == nil)
        #expect(!FileManager.default.fileExists(atPath: e.paths.worktrees.appendingPathComponent(b.uuidString).path))
        #expect(try await e.git.checked(["status", "--porcelain"], in: e.repo).isEmpty)
        await #expect(throws: PatchbeamError.self) { try await e.o.removeWaiting(a) }

        let reopened = try await RepairOrchestrator(paths: e.paths, adapters: [DemoAgentAdapter()])
        #expect(await reopened.queueState().waiting == [d, c])

        await e.o.clearQueue()
        #expect(await e.o.queueState().waiting.isEmpty)
        #expect(!(await e.o.queueState().isPaused))
        await wait(e.o, a, for: .awaitingApproval)
        try await e.o.stop(a)
        await e.o.waitUntilQueueIdle()
    }

    @Test func restartKeepsTheOrderAndStartsNothing() async throws {
        let e = try await env()
        let a = try await add(e)
        let b = try await add(e)
        let c = try await add(e)
        await wait(e.o, a, for: .awaitingApproval)

        // A crash: a second process opens the database while the first never shut down.
        let next = try await RepairOrchestrator(paths: e.paths, adapters: [DemoAgentAdapter(scenario: .approval, stepDelay: .zero)])
        await next.reconcileOnLaunch()
        await next.removeExpired(olderThanDays: 1, now: Date().addingTimeInterval(90 * 86_400))
        await next.waitUntilQueueIdle()
        var state = await next.queueState()
        #expect(state.waiting == [b, c])
        #expect(state.isPaused)
        #expect(!state.isBusy)
        #expect(await next.capsule(a)?.status == .needsRestart)
        #expect(await next.capsule(b)?.status == .ready)
        #expect(await next.capsule(b)?.worktreePath == nil)

        let again = try await next.startNewAttempt(a)
        #expect(again.outcome == .waiting(position: 3))
        state = await next.queueState()
        #expect(state.waiting == [b, c, again.capsule.id])

        await next.resumeQueue()
        await wait(next, b, for: .awaitingApproval)
        await next.pauseQueue()
        try await next.stop(b)
        await next.waitUntilQueueIdle()
        try await e.o.clearQueueAndStop(a)
    }

    @Test func signedOutProviderPausesInsteadOfFailingTheLine() async throws {
        let adapter = SwitchableDemo()
        let e = try await env(adapter)
        let a = try await add(e)
        let b = try await add(e)
        let c = try await add(e)
        adapter.signOut(true)
        try await finish(e, a)
        await e.o.waitUntilQueueIdle()
        let state = await e.o.queueState()
        #expect(state.isPaused)
        #expect(state.pauseReason?.contains("Sign in") == true)
        #expect(state.waiting == [b, c])
        #expect(await status(e, b) == .ready)

        adapter.signOut(false)
        await e.o.resumeQueue()
        try await finish(e, b)
        try await finish(e, c)
    }

    @Test func signInLostDuringARunPausesTheQueue() async throws {
        let captured = try String(contentsOf: fixturesRoot.appendingPathComponent("claude-stream/unauthenticated-2.1.252.jsonl"), encoding: .utf8)
        let fake = try makeFakeClaude(loggedIn: true, stream: captured)
        let e = try await env()
        await e.o.setAdapter(ClaudeCodeAdapter(searchPath: [fake.path, "/bin", "/usr/bin"]))
        let a = try await add(e)
        let b = try await e.o.submit(draft(e.repo, provider: ClaudeCodeAdapter.id)).capsule.id
        let c = try await e.o.submit(draft(e.repo, provider: ClaudeCodeAdapter.id)).capsule.id
        await wait(e.o, a, for: .awaitingApproval)
        try await e.o.stop(a)
        await e.o.waitUntilQueueIdle()
        #expect(await status(e, b) == .failed)
        #expect(await status(e, c) == .ready)
        #expect(await e.o.queueState().isPaused)
    }

    @Test func concurrentCallsNeverGiveTwoActiveRepairs() async throws {
        let e = try await env(DemoAgentAdapter(scenario: .fix, stepDelay: .zero))
        let o = e.o
        let updates = await o.updates()
        let failing = VerificationRecipe(argv: ["python3", "-c", "raise SystemExit(1)"], display: "fails").approving()
        var ids: [UUID] = []
        for i in 0..<8 {
            ids.append(try await o.createCapsule(draft(e.repo, recipe: i.isMultiple(of: 2) ? failing : nil)).id)
        }
        await withTaskGroup(of: Void.self) { group in
            for (i, id) in ids.enumerated() {
                group.addTask { _ = try? await o.submit(id) }
                group.addTask { try? await o.start(id) }
                if i.isMultiple(of: 3) { group.addTask { try? await o.stop(id) } }
                group.addTask { await o.resumeQueue() }
            }
        }
        await o.waitUntilQueueIdle()
        await withTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask { try? await o.retry(id) }
                group.addTask { try? await o.rerunVerification(id) }
                group.addTask { _ = try? await o.startNewAttempt(id) }
            }
        }
        await o.waitUntilQueueIdle()
        #expect(await o.queueState() == QueueState())
        #expect(await o.allCapsules().allSatisfy { !$0.status.isActive && !$0.isWaiting })

        let marker = try await o.createCapsule(draft(e.repo)).id
        var active: Set<UUID> = []
        var most = 0
        for await update in updates {
            guard case .capsule(let c) = update else { continue }
            if c.id == marker { break }
            if c.status.isActive { active.insert(c.id) } else { active.remove(c.id) }
            most = max(most, active.count)
        }
        #expect(most == 1)
    }

    @Test func fullQueueRefusesAndLeavesNothingBehind() async throws {
        let e = try await env()
        let holder = try await add(e)
        for _ in 0..<QueueState.capacity { _ = try await add(e) }
        let before = await e.o.allCapsules().count
        do {
            _ = try await add(e)
            Issue.record("expected a full queue")
        } catch let error as PatchbeamError {
            #expect(error.message.contains("queue is full"))
        }
        #expect(await e.o.allCapsules().count == before)
        await e.o.clearQueue()
        await wait(e.o, holder, for: .awaitingApproval)
        try await e.o.stop(holder)
        await e.o.waitUntilQueueIdle()
    }

    @Test func secondFixForTheSameRepoCannotOverwriteTheFirst() async throws {
        let e = try await env()
        let a = try await add(e, recipe: GoldenPathTests.recipe)
        let b = try await add(e, recipe: GoldenPathTests.recipe)
        try await finish(e, a)
        try await finish(e, b)
        #expect(await status(e, a) == .reviewReadyVerified)
        #expect(await status(e, b) == .reviewReadyVerified)

        _ = try await e.o.apply(a)
        let applied = try String(contentsOf: e.repo.appendingPathComponent("calculator.py"), encoding: .utf8)
        do {
            _ = try await e.o.apply(b)
            Issue.record("expected a refusal")
        } catch let error as PatchbeamError {
            #expect(error.code == .destinationDirty)
        }
        #expect(try String(contentsOf: e.repo.appendingPathComponent("calculator.py"), encoding: .utf8) == applied)
    }

    /// The JSON written before repairs had a queue position or run options.
    @Test func databaseFromBeforeTheQueueStillOpens() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("pb-queue-\(UUID().uuidString.prefix(8))")
        let paths = AppPaths(root: base)
        try paths.ensureExists()
        let id = UUID()
        do {
            let db = try SQLiteDatabase(path: paths.database.path)
            try db.execute("CREATE TABLE schema_version(version INTEGER NOT NULL);")
            for (index, sql) in CapsuleStore.migrations.enumerated() {
                try db.execute(sql)
                try db.run("INSERT INTO schema_version(version) VALUES (?)", [.int(Int64(index + 1))])
            }
            let json = """
            {"attemptCount":0,"createdAt":0,"id":"\(id.uuidString)","isScriptedProvider":true,"projectID":"\(UUID().uuidString)",
             "providerDisplayName":"Demo","providerID":"demo","repoDisplayName":"old","repoRoot":"/nowhere","sanitizedDiagnostic":"x",
             "sourceWasDirty":false,"status":"ready","title":"Old repair","updatedAt":0,"warnings":[]}
            """
            try db.run("INSERT INTO capsules(id, project_id, status, created_at, updated_at, json) VALUES (?,?,?,?,?,?)",
                       [.text(id.uuidString), .text("p"), .text("ready"), .double(0), .double(0), .text(json)])
        }
        let o = try await RepairOrchestrator(paths: paths, adapters: [DemoAgentAdapter()])
        let c = try #require(await o.capsule(id))
        #expect(c.title == "Old repair")
        #expect(!c.isWaiting)
        #expect(await o.queueState() == QueueState())
    }
}

private extension RepairOrchestrator {
    /// Tidies up the "crashed" orchestrator so its run doesn't outlive the test.
    func clearQueueAndStop(_ id: UUID) async throws {
        await clearQueue()
        try await stop(id)
        await waitUntilQueueIdle()
    }
}
