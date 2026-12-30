import Darwin
import Foundation
import PatchbeamCore

// The `patchbeam` terminal tool. Built as `patchbeam-helper` (the app binary is `Patchbeam` and
// macOS file systems ignore case) and shipped as Patchbeam.app/Contents/Helpers/patchbeam.

enum Exit: Int32 {
    case ok = 0, failed = 1, usage = 64, badData = 65, noInput = 66, notRunning = 69, tryAgain = 75, protocolError = 76, unsafe = 77
}

let usage = """
usage: patchbeam capture [file] [--repo <path>] [--replace]
       patchbeam open
       patchbeam status [--json]
       patchbeam --help | --version

capture  Put a log (a file, or piped text) into the Patchbeam intake and open it.
         It never starts a repair or approves a check.
         --repo <path>  select this repository (otherwise none is chosen for you)
         --replace      overwrite text already in the intake
open     Open the Patchbeam panel.
status   List repairs.

The app has to be running; this tool doesn't launch it.
exit codes: 0 ok, 1 refused, 64 usage, 65 unusable text, 66 can't read file,
            69 app not running, 75 try again, 76 version or protocol, 77 unsafe socket
"""

/// Text that came from the app, made safe to print on one line.
func printable(_ text: String) -> String {
    TerminalTextSanitizer.sanitize(text).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
}

func fail(_ message: String, _ code: Exit) -> Never {
    FileHandle.standardError.write(Data("patchbeam: \(message)\n".utf8))
    exit(code.rawValue)
}

/// The app's version, found next to the real executable even when run through a symlink.
func version() -> String {
    var size = UInt32(PATH_MAX)
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0, let real = realpath(&buffer, nil) else { return "development build" }
    defer { free(real) }
    let plist = URL(fileURLWithPath: String(cString: real)).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    let info = NSDictionary(contentsOf: plist)
    return info?["CFBundleShortVersionString"] as? String ?? "development build"
}

func readDiagnostic(file: String?) -> DiagnosticDraft {
    do {
        if let file, file != "-" {
            let url = URL(fileURLWithPath: file)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { fail("no such file: \(printable(file))", .noInput) }
            var info = stat()
            guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { fail("not a regular file (pipe it in instead): \(printable(file))", .noInput) }
            return try DiagnosticIntake.fromFile(url)
        }
        guard isatty(STDIN_FILENO) == 0 else { fail("nothing to capture: name a file or pipe text in", .usage) }
        var data = Data()
        while let chunk = try FileHandle.standardInput.read(upToCount: 64 * 1024), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= DiagnosticIntake.maxFileBytes else { fail("that's more than \(DiagnosticIntake.maxFileBytes / 1_000_000) MB; send just the failing part", .badData) }
        }
        if data.prefix(8192).contains(0) { fail("that looks like binary data, not a text log", .badData) }
        return try DiagnosticIntake.fromText(String(decoding: data, as: UTF8.self), sourceName: "Terminal")
    } catch let e as PatchbeamError {
        fail(e.message, e.code == .notFound ? .noInput : .badData)
    } catch {
        fail("couldn't read the input", .noInput)
    }
}

func send(_ request: IPCRequest) -> IPCResponse {
    do {
        let client = IPCClient(location: try IPCLocation.resolve(AppPaths.standard()))
        let response = try client.send(request)
        if let failure = response.failure {
            let code: Exit = switch failure {
            case .busy, .textPresent: .tryAgain
            case .emptyText: .badData
            case .badRequest: .protocolError
            case .badRepository, .unavailable: .failed
            }
            fail(printable(response.message ?? "Patchbeam refused the request."), code)
        }
        return response
    } catch {
        let code: Exit = switch error {
        case .notRunning: .notRunning
        case .unsafePath, .wrongPeer, .pathTooLong: .unsafe
        case .timedOut: .tryAgain
        case .malformed, .unsupportedVersion, .unknownOperation, .frameTooLarge: .protocolError
        default: .failed
        }
        fail(error.description, code)
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty else { fail("missing command\n\(usage)", .usage) }
let command = arguments.removeFirst()

switch command {
case "--help", "-h", "help":
    print(usage)
case "--version":
    print("patchbeam \(version())")
case "open":
    guard arguments.isEmpty else { fail("open takes no arguments", .usage) }
    _ = send(.open)
case "status":
    guard arguments.isEmpty || arguments == ["--json"] else { fail("status only takes --json", .usage) }
    let repairs = (send(.status).repairs ?? []).map {
        IPCRepair(title: printable($0.title), status: printable($0.status), repo: printable($0.repo))
    }
    if arguments.isEmpty {
        if repairs.isEmpty { print("No repairs.") }
        for r in repairs { print("\(r.status)  \(r.repo)  \(r.title)") }
    } else {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(repairs) else { fail("couldn't encode the list", .failed) }
        print(String(decoding: data, as: UTF8.self))
    }
case "capture":
    var file: String?
    var repo: String?
    var replace = false
    var options = true
    while !arguments.isEmpty {
        let argument = arguments.removeFirst()
        if options && argument == "--" {
            options = false
        } else if options && argument == "--replace" {
            replace = true
        } else if options && argument == "--repo" {
            guard !arguments.isEmpty, !arguments[0].isEmpty else { fail("--repo needs a path", .usage) }
            repo = URL(fileURLWithPath: arguments.removeFirst()).standardizedFileURL.path
        } else if options && argument.hasPrefix("-") && argument != "-" {
            fail("unknown option \(printable(argument))", .usage)
        } else {
            guard file == nil else { fail("capture takes one file", .usage) }
            file = argument
        }
    }
    let draft = readDiagnostic(file: file)
    let response = send(.capture(text: draft.text, repo: repo, replace: replace))
    if draft.truncated { print("Large log trimmed to its beginning and end.") }
    print(printable(response.message ?? "Sent to Patchbeam."))
default:
    fail("unknown command \(printable(command))\n\(usage)", .usage)
}
