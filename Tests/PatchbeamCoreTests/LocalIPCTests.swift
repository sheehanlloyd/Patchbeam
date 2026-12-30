import Darwin
import Foundation
import Testing
@testable import PatchbeamCore

/// Blocking socket calls run off the cooperative pool, which the server's handler needs.
private func offPool<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: body()) } }
}

private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [IPCRequest] = []
    func add(_ r: IPCRequest) { lock.withLock { list.append(r) } }
    var all: [IPCRequest] { lock.withLock { list } }
}

private struct Rig {
    let base: URL
    let location: IPCLocation
    let requests = Requests()

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("pb-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        location = try IPCLocation.resolve(AppPaths(root: base))
    }

    func server(_ options: IPCServer.Options = .init(), reply: IPCResponse? = nil) -> IPCServer {
        let requests = requests
        return IPCServer(location: location, options: options) { request in
            requests.add(request)
            return reply ?? .success("ok", repairs: request == .status ? [IPCRepair(title: "T\u{1B}[31mred\nline", status: "Not verified", repo: "r")] : nil)
        }
    }

    func send(_ request: IPCRequest) async -> Result<IPCResponse, IPCError> {
        let client = IPCClient(location: location, timeout: .seconds(10))
        return await offPool { Result { () throws(IPCError) in try client.send(request) } }
    }

    /// Writes raw bytes and returns the server's reply, or nil if it closed without one.
    func raw(_ bytes: Data, hangUp: Bool = true) async -> IPCResponse? {
        let path = location.socket
        return await offPool {
            guard let fd = try? IPCSocket.make() else { return nil }
            defer { close(fd) }
            guard (try? IPCSocket.connect(fd, to: path)) == 0 else { return nil }
            let deadline = ContinuousClock.now + .seconds(5)
            try? IPCSocket.write(bytes, to: fd, until: deadline)
            if hangUp { shutdown(fd, SHUT_WR) }
            guard let data = try? IPCSocket.readFrame(from: fd, until: deadline) else { return nil }
            return try? IPCResponse.decode(data)
        }
    }

    func mode(_ path: String) -> mode_t { (try? IPCLocation.info(path))?.st_mode ?? 0 }
    var socketExists: Bool { mode(location.socket) != 0 }
}

/// A socket file with nothing listening, as a crashed app leaves behind.
private func leaveStaleSocket(_ path: String) throws {
    let fd = try IPCSocket.make()
    defer { close(fd) }
    _ = try IPCSocket.withAddress(path) { bind(fd, $0, $1) }
}

private final class BundleToken {}

@Suite struct LocalIPCTests {
    @Test func roundTripsEveryOperation() async throws {
        let rig = try Rig()
        let server = rig.server()
        try server.start()
        defer { server.stop() }
        let big = String(repeating: "x/\n", count: DiagnosticIntake.maxBytes / 3)
        let all: [IPCRequest] = [.capture(text: big, repo: "/tmp/r", replace: true), .open, .status]
        for request in all {
            #expect(try await rig.send(request).get().failure == nil)
        }
        #expect(rig.requests.all == all)
    }

    @Test func refusesBadMessages() async throws {
        let rig = try Rig()
        let server = rig.server()
        try server.start()
        defer { server.stop() }
        let bad = [
            "not json", "[1]", #"{"op":"open"}"#, #"{"version":2,"op":"open"}"#, #"{"version":1,"op":"apply"}"#,
            #"{"version":1,"op":"open","extra":1}"#, #"{"version":1,"op":"capture"}"#,
            #"{"version":1,"op":"capture","text":7}"#, #"{"version":1,"op":"capture","text":"a","repo":"relative"}"#,
        ]
        for json in bad {
            #expect(await rig.raw(IPCProtocol.frame(Data(json.utf8)))?.failure == .badRequest, "\(json)")
        }
        // Oversized is refused from the length alone; empty frames too.
        #expect(await rig.raw(Data([0x7F, 0xFF, 0xFF, 0xFF]), hangUp: false)?.failure == .badRequest)
        #expect(await rig.raw(Data([0, 0, 0, 0]))?.failure == .badRequest)
        // Truncated header and truncated body.
        #expect(await rig.raw(Data([0, 0])) == nil)
        #expect(await rig.raw(Data([0, 0, 0, 50, 0x7B])) == nil)
        #expect(rig.requests.all.isEmpty)
        #expect(try await rig.send(.open).get().failure == nil)
    }

    @Test func refusesToSendAnOversizedRequest() async throws {
        let rig = try Rig()
        let server = rig.server()
        try server.start()
        defer { server.stop() }
        let text = String(repeating: "x", count: IPCProtocol.maxFrameBytes)
        #expect(await rig.send(.capture(text: text, repo: nil, replace: false)) == .failure(.frameTooLarge))
    }

    @Test func silentClientsTimeOutAndAreCapped() async throws {
        let rig = try Rig()
        var options = IPCServer.Options()
        options.maxConnections = 1
        options.readTimeout = .seconds(1)
        let server = rig.server(options)
        try server.start()
        defer { server.stop() }
        let silent = try IPCSocket.make()
        defer { close(silent) }
        #expect(try IPCSocket.connect(silent, to: rig.location.socket) == 0)
        #expect(try await rig.send(.open).get().failure == .busy)
        try await Task.sleep(for: .seconds(2))
        #expect(try await rig.send(.open).get().failure == nil)
    }

    @Test func servesConcurrentClients() async throws {
        let rig = try Rig()
        let server = rig.server()
        try server.start()
        defer { server.stop() }
        let ok = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<8 { group.addTask { (try? await rig.send(.status).get())?.failure == nil } }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(ok == 8)
    }

    @Test func socketIsPrivateAndRemovedOnStop() async throws {
        let rig = try Rig()
        try FileManager.default.createDirectory(atPath: rig.location.directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        let server = rig.server()
        try server.start()
        #expect(rig.mode(rig.location.directory) & 0o777 == 0o700)
        #expect(rig.mode(rig.location.socket) & 0o777 == 0o600)
        #expect(rig.mode(rig.location.socket) & S_IFMT == S_IFSOCK)
        chmod(rig.location.directory, 0o755)
        guard case .failure(.unsafePath) = await rig.send(.open) else { Issue.record("open folder accepted"); return }
        server.stop()
        #expect(!rig.socketExists)
        chmod(rig.location.directory, 0o700)
        #expect(await rig.send(.open) == .failure(.notRunning))
    }

    @Test func refusesASymlinkedDirectory() async throws {
        let rig = try Rig()
        let elsewhere = rig.base.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: rig.location.directory, withDestinationPath: elsewhere.path)
        #expect(throws: IPCError.self) { try rig.server().start() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
        guard case .failure(.unsafePath) = await rig.send(.open) else { Issue.record("link accepted"); return }
    }

    @Test func neverDeletesAFileOrLinkAtTheSocketPath() throws {
        let rig = try Rig()
        try rig.location.prepareDirectory()
        try Data("mine".utf8).write(to: URL(fileURLWithPath: rig.location.socket))
        #expect(throws: IPCError.self) { try rig.server().start() }
        #expect(try String(contentsOfFile: rig.location.socket, encoding: .utf8) == "mine")

        try FileManager.default.removeItem(atPath: rig.location.socket)
        let target = rig.base.appendingPathComponent("stale").path
        try leaveStaleSocket(target)
        try FileManager.default.createSymbolicLink(atPath: rig.location.socket, withDestinationPath: target)
        #expect(throws: IPCError.self) { try rig.server().start() }
        #expect(rig.mode(rig.location.socket) & S_IFMT == S_IFLNK)
        #expect(rig.mode(target) != 0)
    }

    @Test func replacesAStaleSocket() async throws {
        let rig = try Rig()
        try rig.location.prepareDirectory()
        try leaveStaleSocket(rig.location.socket)
        #expect(await rig.send(.open) == .failure(.notRunning))
        let server = rig.server()
        try server.start()
        defer { server.stop() }
        #expect(try await rig.send(.open).get().failure == nil)
    }

    @Test func doesNotStealALiveSocket() async throws {
        let rig = try Rig()
        let first = rig.server()
        try first.start()
        defer { first.stop() }
        let second = rig.server(reply: .failed(.unavailable, "second"))
        #expect(throws: IPCError.alreadyServing) { try second.start() }
        second.stop()
        #expect(try await rig.send(.open).get().failure == nil)
        // Even without the lock file, a socket that answers is left alone.
        try FileManager.default.removeItem(atPath: rig.location.lock)
        #expect(throws: IPCError.alreadyServing) { try second.start() }
        #expect(rig.socketExists)
    }

    @Test func checksThePeerOnBothSides() async throws {
        let rig = try Rig()
        var options = IPCServer.Options()
        options.allowedUID = geteuid() &+ 1
        let server = rig.server(options)
        try server.start()
        defer { server.stop() }
        #expect((try? await rig.send(.open).get()) == nil)
        #expect(rig.requests.all.isEmpty)
        var client = IPCClient(location: rig.location)
        client.expectedUID = geteuid() &+ 1
        #expect(throws: IPCError.wrongPeer) { try client.send(.open) }
    }

    @Test func longPathsFallBackOrFailClearly() throws {
        let long = AppPaths(root: URL(fileURLWithPath: "/tmp/" + String(repeating: "d", count: 120)))
        let location = try IPCLocation.resolve(long, temporaryDirectory: "/tmp/t/")
        #expect(location.directory.hasPrefix("/tmp/t/pb-"))
        #expect(location.root == nil)
        #expect(try IPCLocation.resolve(long, temporaryDirectory: "/tmp/t") == location)
        #expect(try IPCLocation.resolve(long).socket.utf8.count <= IPCLocation.maxPathBytes)
        #expect(throws: IPCError.pathTooLong) { try IPCLocation.resolve(long, temporaryDirectory: "/" + String(repeating: "t", count: 120)) }
        #expect(throws: IPCError.pathTooLong) { try IPCSocket.withAddress(long.root.path) { _, _ in } }
    }

    // MARK: The built tool

    private func tool(_ args: [String], home: URL, stdin: String = "") async throws -> (code: Int32, out: String, err: String) {
        let binary = Bundle(for: BundleToken.self).bundleURL.deletingLastPathComponent().appendingPathComponent("patchbeam-helper")
        let process = Process()
        process.executableURL = binary
        process.arguments = args
        process.environment = ["PATCHBEAM_HOME": home.path]
        process.currentDirectoryURL = home
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        return await offPool {
            let out = output.fileHandleForReading.readDataToEndOfFile()
            let err = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
        }
    }

    @Test func builtToolTalksToARealServer() async throws {
        let rig = try Rig()
        let away = try await tool(["open"], home: rig.base)
        #expect(away.code == 69 && away.err.contains("isn't running"))

        let server = rig.server()
        try server.start()
        defer { server.stop() }
        #expect(try await tool(["capture", "--repo", "sub"], home: rig.base, stdin: "\u{1B}[31mboom\u{1B}[0m\n").code == 0)
        try Data("from file\n".utf8).write(to: rig.base.appendingPathComponent("a.log"))
        #expect(try await tool(["capture", "a.log", "--replace"], home: rig.base).code == 0)
        #expect(try await tool(["open"], home: rig.base).code == 0)

        let status = try await tool(["status"], home: rig.base)
        #expect(status.code == 0 && status.out == "Not verified  r  Tred line\n")
        let json = try await tool(["status", "--json"], home: rig.base)
        #expect(try JSONDecoder().decode([IPCRepair].self, from: Data(json.out.utf8)).first?.title == "Tred line")

        guard case .capture(let text, let repo, false) = rig.requests.all.first else { Issue.record("no capture"); return }
        #expect(text == "boom")
        #expect(repo?.hasPrefix("/") == true && repo?.hasSuffix("/sub") == true)
        #expect(rig.requests.all.dropFirst().first == .capture(text: "from file", repo: nil, replace: true))
    }

    @Test func builtToolExitCodes() async throws {
        let rig = try Rig()
        #expect(try await tool(["--help"], home: rig.base).code == 0)
        #expect(try await tool(["--version"], home: rig.base).out.hasPrefix("patchbeam "))
        #expect(try await tool(["apply"], home: rig.base).code == 64)
        #expect(try await tool(["capture", "--yes"], home: rig.base).code == 64)
        #expect(try await tool(["capture", "missing.log"], home: rig.base).code == 66)
        #expect(try await tool(["capture"], home: rig.base, stdin: "  \n").code == 65)

        let server = rig.server(reply: .failed(.textPresent, "left\u{1B}]0;x\u{7} alone"))
        try server.start()
        defer { server.stop() }
        let refused = try await tool(["capture"], home: rig.base, stdin: "new")
        #expect(refused.code == 75 && refused.err == "patchbeam: left alone\n")
    }
}
