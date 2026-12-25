import Foundation
import Testing
@testable import Gtree
@testable import GtreeCore

@MainActor
struct RebaseHistoryPreflightTests {
    @Test func dirtyPreflightUsesHistoryGuidanceAndOpensChangesWithoutMutatingGit() async throws {
        let model = WorkspaceModel()
        let root = try await fixture(model.git)
        defer { try? FileManager.default.removeItem(at: root) }
        let clean = try await model.git.overview(root)
        model.repo = clean
        let file = root.appendingPathComponent("Draft.txt")
        try "local draft".write(to: file, atomically: true, encoding: .utf8)
        let base = try #require(clean.commits.last?.id)

        model.openRebasePlanner(from: base, in: clean.path, workspace: nil)
        try await waitUntil {
            if case .blocked(_, true) = model.rebaseFeedback { return true }
            return false
        }
        #expect(model.tab == .history)
        #expect(model.notice == nil)
        model.reviewChangesForRebase()
        #expect(model.tab == .changes)
        #expect(model.rebaseFeedback == nil)
        try await waitUntil { !model.busy }

        #expect(model.repo?.changes.map(\.path) == ["Draft.txt"])
        #expect(model.repo?.headCommit == clean.headCommit)
        #expect(model.repo?.operation == nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "local draft")
    }

    @Test func switchingTabsOrWorktreesCancelsThePendingHistoryRequest() async throws {
        let model = WorkspaceModel()
        let root = try await fixture(model.git)
        defer { try? FileManager.default.removeItem(at: root) }
        let clean = try await model.git.overview(root)
        let target = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: target) }
        _ = try await model.git.git(root, ["worktree", "add", "-b", "linked", target.path])
        let linked = try await model.git.overview(target)
        let tip = try #require(clean.headCommit)
        model.repo = clean

        model.openRebasePlanner(from: tip, in: clean.path, workspace: nil)
        model.navigate(.files)
        model.navigate(.history)
        #expect(model.rebaseFeedback == nil)

        model.openRebasePlanner(from: tip, in: clean.path, workspace: nil)
        model.repo = linked
        model.repo = clean
        #expect(model.rebaseFeedback == nil)

        model.openRebasePlanner(from: tip, in: clean.path, workspace: nil)
        try await waitUntil {
            if case .blocked(_, false) = model.rebaseFeedback { return true }
            return false
        }
        #expect(model.repo?.path == clean.path)
        #expect(model.notice == nil)
    }

    @Test func staleHistorySnapshotRoutesAnActiveRebaseToOperationControls() async throws {
        let model = WorkspaceModel()
        let root = try await fixture(model.git)
        defer { try? FileManager.default.removeItem(at: root) }
        let cached = try await model.git.overview(root)
        model.repo = cached
        let base = try #require(cached.commits.last?.id)
        let plan = try await model.git.interactiveRebasePlan(cached.path, base: base)
        var todo = plan.instructions
        todo[0].action = .edit
        _ = try await model.git.perform(cached.path, .interactiveRebase(plan, todo))
        let paused = try #require(await model.git.operationState(cached.path))

        model.openRebasePlanner(from: base, in: cached.path, workspace: nil)
        try await waitUntil { model.operationReviewRequest != nil }
        #expect(model.tab == .history)
        #expect(model.rebaseFeedback == nil)
        #expect(model.repo?.operation == paused)
        #expect(try await model.git.operationState(cached.path) == paused)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<120 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(condition())
    }

    private func fixture(_ git: GitService) async throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            _ = try await git.git(root, ["init", "-b", "main"])
            for message in ["Base", "Tip"] {
                _ = try await git.git(root, ["-c", "user.name=Gtree Tests", "-c", "user.email=test@example.test",
                                             "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
                                             "commit", "--allow-empty", "-m", message])
            }
            return root
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }
}
