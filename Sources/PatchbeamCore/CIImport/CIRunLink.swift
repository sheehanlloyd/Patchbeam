import Foundation

/// A link to a GitHub Actions run or job that the user pasted. The parser is deliberately
/// strict: every part that ends up in `gh`'s argv is checked against its own character set.
public struct CIRunLink: Sendable, Equatable {
    public var owner: String
    public var repo: String
    public var runID: UInt64
    public var attempt: UInt64?
    public var jobID: UInt64?

    public var repository: String { "\(owner)/\(repo)" }

    public static func parse(_ raw: String) throws -> CIRunLink {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        func bad(_ why: String) -> PatchbeamError {
            PatchbeamError(.ciBadLink, why, recovery: "Paste a link like https://github.com/owner/repo/actions/runs/123.")
        }
        guard !text.isEmpty, text.utf8.count <= 2000 else { throw bad("That isn't a GitHub Actions link.") }
        let scheme = "https://"
        guard text.lowercased().hasPrefix(scheme) else { throw bad("Only https links to github.com work.") }
        // Query and fragment are ignored (GitHub adds `?pr=1` and `#step:3:1`).
        let address = text.dropFirst(scheme.count).prefix { $0 != "?" && $0 != "#" }
        var parts = address.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        // Exact match, so `user@`, ports and lookalike hosts are all refused.
        guard parts.first?.lowercased() == "github.com" else { throw bad("Only links to github.com work.") }
        parts.removeFirst()
        if parts.last == "" { parts.removeLast() }

        guard parts.count >= 5, parts[2] == "actions", parts[3] == "runs" else {
            throw bad("That link isn't a GitHub Actions run or job.")
        }
        let owner = parts[0], repo = parts[1]
        guard isName(owner, limit: 39, extra: "-"), isName(repo, limit: 100, extra: "-._"), repo != ".", repo != ".." else {
            throw bad("The owner or repository name in that link isn't valid.")
        }
        func number(_ s: String) throws -> UInt64 {
            guard !s.isEmpty, s.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let n = UInt64(s), n > 0 else {
                throw bad("The run or job number in that link isn't valid.")
            }
            return n
        }
        var link = CIRunLink(owner: owner, repo: repo, runID: try number(parts[4]))
        var rest = parts.dropFirst(5)
        if rest.count >= 2, rest.first == "attempts" {
            link.attempt = try number(rest[rest.startIndex + 1])
            rest = rest.dropFirst(2)
        }
        if rest.count >= 2, rest.first == "job" {
            link.jobID = try number(rest[rest.startIndex + 1])
            rest = rest.dropFirst(2)
        }
        guard rest.isEmpty else { throw bad("That link has extra parts after the run or job.") }
        return link
    }

    /// ASCII letters, digits and `extra`; never a leading "-", which `gh` would read as a flag.
    private static func isName(_ s: String, limit: Int, extra: String) -> Bool {
        !s.isEmpty && s.utf8.count <= limit && !s.hasPrefix("-")
            && s.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || extra.unicodeScalars.contains($0)) }
    }
}
