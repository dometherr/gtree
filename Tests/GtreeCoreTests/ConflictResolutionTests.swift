import Foundation
import Testing
@testable import GtreeCore

struct ConflictResolutionTests {
    @Test func resolvesTextConflictWithSeparateSaveAndStage() async throws {
        let git = GitService()
        let root = try await conflictedMerge(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let preview = try await git.conflictSnapshot(root, path: "conflict.txt")
        #expect(preview.base == "base\n")
        #expect(preview.current == "ours\n")
        #expect(preview.incoming == "theirs\n")
        #expect(preview.operation.kind == .merge)
        await #expect(throws: GitFailure.self) {
            try await git.perform(root, .operation(preview.operation, .proceed))
        }

        try await git.saveConflict(root, snapshot: preview, text: "resolved\n")
        let saved = try await git.conflictSnapshot(root, path: "conflict.txt")
        #expect(saved.working == "resolved\n")
        #expect(saved.operation.paths == ["conflict.txt"])
        await #expect(throws: GitFailure.self) { try await git.stageConflict(root, snapshot: preview) }
        try await git.stageConflict(root, snapshot: saved)
        let ready = try #require(await git.operationState(root))
        #expect(ready.paths.isEmpty)
        _ = try await git.perform(root, .operation(ready, .proceed))
        #expect(try await git.operationState(root) == nil)
        #expect(try await git.git(root, ["show", "HEAD:conflict.txt"]) == "resolved\n")
        #expect(try await git.git(root, ["status", "--porcelain"]).isEmpty)
    }

    @Test func staleConflictCannotOverwriteWorkingFileAndAbortRestoresTip() async throws {
        let git = GitService()
        let root = try await conflictedMerge(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let preview = try await git.conflictSnapshot(root, path: "conflict.txt")
        let consent = try preview.suggestionInput()
        #expect(consent.purpose == .conflict)
        #expect(try #require(consent.context.files.first).content.contains("Incoming:\ntheirs\n"))
        try await git.validateConflictSuggestion(root, snapshot: preview, input: consent)
        let file = root.appendingPathComponent("conflict.txt")
        try "external\n".write(to: file, atomically: true, encoding: .utf8)
        await #expect(throws: AgentReviewFailure.staleLocalSnapshot) {
            try await git.validateConflictSuggestion(root, snapshot: preview, input: consent)
        }
        await #expect(throws: GitFailure.self) { try await git.saveConflict(root, snapshot: preview, text: "overwrite\n") }
        #expect(try String(contentsOf: file, encoding: .utf8) == "external\n")
        _ = try await git.perform(root, .operation(preview.operation, .abort))
        #expect(try await git.headSummary(root).id == preview.operation.head)
        #expect(try String(contentsOf: file, encoding: .utf8) == "ours\n")
        #expect(try await git.operationState(root) == nil)
    }

    @Test func operationStateIsIsolatedToTheLinkedWorktree() async throws {
        let git = GitService()
        let root = try await conflictedMerge(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let linked = parent.appendingPathComponent("linked\nworktree")
        _ = try await git.git(root, ["worktree", "add", "-b", "linked", linked.path, "HEAD"])
        #expect(try await git.operationState(linked) == nil)
        _ = try await git.git(linked, ["merge", "--no-edit", "other"], accepted: [1])
        let localState = try #require(await git.operationState(root))
        let linkedState = try #require(await git.operationState(linked))
        #expect(linkedState.paths == ["conflict.txt"])
        await #expect(throws: GitFailure.self) {
            try await git.perform(linked, .operation(localState, .abort))
        }
        _ = try await git.perform(linked, .operation(linkedState, .abort))
        #expect(try await git.operationState(linked) == nil)
        #expect(try await git.operationState(root) == localState)
    }

    private func conflictedMerge(_ git: GitService) async throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try await git.git(root, ["init", "-b", "main"])
        _ = try await git.git(root, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(root, ["config", "user.email", "test@example.test"])
        _ = try await git.git(root, ["config", "commit.gpgsign", "false"])
        let file = root.appendingPathComponent("conflict.txt")
        for (index, value) in ["base", "theirs", "ours"].enumerated() {
            try (value + "\n").write(to: file, atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .stageAll)
            _ = try await git.perform(root, .commit(value))
            switch index {
            case 0: _ = try await git.perform(root, .branch("other", nil))
            case 1: _ = try await git.perform(root, .switchBranch("main"))
            default: break
            }
        }
        _ = try await git.git(root, ["merge", "--no-edit", "other"], accepted: [1])
        return root
    }
}
