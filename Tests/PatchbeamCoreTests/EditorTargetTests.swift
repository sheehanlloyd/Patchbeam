import Foundation
import Testing
@testable import PatchbeamCore

@Suite("Editor targets")
struct EditorTargetTests {
    private func parse(_ diff: String) -> [EditorTarget] { EditorTarget.parse(unifiedDiff: Data(diff.utf8)) }

    private func numbered(_ count: Int) -> String { (1...count).map { "line \($0)\n" }.joined() }

    @Test func realGitDiffCoversEditsNewDeletedRenamedAndBinaryFiles() async throws {
        let repo = try await TempRepo.make(files: [
            "multi hunk.txt": numbered(40),
            "removal.txt": numbered(10),
            "gone.txt": "bye\n",
            "emptied.txt": "a\nb\n",
            "old name.txt": numbered(12),
            "moved.txt": "unchanged contents\n",
            "blob.bin": "\u{0}\u{1}",
        ])
        let base = try await repo.head()
        try repo.write("multi hunk.txt", numbered(40).replacingOccurrences(of: "line 9\n", with: "nine\n")
            .replacingOccurrences(of: "line 30\n", with: "thirty\n"))
        try repo.write("removal.txt", numbered(10).replacingOccurrences(of: "line 6\n", with: ""))
        try repo.write("emptied.txt", "")
        try FileManager.default.removeItem(at: repo.root.appendingPathComponent("gone.txt"))
        try FileManager.default.moveItem(at: repo.root.appendingPathComponent("old name.txt"),
                                         to: repo.root.appendingPathComponent("new näme.txt"))
        try repo.write("new näme.txt", numbered(12).replacingOccurrences(of: "line 11\n", with: "eleven\n"))
        try FileManager.default.moveItem(at: repo.root.appendingPathComponent("moved.txt"),
                                         to: repo.root.appendingPathComponent("moved here.txt"))
        try repo.write("dir with space/added ü.py", "++ looks like a header\nx\n")
        try repo.write("blob.bin", "\u{0}\u{2}")

        let patch = try await DiffService(git: repo.git)
            .snapshot(worktree: repo.root, baseCommit: base, outputDirectory: repo.paths.root).artifact
        let lines = Dictionary(uniqueKeysWithValues: EditorTarget.targets(for: patch).map { ($0.path, $0.line) })
        #expect(lines == [
            "multi hunk.txt": 9,
            "removal.txt": 6,
            "emptied.txt": 1,
            "new näme.txt": 11,
            "moved here.txt": nil,
            "dir with space/added ü.py": 1,
            "blob.bin": nil,
        ])
    }

    @Test func realGitDiffWithOctalQuotedPaths() async throws {
        let name = "caf\u{e9} \"x\"\ty.txt"
        let repo = try await TempRepo.make(files: [name: "a\nb\n", "ü.bin": "\u{0}"])
        try repo.write(name, "a\nB\n")
        try repo.write("ü.bin", "\u{0}\u{1}")
        // Git's default quoting, unlike GitClient, escapes non-ASCII bytes as octal.
        let diff = try await repo.git.checked(["-c", "core.quotepath=true", "diff"], in: repo.root)
        #expect(diff.contains("\\303"))
        let targets = parse(diff)
        #expect(targets.map { $0.path.precomposedStringWithCanonicalMapping }.sorted() == [name, "ü.bin"])
        #expect(targets.first { $0.path.hasSuffix(".txt") }?.line == 2)
    }

    @Test func handWrittenEdgeCases() {
        #expect(parse("").isEmpty)
        #expect(parse("diff --git i/a b.txt w/a b.txt\n--- i/a b.txt\t\n+++ w/a b.txt\t\n@@ -1 +1 @@\n-x\n+y\n")
            == [EditorTarget(path: "a b.txt", line: 1)])
        #expect(parse("diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -5,2 +4,0 @@\n-a\n-b\n") == [EditorTarget(path: "x", line: 5)])
        #expect(parse("diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -broken +@@\n+y\n") == [EditorTarget(path: "x")])
    }

    @Test func argumentsKeepSpacesAndLeadingDashesAsSingleAbsoluteArguments() async throws {
        let repo = try await TempRepo.make(files: ["a b.txt": "x\n", "-rf": "x\n", "--help.txt": "x\n"])
        let targets = [EditorTarget(path: "a b.txt", line: 3, column: 2), EditorTarget(path: "-rf", line: 1), EditorTarget(path: "--help.txt")]
        let root = repo.root.path
        let files = ["\(root)/a b.txt:3:2", "\(root)/-rf:1", "\(root)/--help.txt"]
        #expect(EditorCommandLine.vsCode.arguments(folder: repo.root, targets: targets) == [root, "--goto"] + files)
        #expect(EditorCommandLine.cursor.arguments(folder: repo.root, targets: targets) == [root, "--goto"] + files)
        #expect(EditorCommandLine.zed.arguments(folder: repo.root, targets: targets) == [root] + files)
        #expect(EditorCommandLine.vsCode.arguments(folder: repo.root, targets: []) == [root])
    }

    @Test func pathsThatLeaveTheWorktreeAreDropped() async throws {
        let repo = try await TempRepo.make(files: ["ok.txt": "x\n", "sub/in.txt": "x\n"])
        let outside = repo.root.deletingLastPathComponent().appendingPathComponent("outside.txt")
        try Data("secret".utf8).write(to: outside)
        let fm = FileManager.default
        try fm.createSymbolicLink(at: repo.root.appendingPathComponent("file-link"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: repo.root.appendingPathComponent("dir-link"), withDestinationURL: repo.root.deletingLastPathComponent())
        try fm.createSymbolicLink(at: repo.root.appendingPathComponent("dangling"),
                                  withDestinationURL: repo.root.deletingLastPathComponent().appendingPathComponent("nothing"))

        let hostile = ["../outside.txt", "sub/../../outside.txt", "dir-link/../ok.txt", outside.path, "file-link",
                       "dir-link/outside.txt", "dangling", "missing.txt", "sub", ""]
        let targets = (hostile + ["ok.txt", "sub/in.txt"]).map { EditorTarget(path: $0, line: 1) }
        #expect(EditorTarget.contained(targets, in: repo.root).map(\.path) == ["ok.txt", "sub/in.txt"])
        #expect(EditorCommandLine.zed.arguments(folder: repo.root, targets: targets).count == 3)
    }

    @Test func toolsAreLocatedInsideTheAppBundle() {
        let app = URL(fileURLWithPath: "/Applications/My Editor.app")
        #expect(EditorCommandLine(bundleID: "com.apple.dt.Xcode") == nil)
        #expect(EditorCommandLine(bundleID: "dev.zed.Zed")?.executable(inApp: app).path == "/Applications/My Editor.app/Contents/MacOS/cli")
        #expect(EditorCommandLine.vsCode.executable(inApp: app).path.hasSuffix("Contents/Resources/app/bin/code"))
        #expect(EditorCommandLine.cursor.executable(inApp: app).path.hasSuffix("Contents/Resources/app/bin/cursor"))
    }
}
