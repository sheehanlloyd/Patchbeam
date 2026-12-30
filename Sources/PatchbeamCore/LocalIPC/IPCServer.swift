import Darwin
import Foundation

/// Listens on the private socket and hands each decoded request to `handler`.
public final class IPCServer: @unchecked Sendable {
    public struct Options: Sendable {
        public var readTimeout: Duration = .seconds(5)
        public var writeTimeout: Duration = .seconds(5)
        public var maxConnections = 8
        /// The only user allowed to connect. Changed only by tests.
        public var allowedUID: uid_t = geteuid()
        public init() {}
    }

    public typealias Handler = @Sendable (IPCRequest) async -> IPCResponse

    public let location: IPCLocation
    private let options: Options
    private let handler: Handler
    private let queue = DispatchQueue(label: "app.patchbeam.ipc", attributes: .concurrent)
    private let lock = NSLock()
    // Guarded by `lock`.
    private var connections = 0
    private var source: (any DispatchSourceRead)?
    private var lockFD: Int32 = -1
    private var inode: ino_t = 0

    public init(location: IPCLocation, options: Options = Options(), handler: @escaping Handler) {
        self.location = location
        self.options = options
        self.handler = handler
    }

    public func start() throws(IPCError) {
        lock.lock()
        defer { lock.unlock() }
        guard source == nil else { return }
        try location.prepareDirectory()

        // Held for as long as we serve, so two instances can't both decide a socket is stale.
        let held = open(location.lock, O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard held >= 0 else { throw errno == EWOULDBLOCK ? .alreadyServing : .system("open lock", errno) }
        var listener: Int32 = -1
        var started = false
        defer {
            if !started {
                if listener >= 0 { close(listener) }
                close(held)
            }
        }

        try removeStaleSocket()
        listener = try IPCSocket.make()
        let bound = try IPCSocket.withAddress(location.socket) { bind(listener, $0, $1) == 0 ? 0 : errno }
        guard bound == 0 else { throw .system("bind", bound) }
        guard chmod(location.socket, 0o600) == 0, listen(listener, 16) == 0 else {
            let code = errno
            unlink(location.socket)
            throw .system("listen", code)
        }
        inode = try IPCLocation.info(location.socket)?.st_ino ?? 0
        lockFD = held

        let fd = listener
        let accepting = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        accepting.setEventHandler { [weak self] in self?.acceptPending(fd) }
        accepting.setCancelHandler { close(fd) }
        accepting.resume()
        source = accepting
        started = true
    }

    /// Removes our own socket and nothing else.
    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard let source else { return }
        self.source = nil
        source.cancel()
        if let s = try? IPCLocation.info(location.socket), s.st_mode & S_IFMT == S_IFSOCK, s.st_ino == inode {
            unlink(location.socket)
        }
        close(lockFD)
        lockFD = -1
    }

    deinit { stop() }

    /// Deletes a leftover socket only if it is a socket, ours, and nothing answers on it.
    private func removeStaleSocket() throws(IPCError) {
        guard let s = try IPCLocation.info(location.socket) else { return }
        guard s.st_mode & S_IFMT == S_IFSOCK else { throw .unsafePath("something that isn't a socket is in the way") }
        guard s.st_uid == geteuid() else { throw .unsafePath("the socket belongs to another user") }
        let probe = try IPCSocket.make()
        defer { close(probe) }
        switch try IPCSocket.connect(probe, to: location.socket) {
        case 0: throw .alreadyServing
        case ECONNREFUSED:
            guard unlink(location.socket) == 0 else { throw .system("unlink", errno) }
        case ENOENT: return
        case let code: throw .system("connect", code)
        }
    }

    private func acceptPending(_ listener: Int32) {
        while true {
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { return }
            IPCSocket.configure(fd)
            guard (try? IPCSocket.requirePeer(fd, uid: options.allowedUID)) != nil else { close(fd); continue }
            let accepted = lock.withLock {
                if connections >= options.maxConnections { return false }
                connections += 1
                return true
            }
            guard accepted else {
                // A few bytes into an empty socket buffer: this can't block the accept loop.
                send(.failed(.busy, "Patchbeam is busy. Try again in a moment."), to: fd)
                close(fd)
                continue
            }
            queue.async { self.serve(fd) }
        }
    }

    private func serve(_ fd: Int32) {
        let request: IPCRequest
        do {
            request = try IPCRequest.decode(IPCSocket.readFrame(from: fd, until: .now + options.readTimeout))
        } catch {
            // A silent or vanished client gets nothing; a bad message is told why.
            if error != .timedOut && error != .disconnected { send(.failed(.badRequest, error.description), to: fd) }
            finish(fd)
            return
        }
        Task {
            let response = await handler(request)
            queue.async {
                self.send(response, to: fd)
                self.finish(fd)
            }
        }
    }

    private func send(_ response: IPCResponse, to fd: Int32) {
        guard let payload = try? JSONEncoder().encode(response) else { return }
        try? IPCSocket.write(IPCProtocol.frame(payload), to: fd, until: .now + options.writeTimeout)
    }

    private func finish(_ fd: Int32) {
        close(fd)
        lock.withLock { connections -= 1 }
    }
}
