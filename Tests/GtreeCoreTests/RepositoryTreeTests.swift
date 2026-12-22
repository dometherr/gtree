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
