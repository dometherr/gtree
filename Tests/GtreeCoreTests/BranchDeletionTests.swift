import Foundation
import Testing
@testable import GtreeCore

struct BranchDeletionTests {
    @Test func protectsCurrentDefaultAndLinkedWorktreeBranches() async throws {
        try await withRepository { git, directory in
            let main = try await reference(git, directory, "refs/heads/main")
            await #expect(throws: GitFailure.self) { try await git.prepareBranchDeletion(directory, reference: main) }
            _ = try await git.git(directory, ["switch", "-c", "feature"])
            let feature = try await reference(git, directory, "refs/heads/feature")
            await #expect(throws: GitFailure.self) { try await git.prepareBranchDeletion(directory, reference: feature) }
            _ = try await git.git(directory, ["switch", "main"])
            let worktree = directory.appendingPathComponent("linked")
            _ = try await git.git(directory, ["worktree", "add", worktree.path, "feature"])
            await #expect(throws: GitFailure.self) { try await git.prepareBranchDeletion(directory, reference: feature) }
        }
    }

    @Test func deletesMergedAndSquashedBranchesButRejectsChangedTips() async throws {
        try await withRepository { git, directory in
            _ = try await git.git(directory, ["branch", "merged"])
            let merged = try await reference(git, directory, "refs/heads/merged")
            let mergedPlan = try await git.prepareBranchDeletion(directory, reference: merged)
            #expect(mergedPlan.status == .merged(into: "the checked-out branch"))
            _ = try await git.perform(directory, .deleteBranch(mergedPlan))
            #expect(try await git.overview(directory).refs.allSatisfy { $0.id != merged.id })

            _ = try await git.git(directory, ["switch", "-c", "feature"])
            try "feature\n".write(to: directory.appendingPathComponent("feature.txt"), atomically: true, encoding: .utf8)
            _ = try await git.perform(directory, .stageAll)
            _ = try await git.perform(directory, .commit("Feature"))
            _ = try await git.git(directory, ["switch", "main"])
            let feature = try await reference(git, directory, "refs/heads/feature")
            let unmerged = try await git.prepareBranchDeletion(directory, reference: feature)
            #expect(unmerged.status == .unmerged)
            _ = try await git.git(directory, ["merge", "--squash", "feature"])
            _ = try await git.perform(directory, .commit("Squashed feature"))
            await #expect(throws: GitFailure.self) { try await git.perform(directory, .deleteBranch(unmerged)) }
            let squash = try await git.prepareBranchDeletion(directory, reference: feature)
            if case .matchingSnapshot = squash.status {} else { Issue.record("Expected matching tree after squash") }
            _ = try await git.perform(directory, .deleteBranch(squash))
            #expect(try await git.overview(directory).refs.allSatisfy { $0.id != feature.id })

            _ = try await git.git(directory, ["branch", "changed"])
            let changed = try await reference(git, directory, "refs/heads/changed")
            let plan = try await git.prepareBranchDeletion(directory, reference: changed)
            _ = try await git.git(directory, ["switch", "changed"])
            _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "New tip"])
            _ = try await git.git(directory, ["switch", "main"])
            await #expect(throws: GitFailure.self) { try await git.perform(directory, .deleteBranch(plan)) }
            #expect(try await git.overview(directory).refs.contains { $0.id == changed.id })
        }
    }

    @Test func verifiesRemoteTipAndDefaultAndKeepsLocalBranch() async throws {
        try await withRepository { git, directory in
            let bare = directory.appendingPathComponent("remote.git")
            _ = try await git.git(directory, ["init", "--bare", "-b", "main", bare.path])
            _ = try await git.git(directory, ["remote", "add", "origin", bare.path])
            _ = try await git.git(directory, ["push", "origin", "main"])
            _ = try await git.git(directory, ["branch", "feature"])
            _ = try await git.git(directory, ["push", "origin", "feature"])
            _ = try await git.git(directory, ["fetch", "origin"])
            _ = try await git.git(directory, ["remote", "set-head", "origin", "-a"])
            let main = try await reference(git, directory, "refs/remotes/origin/main")
            await #expect(throws: GitFailure.self) { try await git.prepareBranchDeletion(directory, reference: main) }
            let remote = try await reference(git, directory, "refs/remotes/origin/feature")
            let plan = try await git.prepareBranchDeletion(directory, reference: remote)
            #expect(plan.remote == "origin")
            _ = try await git.git(directory, ["switch", "feature"])
            _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Updated remote tip"])
            _ = try await git.git(directory, ["switch", "main"])
            _ = try await git.git(directory, ["push", "origin", "feature"])
            await #expect(throws: GitFailure.self) { try await git.perform(directory, .deleteBranch(plan)) }
            let updated = try await reference(git, directory, "refs/remotes/origin/feature")
            let updatedPlan = try await git.prepareBranchDeletion(directory, reference: updated)
            _ = try await git.perform(directory, .deleteBranch(updatedPlan))
            #expect(try await git.git(directory, ["ls-remote", "origin", "refs/heads/feature"]).isEmpty)
            #expect(try await git.overview(directory).refs.contains { $0.id == "refs/heads/feature" })
        }
    }

    private func withRepository(_ body: (GitService, URL) async throws -> Void) async throws {
        let git = GitService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-branch-deletion-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        _ = try await git.git(directory, ["config", "commit.gpgsign", "false"])
        _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Base"])
        try await body(git, directory)
    }

    private func reference(_ git: GitService, _ directory: URL, _ id: String) async throws -> Ref {
        try #require(try await git.overview(directory).refs.first { $0.id == id })
    }
}
