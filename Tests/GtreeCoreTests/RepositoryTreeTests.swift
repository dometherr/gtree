import Foundation
import Testing
@testable import GtreeCore

extension GitServiceTests {
    @Test func browseBranchFilesWithoutCheckout() async throws {
        let git = GitService()
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("gtree-tree-" + UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        #expect(try await git.overview(directory).headCommit == nil)

        let folder = directory.appendingPathComponent("src/nested")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let unchanged = directory.appendingPathComponent("README.md")
        let changed = folder.appendingPathComponent("file with spaces.txt")
        let unusual = folder.appendingPathComponent("tabs\tand\nnewline.txt")
        try "unchanged\n".write(to: unchanged, atomically: true, encoding: .utf8)
        try "main version\n".write(to: changed, atomically: true, encoding: .utf8)
        try "unusual path\n".write(to: unusual, atomically: true, encoding: .utf8)
        try Data([0, 255, 3]).write(to: directory.appendingPathComponent("binary.dat"))
        try Data().write(to: folder.appendingPathComponent("empty.txt"))
        try Data(repeating: 1, count: 2_000_001).write(to: directory.appendingPathComponent("large.dat"))
        try fm.createSymbolicLink(atPath: directory.appendingPathComponent("link").path, withDestinationPath: "README.md")
        _ = try await git.perform(directory, .stageAll)
        _ = try await git.perform(directory, .commit("Main"))
        let main = try #require(await git.overview(directory).headCommit)

        _ = try await git.perform(directory, .branch("feature/review", nil))
        try "feature version\n".write(to: changed, atomically: true, encoding: .utf8)
        try "branch only\n".write(to: folder.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
        _ = try await git.perform(directory, .stageAll)
        _ = try await git.perform(directory, .commit("Feature"))
        let feature = try #require(await git.overview(directory).headCommit)
        _ = try await git.perform(directory, .switchBranch("main"))
        try "local uncommitted edit\n".write(to: changed, atomically: true, encoding: .utf8)

        let before = try await git.overview(directory)
        let mainTree = try await git.repositoryTree(directory, commit: main)
        let featureTree = try await git.repositoryTree(directory, commit: feature)
        #expect(mainTree.contains { $0.path == "src" && $0.kind == .directory })
        #expect(featureTree.contains { $0.path == "src/nested" && $0.kind == .directory })
        #expect(featureTree.contains { $0.path == "README.md" && $0.kind == .file })
        #expect(!mainTree.contains { $0.path == "src/nested/new.txt" })
        #expect(featureTree.contains { $0.path == "src/nested/new.txt" })

        let mainEntry = try #require(mainTree.first { $0.path == "src/nested/file with spaces.txt" })
        let featureEntry = try #require(featureTree.first { $0.path == mainEntry.path })
        #expect(mainEntry.objectID != featureEntry.objectID)
        #expect(try await git.repositoryFilePreview(directory, entry: mainEntry) == .text("main version\n"))
        #expect(try await git.repositoryFilePreview(directory, entry: featureEntry) == .text("feature version\n"))
        let unusualEntry = try #require(featureTree.first { $0.path == "src/nested/tabs\tand\nnewline.txt" })
        #expect(try await git.repositoryFilePreview(directory, entry: unusualEntry) == .text("unusual path\n"))
        let binary = try #require(featureTree.first { $0.path == "binary.dat" })
        #expect(try await git.repositoryFilePreview(directory, entry: binary) == .binary(Data([0, 255, 3])))
        let empty = try #require(featureTree.first { $0.path == "src/nested/empty.txt" })
        #expect(try await git.repositoryFilePreview(directory, entry: empty) == .text(""))
        let large = try #require(featureTree.first { $0.path == "large.dat" })
        #expect(try await git.repositoryFilePreview(directory, entry: large) == .tooLarge(bytes: 2_000_001))
        let link = try #require(featureTree.first { $0.path == "link" })
        #expect(link.kind == .symbolicLink)
        #expect(try await git.repositoryFilePreview(directory, entry: link) == .text("README.md"))

        let after = try await git.overview(directory)
        #expect(after.branch == "main")
        #expect(after.headCommit == main)
        #expect(after.changes == before.changes)
        #expect(try String(contentsOf: changed, encoding: .utf8) == "local uncommitted edit\n")
    }
}

extension GitServiceTests {
    @Test func browseWorkingTreeBeforeAndAfterCommit() async throws {
        let git = GitService()
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("gtree-working-tree-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        _ = try await git.git(root, ["init", "-b", "main"])
        _ = try await git.git(root, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(root, ["config", "user.email", "test@example.test"])

        func write(_ content: String, to path: String) throws {
            try content.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        try write("ignored.txt\n", to: ".gitignore")
        try write("initial", to: "tracked.txt")
        try write("remove", to: "removed.txt")
        try write("rename", to: "original.txt")
        try write("ignored", to: "ignored.txt")
        let initial = try await git.workingTree(root, changes: git.status(root))
        #expect(Set(initial.map(\.path)) == [".gitignore", "tracked.txt", "removed.txt", "original.txt"])
        _ = try await git.perform(root, .stageAll)
        _ = try await git.perform(root, .commit("Initial files"))

        try write("staged edit", to: "tracked.txt")
        _ = try await git.perform(root, .stage(["tracked.txt"]))
        try write("working edit", to: "tracked.txt")
        try fm.removeItem(at: root.appendingPathComponent("removed.txt"))
        _ = try await git.git(root, ["mv", "original.txt", "renamed.txt"])
        try fm.createDirectory(at: root.appendingPathComponent("removed.txt"), withIntermediateDirectories: false)
        try write("formerly a file", to: "removed.txt/replacement.txt")
        try write("staged addition", to: "staged.txt")
        _ = try await git.perform(root, .stage(["staged.txt"]))
        let nested = root.appendingPathComponent("new/deeper", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let unusual = "new/deeper/tab\tand\nnewline.txt"
        try write("untracked", to: unusual)
        try Data([0, 255]).write(to: root.appendingPathComponent("binary.dat"))
        try Data(repeating: 1, count: 2_000_001).write(to: root.appendingPathComponent("large.dat"))
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "tracked.txt")

        let before = try await git.status(root)
        let tree = Dictionary(uniqueKeysWithValues: try await git.workingTree(root, changes: before).map { ($0.path, $0) })
        #expect(tree["new"]?.kind == .directory)
        #expect(tree["new/deeper"]?.kind == .directory)
        #expect(tree["removed.txt"]?.kind == .directory)
        #expect(tree["removed.txt/replacement.txt"]?.kind == .file)
        #expect(tree["original.txt"] == nil)
        #expect(tree["ignored.txt"] == nil)
        #expect(tree["renamed.txt"] != nil)
        #expect(tree["staged.txt"] != nil)
        let tracked = try #require(tree["tracked.txt"])
        let untracked = try #require(tree[unusual])
        let binary = try #require(tree["binary.dat"])
        let large = try #require(tree["large.dat"])
        let link = try #require(tree["link"])
        #expect(try await git.workingFilePreview(root, entry: tracked) == .text("working edit"))
        #expect(try await git.workingFilePreview(root, entry: untracked) == .text("untracked"))
        #expect(try await git.workingFilePreview(root, entry: binary) == .binary(Data([0, 255])))
        #expect(try await git.workingFilePreview(root, entry: large) == .tooLarge(bytes: 2_000_001))
        #expect(try await git.workingFilePreview(root, entry: link) == .text("tracked.txt"))
        #expect(try await git.status(root) == before)

        let moved = root.appendingPathComponent("moved")
        try fm.moveItem(at: root.appendingPathComponent("new"), to: moved)
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("new").path, withDestinationPath: moved.path)
        await #expect(throws: GitFailure.self) { try await git.workingFilePreview(root, entry: untracked) }
    }
}
