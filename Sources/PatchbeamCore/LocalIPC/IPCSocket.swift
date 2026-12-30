import CryptoKit
import Darwin
import Foundation

/// Where the socket lives, and the checks that keep it private to one user.
public struct IPCLocation: Sendable, Equatable {
    /// `sockaddr_un.sun_path` holds 104 bytes including the terminator.
    public static let maxPathBytes = 103

    public var directory: String
    /// Set when the socket is under the data folder, which is then checked as well.
    public var root: String?
    public var socket: String { directory + "/app.sock" }
    public var lock: String { directory + "/app.lock" }

    public init(directory: String, root: String? = nil) {
        self.directory = directory
        self.root = root
    }

    /// `<data folder>/ipc`, or a short folder in the per-user temp directory when that path is too long.
    public static func resolve(_ paths: AppPaths, temporaryDirectory: String? = nil) throws(IPCError) -> IPCLocation {
        let root = paths.root.path
        let preferred = IPCLocation(directory: root + "/ipc", root: root)
        if preferred.socket.utf8.count <= maxPathBytes { return preferred }
        guard var base = temporaryDirectory ?? userTemporaryDirectory() else { throw .pathTooLong }
        while base.hasSuffix("/") { base.removeLast() }
        // Stable across processes, so the app and the tool agree.
        let digest = SHA256.hash(data: Data(root.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let fallback = IPCLocation(directory: base + "/pb-" + digest)
        guard fallback.socket.utf8.count <= maxPathBytes else { throw .pathTooLong }
        return fallback
    }

    private static func userTemporaryDirectory() -> String? {
        var buffer = [CChar](repeating: 0, count: 1024)
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard n > 0, n <= buffer.count else { return nil }
        return String(decoding: buffer.prefix(n - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// `lstat`, so a symlink is seen as a symlink. Nil when nothing is there.
    static func info(_ path: String) throws(IPCError) -> stat? {
        var s = stat()
        if lstat(path, &s) == 0 { return s }
        if errno == ENOENT { return nil }
        throw .system("lstat", errno)
    }

    static func requireOwnDirectory(_ s: stat, _ what: String) throws(IPCError) {
        guard s.st_mode & S_IFMT == S_IFDIR else { throw .unsafePath("\(what) is a link or not a folder") }
        guard s.st_uid == geteuid() else { throw .unsafePath("\(what) belongs to another user") }
    }

    /// Server side: creates the folders if needed and makes the socket folder owner-only.
    func prepareDirectory() throws(IPCError) {
        if let root {
            try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
            guard let s = try Self.info(root) else { throw .unsafePath("the data folder couldn't be created") }
            try Self.requireOwnDirectory(s, "the data folder")
        }
        if mkdir(directory, 0o700) != 0, errno != EEXIST { throw .system("mkdir", errno) }
        guard let s = try Self.info(directory) else { throw .unsafePath("the socket folder disappeared") }
        try Self.requireOwnDirectory(s, "the socket folder")
        if s.st_mode & 0o777 != 0o700, chmod(directory, 0o700) != 0 { throw .system("chmod", errno) }
    }

    /// Client side: changes nothing, and refuses anything another user could have set up.
    func verifyForConnect() throws(IPCError) {
        if let root {
            guard let s = try Self.info(root) else { throw .notRunning }
            try Self.requireOwnDirectory(s, "the data folder")
        }
        guard let dir = try Self.info(directory) else { throw .notRunning }
        try Self.requireOwnDirectory(dir, "the socket folder")
        guard dir.st_mode & 0o077 == 0 else { throw .unsafePath("the socket folder is open to other users") }
        guard let sock = try Self.info(socket) else { throw .notRunning }
        guard sock.st_mode & S_IFMT == S_IFSOCK else { throw .unsafePath("the socket path isn't a socket") }
        guard sock.st_uid == geteuid() else { throw .unsafePath("the socket belongs to another user") }
    }
}

/// Small wrappers over the socket calls. Every read and write works against one overall deadline,
/// so a peer that stalls or trickles bytes can't hold a connection open.
enum IPCSocket {
    static func make() throws(IPCError) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system("socket", errno) }
        configure(fd)
        return fd
    }

    static func configure(_ fd: Int32) {
        var on: Int32 = 1
        // A vanished peer is an error code, not a SIGPIPE that kills the app.
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    }

    static func withAddress<R>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) throws(IPCError) -> R {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count <= IPCLocation.maxPathBytes, !bytes.contains(0) else { throw .pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// Returns 0, or the `errno` from `connect`.
    static func connect(_ fd: Int32, to path: String) throws(IPCError) -> Int32 {
        try withAddress(path) { Darwin.connect(fd, $0, $1) == 0 ? 0 : errno }
    }

    static func requirePeer(_ fd: Int32, uid expected: uid_t) throws(IPCError) {
        var uid = uid_t.max
        var gid = gid_t.max
        guard getpeereid(fd, &uid, &gid) == 0, uid == expected else { throw .wrongPeer }
    }

    private static func wait(_ fd: Int32, _ events: Int32, until deadline: ContinuousClock.Instant) throws(IPCError) {
        while true {
            let left = deadline - .now
            guard left > .zero else { throw .timedOut }
            let ms = left.components.seconds * 1000 + left.components.attoseconds / 1_000_000_000_000_000
            var p = pollfd(fd: fd, events: Int16(events), revents: 0)
            let n = poll(&p, 1, Int32(clamping: max(ms, 1)))
            if n > 0 { return }
            if n < 0, errno != EINTR { throw .system("poll", errno) }
        }
    }

    static func write(_ data: Data, to fd: Int32, until deadline: ContinuousClock.Instant) throws(IPCError) {
        let bytes = [UInt8](data)
        var sent = 0
        while sent < bytes.count {
            try wait(fd, POLLOUT, until: deadline)
            let n = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress?.advanced(by: sent), bytes.count - sent) }
            if n > 0 { sent += n } else if n < 0, errno != EAGAIN, errno != EINTR { throw .disconnected }
        }
    }

    private static func read(_ count: Int, from fd: Int32, until deadline: ContinuousClock.Instant) throws(IPCError) -> Data {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < count {
            try wait(fd, POLLIN, until: deadline)
            let want = min(chunk.count, count - data.count)
            let n = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, want) }
            if n > 0 { data.append(contentsOf: chunk[0..<n]) } else if n == 0 || (errno != EAGAIN && errno != EINTR) { throw .disconnected }
        }
        return data
    }

    /// Reads one frame. The length is checked before anything that size is collected.
    static func readFrame(from fd: Int32, until deadline: ContinuousClock.Instant) throws(IPCError) -> Data {
        let length = try read(4, from: fd, until: deadline).reduce(0) { $0 << 8 | Int($1) }
        guard length > 0 else { throw .malformed }
        guard length <= IPCProtocol.maxFrameBytes else { throw .frameTooLarge }
        return try read(length, from: fd, until: deadline)
    }
}
