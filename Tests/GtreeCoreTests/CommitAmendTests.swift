import Foundation
import Testing
@testable import GtreeCore

struct CommitAmendTests {
    @Test(arguments: [false, true], [false, true])
    func amendPreservesLocalFileLayers(includeStaged: Bool, editMessage: Bool) async throws {
        let git = GitService()
        let directory = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = try await git.amendPlan(directory)
        #expect(plan.hasStagedChanges)
        #expect(plan.message == "Original\n")
        let parent = try await git.git(directory, ["rev-parse", "HEAD^"])
        let author = try await git.git(directory, ["log", "-1", "--format=%an <%ae>"])
        let action = GitAction.amend(plan, includeStaged: includeStaged, message: editMessage ? "Updated" : nil)
        if !includeStaged && !editMessage {
            await #expect(throws: GitFailure.self) { try await git.perform(directory, action) }
            return
        }

        _ = try await git.perform(directory, action)
        #expect(try await git.headSummary(directory).id != plan.head)
        #expect(try await git.git(directory, ["rev-parse", "HEAD^"]) == parent)
        #expect(try await git.git(directory, ["rev-list", "--count", "HEAD"]) == "2\n")
        #expect(try await git.git(directory, ["log", "-1", "--format=%an <%ae>"]) == author)
        #expect(try await git.git(directory, ["show", "HEAD:change.txt"]) == (includeStaged ? "staged\n" : "original\n"))
        #expect(try await git.git(directory, ["show", ":change.txt"]) == "staged\n")
        #expect(try await git.git(directory, ["rev-parse", "refs/remotes/origin/main"]) == plan.head + "\n")
        #expect(try await git.git(directory, ["log", "-1", "--pretty=format:%B"]) == (editMessage ? "Updated\n" : plan.message))
        #expect(try String(contentsOf: directory.appendingPathComponent("change.txt"), encoding: .utf8) == "unstaged\n")
        #expect(try String(contentsOf: directory.appendingPathComponent("untracked.txt"), encoding: .utf8) == "untracked\n")
    }

    @Test func amendRejectsStaleIndexAndUnsafeHead() async throws {
        let git = GitService()
        let directory = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = try await git.amendPlan(directory)
        _ = try await git.perform(directory, .stage(["change.txt"]))
        await #expect(throws: GitFailure.self) {
            try await git.perform(directory, .amend(plan, includeStaged: true, message: nil))
        }
        let next = try await git.amendPlan(directory)
        _ = try await git.perform(directory, .commit("External commit"))
        await #expect(throws: GitFailure.self) {
            try await git.perform(directory, .amend(next, includeStaged: false, message: "New message"))
        }
        _ = try await git.git(directory, ["switch", "--detach"])
        await #expect(throws: GitFailure.self) { try await git.amendPlan(directory) }
        _ = try await git.git(directory, ["switch", "--orphan", "unborn"])
        await #expect(throws: GitFailure.self) { try await git.amendPlan(directory) }
    }

    private func fixture(_ git: GitService) async throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try await git.git(root, ["init", "-b", "main"])
        _ = try await git.git(root, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(root, ["config", "user.email", "test@example.test"])
        _ = try await git.git(root, ["config", "commit.gpgsign", "false"])
        _ = try await git.git(root, ["commit", "--allow-empty", "-m", "Base"])
        let file = root.appendingPathComponent("change.txt")
        try "original\n".write(to: file, atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stage(["change.txt"]))
        _ = try await git.perform(root, .commit("Original"))
        _ = try await git.git(root, ["update-ref", "refs/remotes/origin/main", "HEAD"])
        try "staged\n".write(to: file, atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stage(["change.txt"]))
        try "unstaged\n".write(to: file, atomically: true, encoding: .utf8)
        try "untracked\n".write(to: root.appendingPathComponent("untracked.txt"), atomically: true, encoding: .utf8)
        return root
    }
}
