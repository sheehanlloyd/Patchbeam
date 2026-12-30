import Darwin
import Foundation

/// One request, one response. Blocking; used by the terminal tool.
public struct IPCClient: Sendable {
    public var location: IPCLocation
    public var timeout: Duration
    /// The only user the server may be. Changed only by tests.
    public var expectedUID: uid_t = geteuid()

    public init(location: IPCLocation, timeout: Duration = .seconds(30)) {
        self.location = location
        self.timeout = timeout
    }

    public func send(_ request: IPCRequest) throws(IPCError) -> IPCResponse {
        guard let payload = try? request.encoded() else { throw .malformed }
        guard payload.count <= IPCProtocol.maxFrameBytes else { throw .frameTooLarge }
        try location.verifyForConnect()
        let fd = try IPCSocket.make()
        defer { close(fd) }
        switch try IPCSocket.connect(fd, to: location.socket) {
        case 0: break
        case ECONNREFUSED, ENOENT: throw .notRunning
        case let code: throw .system("connect", code)
        }
        // Checked before any text is sent.
        try IPCSocket.requirePeer(fd, uid: expectedUID)
        let deadline = ContinuousClock.now + timeout
        var writeError: IPCError?
        // A busy server answers without reading, so look for a reply even if writing failed.
        do { try IPCSocket.write(IPCProtocol.frame(payload), to: fd, until: deadline) } catch { writeError = error }
        do {
            return try IPCResponse.decode(IPCSocket.readFrame(from: fd, until: deadline))
        } catch {
            throw writeError ?? error
        }
    }
}
