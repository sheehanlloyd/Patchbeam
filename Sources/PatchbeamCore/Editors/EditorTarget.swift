import Foundation

/// A file to show in the user's editor, with the first changed line of its new version when known.
public struct EditorTarget: Sendable, Equatable {
    /// Relative to the worktree root.
    public var path: String
    public var line: Int?
    public var column: Int?

    public init(path: String, line: Int? = nil, column: Int? = nil) {
        self.path = path
        self.line = line
        self.column = column
    }

    /// The patch's files that still exist, each with its first changed line from the stored diff.
    public static func targets(for patch: PatchArtifact) -> [EditorTarget] {
        let diff = (try? Data(contentsOf: URL(fileURLWithPath: patch.diffPath))) ?? Data()
        let lines = Dictionary(parse(unifiedDiff: diff).map { ($0.path, $0.line) }, uniquingKeysWith: { first, _ in first })
        return patch.changedFiles.filter { $0.kind != .deleted }.map { EditorTarget(path: $0.path, line: lines[$0.path] ?? nil) }
    }

    /// Reads `git diff` output. Deleted files are left out; binary files and pure renames have no line.
    /// The first changed line is the first `+` line, or where the first removed line used to be.
    public static func parse(unifiedDiff: Data) -> [EditorTarget] {
        var targets: [EditorTarget] = []
        var path: String?
        var line: Int?
        var deleted = false
        var oldLeft = 0, newLeft = 0, next = 0

        func flush() {
            if let path, !deleted { targets.append(EditorTarget(path: path, line: line)) }
            path = nil
            line = nil
            deleted = false
        }

        for raw in unifiedDiff.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
            // Inside a hunk the header's counts decide what is content, so "+++ x" there is just an added line.
            if oldLeft > 0 || newLeft > 0 {
                switch raw.first {
                case UInt8(ascii: "+"):
                    if line == nil { line = next }
                    next += 1
                    newLeft -= 1
                case UInt8(ascii: "-"):
                    if line == nil { line = next }
                    oldLeft -= 1
                case UInt8(ascii: "\\"):  // "\ No newline at end of file"
                    break
                default:
                    next += 1
                    oldLeft -= 1
                    newLeft -= 1
                }
                continue
            }
            let text = String(decoding: raw, as: UTF8.self)
            if text.hasPrefix("diff --git ") {
                flush()
                path = headerPath(Array(raw.dropFirst("diff --git ".count)))
            } else if text.hasPrefix("rename to ") {
                path = name(raw.dropFirst("rename to ".count))
            } else if text.hasPrefix("copy to ") {
                path = name(raw.dropFirst("copy to ".count))
            } else if text.hasPrefix("deleted file mode ") {
                deleted = true
            } else if text.hasPrefix("+++ ") {
                if text == "+++ /dev/null" { deleted = true } else { path = stripPrefix(name(raw.dropFirst(4))) }
            } else if text.hasPrefix("@@ -") {
                // "@@ -a[,b] +c[,d] @@"
                let fields = text.split(separator: " ")
                guard fields.count >= 3, let old = range(fields[1]), let new = range(fields[2]) else { continue }
                oldLeft = old.count
                newLeft = new.count
                // An empty new side names the line *before* the removal.
                next = new.count == 0 ? new.start + 1 : new.start
            }
        }
        flush()
        return targets
    }

    private static func range(_ field: Substring) -> (start: Int, count: Int)? {
        let parts = field.dropFirst().split(separator: ",")
        guard let first = parts.first, let start = Int(first), start >= 0, start < Int32.max else { return nil }
        guard parts.count > 1 else { return (start, 1) }
        guard let count = Int(parts[1]), count >= 0, count < Int32.max else { return nil }
        return (start, count)
    }

    /// The new path on a "diff --git a/x b/y" line. Unquoted names with spaces are only unambiguous
    /// when both sides match; renames are read from their "rename to" line instead.
    private static func headerPath(_ bytes: [UInt8]) -> String? {
        let quote = UInt8(ascii: "\""), space = UInt8(ascii: " ")
        if bytes.last == quote {
            // The new side is quoted: it starts at the last unescaped ` "`.
            guard let start = bytes.indices.dropLast().last(where: { bytes[$0] == quote && $0 > 0 && bytes[$0 - 1] == space }) else { return nil }
            return stripPrefix(name(bytes[start...]))
        }
        let middle = bytes.count / 2
        guard bytes.count % 2 == 1, bytes[middle] == space else { return nil }
        let old = stripPrefix(name(bytes[..<middle])), new = stripPrefix(name(bytes[(middle + 1)...]))
        return old == new ? new : nil
    }

    /// Drops the "a/" or "b/" (or "i/", "w/" with `diff.mnemonicPrefix`) component.
    private static func stripPrefix(_ path: String) -> String {
        guard let slash = path.utf8.firstIndex(of: UInt8(ascii: "/")) else { return path }
        return String(decoding: path.utf8[path.utf8.index(after: slash)...], as: UTF8.self)
    }

    /// Decodes a diff file name: either C-style quoted (with octal bytes) or literal up to a tab.
    private static func name(_ bytes: some Collection<UInt8>) -> String {
        var rest = ArraySlice(Array(bytes))
        guard rest.first == UInt8(ascii: "\"") else {
            return String(decoding: rest.prefix { $0 != UInt8(ascii: "\t") }, as: UTF8.self)
        }
        rest = rest.dropFirst()
        var out: [UInt8] = []
        let escapes: [UInt8: UInt8] = [UInt8(ascii: "a"): 7, UInt8(ascii: "b"): 8, UInt8(ascii: "t"): 9, UInt8(ascii: "n"): 10,
                                       UInt8(ascii: "v"): 11, UInt8(ascii: "f"): 12, UInt8(ascii: "r"): 13]
        let octal = UInt8(ascii: "0")...UInt8(ascii: "7")
        while let byte = rest.popFirst(), byte != UInt8(ascii: "\"") {
            guard byte == UInt8(ascii: "\\"), let escaped = rest.popFirst() else { out.append(byte); continue }
            if octal.contains(escaped) {
                var value = Int(escaped - octal.lowerBound)
                for _ in 0..<2 {
                    guard let digit = rest.first, octal.contains(digit) else { break }
                    value = value * 8 + Int(digit - octal.lowerBound)
                    rest = rest.dropFirst()
                }
                out.append(UInt8(truncatingIfNeeded: value))
            } else {
                out.append(escapes[escaped] ?? escaped)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Only existing files that resolve inside `folder`; `..`, absolute paths and escaping symlinks are dropped.
    public static func contained(_ targets: [EditorTarget], in folder: URL) -> [EditorTarget] {
        targets.filter { target in
            guard !target.path.isEmpty, !target.path.hasPrefix("/"),
                  !target.path.split(separator: "/").contains("..") else { return false }
            let url = folder.appendingPathComponent(target.path)
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
                && PathSafety.isContained(url, in: folder)
        }
    }
}

/// The command-line tool bundled inside an editor app, and the arguments that open files at a line.
public enum EditorCommandLine: Sendable, CaseIterable {
    case vsCode, cursor, zed

    public init?(bundleID: String) {
        switch bundleID {
        case "com.microsoft.VSCode": self = .vsCode
        case "com.todesktop.230313mzl4w4u92": self = .cursor
        case "dev.zed.Zed": self = .zed
        default: return nil
        }
    }

    public func executable(inApp app: URL) -> URL {
        switch self {
        case .vsCode: app.appendingPathComponent("Contents/Resources/app/bin/code")
        case .cursor: app.appendingPathComponent("Contents/Resources/app/bin/cursor")
        case .zed: app.appendingPathComponent("Contents/MacOS/cli")
        }
    }

    /// An argv array (never a shell string). Every path is absolute, so none can be read as an option.
    public func arguments(folder: URL, targets: [EditorTarget]) -> [String] {
        let files = EditorTarget.contained(targets, in: folder).map { target in
            var spec = folder.appendingPathComponent(target.path).path
            if let line = target.line {
                spec += ":\(line)"
                if let column = target.column { spec += ":\(column)" }
            }
            return spec
        }
        if files.isEmpty { return [folder.path] }
        switch self {
        case .vsCode, .cursor: return [folder.path, "--goto"] + files
        case .zed: return [folder.path] + files
        }
    }
}
