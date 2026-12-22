import Foundation
import Testing
@testable import GtreeCore

struct CommitSquashTests {
    @Test func combinesContiguousCommitsWithoutChangingFilesOrOtherBranches() async throws {
        let git = GitService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-squash-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        _ = try await git.git(directory, ["config", "commit.gpgsign", "false"])
        let file = directory.appendingPathComponent("example.txt")
        var ids: [String] = []
        for (index, text) in ["first", "second", "third", "fourth"].enumerated() {
            try text.write(to: file, atomically: true, encoding: .utf8)
            _ = try await git.perform(directory, .stageAll)
            _ = try await git.perform(directory, .commit("Change \(index + 1)"))
            ids.append(try await git.headSummary(directory).id)
        }
        _ = try await git.git(directory, ["branch", "other", ids[2]])
        _ = try await git.git(directory, ["config", "rebase.updateRefs", "true"])
        let plan = try await git.squashPlan(directory, anchor: ids[1])
        #expect(plan.descendants == Array(ids[2...]))
        let originalTree = try await git.git(directory, ["rev-parse", "HEAD^{tree}"])
        _ = try await git.squashCommits(directory, plan: plan, count: 1)
        #expect(try await git.git(directory, ["rev-list", "--count", "HEAD"]).trimmingCharacters(in: .newlines) == "3")
        #expect(try await git.git(directory, ["rev-parse", "HEAD^{tree}"]) == originalTree)
        #expect(try await git.git(directory, ["rev-parse", "other"]).trimmingCharacters(in: .newlines) == ids[2])
        #expect(try await git.git(directory, ["status", "--porcelain"]).isEmpty)
        let messages = try await git.git(directory, ["log", "--format=%B", "HEAD"])
        #expect(messages.contains("Change 2") && messages.contains("Change 3") && messages.contains("Change 4"))
        await #expect(throws: GitFailure.self) { try await git.squashCommits(directory, plan: plan, count: 1) }

        let rootPlan = try await git.squashPlan(directory, anchor: ids[0])
        try "local edit".write(to: file, atomically: true, encoding: .utf8)
        await #expect(throws: GitFailure.self) { try await git.squashCommits(directory, plan: rootPlan, count: 2) }
        _ = try await git.git(directory, ["restore", "--", "example.txt"])
        _ = try await git.squashCommits(directory, plan: rootPlan, count: 2)
        #expect(try await git.git(directory, ["rev-list", "--count", "HEAD"]).trimmingCharacters(in: .newlines) == "1")
        #expect(try await git.git(directory, ["rev-parse", "HEAD^{tree}"]) == originalTree)
    }

    @Test func refusesMergeCommitRangesAndDetachedHeads() async throws {
        let git = GitService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-squash-merge-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Base"])
        let base = try await git.headSummary(directory).id
        _ = try await git.perform(directory, .branch("feature", nil))
        _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Feature"])
        _ = try await git.perform(directory, .switchBranch("main"))
        _ = try await git.git(directory, ["merge", "--no-ff", "--no-edit", "feature"])
        await #expect(throws: GitFailure.self) { try await git.squashPlan(directory, anchor: base) }
        _ = try await git.git(directory, ["switch", "--detach", base])
        await #expect(throws: GitFailure.self) { try await git.squashPlan(directory, anchor: base) }
    }
}
