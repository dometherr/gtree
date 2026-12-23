import Foundation
import Testing
@testable import GtreeCore

struct TerminalLocationTests {
    @Test func usesExistingSelectedWorktreeWithoutCheckingOutBranches() async throws {
        let git = GitService()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-terminal-" + UUID().uuidString)
        let directory = root.appendingPathComponent("repository")
        let featureWorktree = root.appendingPathComponent("feature-worktree")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Base"])
        _ = try await git.git(directory, ["branch", "feature"])
        _ = try await git.git(directory, ["branch", "unopened"])
        _ = try await git.git(directory, ["worktree", "add", featureWorktree.path, "feature"])
        let repo = try await git.overview(directory)
        let feature = try #require(repo.refs.first { $0.name == "feature" && $0.kind == "local" })
        let unopened = try #require(repo.refs.first { $0.name == "unopened" && $0.kind == "local" })
        let selected = try await git.terminalLocation(directory, selected: feature)
        #expect(selected.directory.resolvingSymlinksInPath() == featureWorktree.resolvingSymlinksInPath())
        #expect(selected.branch == "feature")
        #expect(selected.usesSelectedBranch)

        let fallback = try await git.terminalLocation(directory, selected: unopened)
        #expect(fallback.directory == directory)
        #expect(fallback.branch == "main")
        #expect(!fallback.usesSelectedBranch)
        #expect(try await git.git(directory, ["branch", "--show-current"]).trimmingCharacters(in: .newlines) == "main")
        #expect(try await git.git(featureWorktree, ["branch", "--show-current"]).trimmingCharacters(in: .newlines) == "feature")
    }
}
