import Foundation

/// The terminal helper's wire format: a 4-byte big-endian length, then one JSON object.
/// One request and one response per connection.
public enum IPCProtocol {
    public static let version = 1
    /// Sanitized diagnostics are at most `DiagnosticIntake.maxBytes`, and JSON escaping can
    /// roughly double them, so 1 MiB leaves plenty of room without accepting huge frames.
    public static let maxFrameBytes = 1 << 20
    public static let maxRepairs = 50

    public static func frame(_ payload: Data) -> Data {
        var length = UInt32(payload.count).bigEndian
        var data = withUnsafeBytes(of: &length) { Data($0) }
        data.append(payload)
        return data
    }
}

/// Everything a client can ask for. None of these runs, applies, approves, discards or reads a file.
public enum IPCRequest: Sendable, Equatable {
    case capture(text: String, repo: String?, replace: Bool)
    case open
    case status

    private struct Wire: Codable {
        enum Op: String, Codable { case capture, open, status }
        var version: Int
        var op: Op
        var text: String?
        var repo: String?
        var replace: Bool?
    }

    public func encoded() throws -> Data {
        let wire: Wire = switch self {
        case .capture(let text, let repo, let replace): Wire(version: IPCProtocol.version, op: .capture, text: text, repo: repo, replace: replace)
        case .open: Wire(version: IPCProtocol.version, op: .open)
        case .status: Wire(version: IPCProtocol.version, op: .status)
        }
        return try JSONEncoder().encode(wire)
    }

    /// Strict: an unknown version, operation or field is refused rather than ignored.
    public static func decode(_ data: Data) throws(IPCError) -> IPCRequest {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .malformed }
        guard let version = object["version"] as? Int else { throw .malformed }
        guard version == IPCProtocol.version else { throw .unsupportedVersion }
        guard let name = object["op"] as? String else { throw .malformed }
        guard let op = Wire.Op(rawValue: name) else { throw .unknownOperation }
        let allowed: Set<String> = op == .capture ? ["version", "op", "text", "repo", "replace"] : ["version", "op"]
        guard Set(object.keys).isSubset(of: allowed), let wire = try? JSONDecoder().decode(Wire.self, from: data) else { throw .malformed }
        switch op {
        case .open: return .open
        case .status: return .status
        case .capture:
            guard let text = wire.text else { throw .malformed }
            if let repo = wire.repo, !repo.hasPrefix("/") || repo.contains("\0") { throw .malformed }
            return .capture(text: text, repo: wire.repo, replace: wire.replace ?? false)
        }
    }
}

public struct IPCRepair: Codable, Sendable, Equatable {
    public var title: String
    public var status: String
    public var repo: String

    public init(title: String, status: String, repo: String) {
        self.title = title
        self.status = status
        self.repo = repo
    }
}

public struct IPCResponse: Codable, Sendable, Equatable {
    public enum Failure: String, Codable, Sendable {
        /// The request couldn't be understood.
        case badRequest
        /// Try again later, or with `--replace`.
        case busy, textPresent
        case badRepository, emptyText, unavailable
    }

    public var version: Int
    public var failure: Failure?
    public var message: String?
    public var repairs: [IPCRepair]?

    public static func success(_ message: String? = nil, repairs: [IPCRepair]? = nil) -> IPCResponse {
        IPCResponse(version: IPCProtocol.version, failure: nil, message: message, repairs: repairs)
    }

    public static func failed(_ failure: Failure, _ message: String) -> IPCResponse {
        IPCResponse(version: IPCProtocol.version, failure: failure, message: message, repairs: nil)
    }

    public static func decode(_ data: Data) throws(IPCError) -> IPCResponse {
        guard let response = try? JSONDecoder().decode(IPCResponse.self, from: data) else { throw .malformed }
        guard response.version == IPCProtocol.version else { throw .unsupportedVersion }
        return response
    }
}

public enum IPCError: Error, Sendable, Equatable, CustomStringConvertible {
    case notRunning
    case alreadyServing
    case unsafePath(String)
    case pathTooLong
    case wrongPeer
    case timedOut
    case disconnected
    case frameTooLarge
    case malformed
    case unsupportedVersion
    case unknownOperation
    case system(String, Int32)

    public var description: String {
        switch self {
        case .notRunning: "Patchbeam isn't running. Open the app, then try again."
        case .alreadyServing: "Another copy of Patchbeam is already listening."
        case .unsafePath(let why): "Refusing to use the Patchbeam socket: \(why)."
        case .pathTooLong: "The Patchbeam socket path is too long for macOS."
        case .wrongPeer: "The other end of the socket belongs to a different user."
        case .timedOut: "Patchbeam didn't answer in time. Check the app before trying again."
        case .disconnected: "The connection closed early."
        case .frameTooLarge: "That message is too large."
        case .malformed: "That message couldn't be understood."
        case .unsupportedVersion: "The app and the terminal tool are different versions. Use the tool inside the app you're running."
        case .unknownOperation: "Unknown operation."
        case .system(let call, let code): "\(call) failed: \(String(cString: strerror(code)))."
        }
    }
}
