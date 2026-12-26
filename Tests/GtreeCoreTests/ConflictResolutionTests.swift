import Foundation
import Testing
@testable import GtreeCore

struct ConflictResolutionTests {
    @Test func detectsIndependentMarkersAndConfiguredWidths() {
        #expect(ConflictMarkers.contains(in: "<<<<<<< HEAD\ncurrent\n", markerSize: 7))
        #expect(ConflictMarkers.contains(in: "chosen\r\n>>>>>>> incoming", markerSize: 7))
        #expect(ConflictMarkers.contains(in: "chosen\n||||||| base\n", markerSize: 7))
        #expect(ConflictMarkers.contains(in: "chosen\n=======\n", markerSize: 7))
        #expect(ConflictMarkers.contains(in: "===\nchosen", markerSize: 3))
        #expect(ConflictMarkers.contains(in: "<<< HEAD\nchosen", markerSize: 3))
        #expect(ConflictMarkers.contains(in: "chosen\n==========", markerSize: 10))
        #expect(ConflictMarkers.contains(in: "chosen\n>>>>>>> old marker", markerSize: 10))
        #expect(!ConflictMarkers.contains(in: "let value = x << 2\nchosen\n", markerSize: 3))
        #expect(!ConflictMarkers.contains(in: "=== title\nchosen\n", markerSize: 3))
    }

    @Test func resolvesTwoPathsWithOneActionEachAndRequiresExplicitContinuation() async throws {
        let git = GitService()
        let root = try await conflictedMerge(git, paths: ["conflict.txt", "second.txt"])
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("conflict.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        let preview = try await git.conflictSnapshot(root, path: "conflict.txt")
        let second = try await git.conflictSnapshot(root, path: "second.txt")
        #expect(preview.base == "base\n")
        #expect(preview.current == "ours\n")
        #expect(preview.incoming == "theirs\n")
        #expect(preview.operation.kind == .merge)
        await #expect(throws: GitFailure.self) {
            try await git.perform(root, .operation(preview.operation, .proceed))
        }

        guard case .resolved = try await git.resolveConflict(root, snapshot: preview, text: "resolved\n") else {
            Issue.record("Expected the first file to be staged")
            return
        }
        #expect(try await git.operationState(root)?.paths == ["second.txt"])
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o755)
        guard case .resolved = try await git.resolveConflict(root, snapshot: second, text: "resolved too\n") else {
            Issue.record("Expected the second snapshot to remain usable")
            return
        }
        let ready = try #require(await git.operationState(root))
        #expect(ready.paths.isEmpty)
        let stagedTree = try await git.git(root, ["write-tree"])
        await #expect(throws: GitFailure.self) {
            try await git.perform(root, .commit("Unrelated draft"))
        }
        #expect(try await git.operationState(root) == ready)
        #expect(try await git.git(root, ["write-tree"]) == stagedTree)
        _ = try await git.perform(root, .operation(ready, .proceed))
        #expect(try await git.operationState(root) == nil)
        #expect(try await git.git(root, ["show", "HEAD:conflict.txt"]) == "resolved\n")
        #expect(try await git.git(root, ["status", "--porcelain"]).isEmpty)
    }

    @Test func preflightsMarkersAndIndexLockAndRetriesAPartialSaveSafely() async throws {
        let git = GitService()
        let root = try await conflictedMerge(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("conflict.txt")
        let attributes = root.appendingPathComponent(".gitattributes")
        let preview = try await git.conflictSnapshot(root, path: "conflict.txt")
        try "conflict.txt conflict-marker-size=3 filter=fixture\n".write(to: attributes, atomically: true, encoding: .utf8)
        for markedResult in ["<<< HEAD\nours\n", "ours\n===\n", "ours\n>>> other\n"] {
            #expect(!ConflictMarkers.contains(in: markedResult, markerSize: preview.markerSize))
            await #expect(throws: GitFailure.self) {
                try await git.resolveConflict(root, snapshot: preview, text: markedResult)
            }
        }
        #expect(try await git.operationState(root)?.paths == ["conflict.txt"])
        let lock = root.appendingPathComponent(".git/index.lock")
        try Data().write(to: lock)
        await #expect(throws: GitFailure.self) {
            try await git.resolveConflict(root, snapshot: preview, text: "resolved\n")
        }
        try FileManager.default.removeItem(at: lock)
        #expect(try String(contentsOf: file, encoding: .utf8) == preview.working)

        _ = try await git.git(root, ["config", "filter.fixture.clean", "false"])
        _ = try await git.git(root, ["config", "filter.fixture.required", "true"])
        let outcome = try await git.resolveConflict(root, snapshot: preview, text: "resolved\n")
        guard case .savedButUnstaged(let saved, _) = outcome else {
            Issue.record("Expected a retryable stage failure after saving")
            return
        }
        #expect(saved.working == "resolved\n")
        #expect(try await git.operationState(root)?.paths == ["conflict.txt"])
        try "external\n".write(to: file, atomically: true, encoding: .utf8)
        await #expect(throws: GitFailure.self) {
            try await git.resolveConflict(root, snapshot: saved, text: "resolved\n")
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "external\n")
        _ = try await git.git(root, ["config", "--remove-section", "filter.fixture"])
        let refreshed = try await git.conflictSnapshot(root, path: "conflict.txt")
        guard case .resolved = try await git.resolveConflict(root, snapshot: refreshed, text: "external\n") else {
            Issue.record("Expected retry after reviewing external edits and clearing the filter")
            return
        }
        #expect(try await git.git(root, ["show", ":conflict.txt"]) == "external\n")
    }

    @Test func stagesRemovalForModifyDeleteConflictWithoutContinuing() async throws {
        let git = GitService()
        let root = try await conflictedMerge(git, deletesCurrent: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let preview = try await git.conflictSnapshot(root, path: "conflict.txt")
        #expect(preview.current == nil)
        guard case .resolved = try await git.resolveConflict(root, snapshot: preview, text: nil) else {
            Issue.record("Expected the removal to be resolved")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("conflict.txt").path))
        #expect(try await git.operationState(root)?.paths == [])
        #expect(try await git.headSummary(root).id == preview.operation.head)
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
        try "linked\n".write(to: linked.appendingPathComponent("linked.txt"), atomically: true, encoding: .utf8)
        _ = try await git.perform(linked, .stage(["linked.txt"]))
        _ = try await git.perform(linked, .commit("Independent linked worktree change"))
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

    private func conflictedMerge(_ git: GitService, paths: [String] = ["conflict.txt"],
                                 deletesCurrent: Bool = false) async throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try await git.git(root, ["init", "-b", "main"])
        _ = try await git.git(root, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(root, ["config", "user.email", "test@example.test"])
        _ = try await git.git(root, ["config", "commit.gpgsign", "false"])
        for (index, value) in ["base", "theirs", "ours"].enumerated() {
            for path in paths {
                let file = root.appendingPathComponent(path)
                if index == 2 && deletesCurrent { try FileManager.default.removeItem(at: file) }
                else { try (value + "\n").write(to: file, atomically: true, encoding: .utf8) }
            }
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
