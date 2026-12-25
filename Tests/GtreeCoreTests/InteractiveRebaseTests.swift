import Foundation
import Testing
@testable import GtreeCore

struct InteractiveRebaseTests {
    @Test func planPreservesAuthorDateWithCommitIdentityAcrossReorder() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: root) }

        let author = "2001-01-23T13:14:15+00:00"
        let committer = "2002-02-24T15:16:17+00:00"
        _ = try await git.git(root, ["commit", "--amend", "--no-edit", "--date=\(author)"],
                              environment: ["GIT_COMMITTER_DATE": committer])
        let dates = try await git.git(root, ["show", "-s", "--format=%aI%n%cI", "HEAD"])
        let formatter = ISO8601DateFormatter()
        let authorDate = try #require(formatter.date(from: author))
        let committerDate = try #require(formatter.date(from: committer))
        #expect(dates.split(separator: "\n").compactMap { formatter.date(from: String($0)) } == [authorDate, committerDate])

        let plan = try await git.interactiveRebasePlan(root, base: base)
        #expect(plan.instructions.map(\.subject) == ["First", "Second", "Third"])
        let last = try #require(plan.instructions.last)
        #expect(last.id == plan.head)
        #expect(last.authorDate == authorDate)

        var reordered = Array(plan.instructions.reversed())
        reordered[0].action = .reword
        #expect(reordered[0].id == last.id && reordered[0].authorDate == last.authorDate)
        #expect(plan.accepts(reordered))
        #expect(try await git.headSummary(root).id == plan.head)
    }

    @Test func reordersAndDropsOnlySelectedCommits() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try await git.interactiveRebasePlan(root, base: base)
        var todo = Array(plan.instructions.reversed())
        todo[1].action = .drop
        _ = try await git.perform(root, .interactiveRebase(plan, todo))
        #expect(try await git.operationState(root) == nil)
        #expect(try await git.git(root, ["log", "--format=%s", "-3"]) == "First\nThird\nBase\n")
        #expect(try await git.git(root, ["rev-parse", "refs/heads/other"]) == plan.head + "\n")
        await #expect(throws: GitFailure.self) { try await git.perform(root, .interactiveRebase(plan, todo)) }
    }

    @Test func pausesForRewordAndSquashMessages() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try await git.interactiveRebasePlan(root, base: base)
        var todo = plan.instructions
        todo[0].action = .reword
        todo[1].action = .squash
        _ = try await git.perform(root, .interactiveRebase(plan, todo))
        let firstStop = try #require(await git.operationState(root))
        if case .reword(let message) = firstStop.messageEdit {
            #expect(message.trimmingCharacters(in: .newlines) == "First")
        } else {
            Issue.record("Expected a native reword message stop.")
        }
        _ = try await git.perform(root, .operation(firstStop, .proceed, message: "Edited first"))
        let secondStop = try #require(await git.operationState(root))
        if case .squash(let proposed) = secondStop.messageEdit {
            #expect(proposed.contains("Edited first") && proposed.contains("Second"))
        } else {
            Issue.record("Expected a native squash message stop.")
        }
        _ = try await git.perform(root, .operation(secondStop, .proceed, message: "Combined first and second"))
        #expect(try await git.operationState(root) == nil)
        #expect(try await git.git(root, ["log", "--format=%s", "-3"]) == "Third\nCombined first and second\nBase\n")
    }

    @Test func editStopsAndFixupKeepsThePreviousMessage() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try await git.interactiveRebasePlan(root, base: base)
        var invalid = plan.instructions
        invalid[0].action = .fixup
        #expect(!plan.accepts(invalid))

        var todo = plan.instructions
        todo[0].action = .edit
        todo[1].action = .fixup
        _ = try await git.perform(root, .interactiveRebase(plan, todo))
        let state = try #require(await git.operationState(root))
        #expect(state.isEditStop && state.messageEdit == nil && state.paths.isEmpty)
        try "edited first\n".write(to: root.appendingPathComponent("First"), atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stage(["First"]))
        _ = try await git.perform(root, .operation(state, .proceed))
        #expect(try await git.operationState(root) == nil)
        #expect(try await git.git(root, ["log", "--format=%s", "-3"]) == "Third\nFirst\nBase\n")
        #expect(try await git.git(root, ["show", "HEAD:First"]) == "edited first\n")
    }

    @Test func resumesConflictsAndCanAbortAReorderedPlan() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git, conflicting: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try await git.interactiveRebasePlan(root, base: base)
        let todo = Array(plan.instructions.reversed())
        _ = try await git.perform(root, .interactiveRebase(plan, todo))
        var state = try #require(await git.operationState(root))
        #expect(state.kind == .rebase)
        #expect(state.paths == ["work.txt"])
        _ = try await git.perform(root, .operation(state, .abort))
        #expect(try await git.headSummary(root).id == plan.head)
        _ = try await git.perform(root, .interactiveRebase(plan, todo))
        let conflict = try await git.conflictSnapshot(root, path: "work.txt")
        try await git.saveConflict(root, snapshot: conflict, text: "reordered\n")
        let saved = try await git.conflictSnapshot(root, path: "work.txt")
        try await git.stageConflict(root, snapshot: saved)
        state = try #require(await git.operationState(root))
        _ = try await git.perform(root, .operation(state, .proceed))
        state = try #require(await git.operationState(root))
        _ = try await git.perform(root, .operation(state, .skip))
        state = try #require(await git.operationState(root))
        _ = try await git.perform(root, .operation(state, .skip))
        #expect(try await git.operationState(root) == nil)
        #expect(try await git.git(root, ["show", "HEAD:work.txt"]) == "reordered\n")
    }

    @Test func inspectsOriginalCommitMessageAndRenameWhilePlanningAndPaused() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await git.git(root, ["mv", "--", "First", "First revised"])
        try "Third changed\n".write(to: root.appendingPathComponent("Third"), atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stageAll)
        _ = try await git.git(root, ["commit", "-m", "Rename planning input", "-m", "Keep the original message body."])
        let plan = try await git.interactiveRebasePlan(root, base: base)
        let instruction = try #require(plan.instructions.last)
        let detail = try await git.detail(root, instruction.id, outputLimit: 2_000_000)
        #expect(detail.message == "Rename planning input\n\nKeep the original message body.")
        await #expect(throws: GitFailure.self) { try await git.detail(root, instruction.id, outputLimit: 16) }
        let renamed = try #require(detail.files.first { $0.path == "First revised" })
        #expect(renamed.original == "First" && renamed.status == "R")
        let rename = try await git.commitFileDiff(root, instruction.id, renamed.path, original: renamed.original)
        #expect(rename.contains("rename from First\nrename to First revised"))
        let modified = try #require(detail.files.first { $0.path == "Third" })
        let diff = try await git.commitFileDiff(root, instruction.id, modified.path)
        #expect(diff.contains("-Third\n+Third changed"))
        #expect(try await git.headSummary(root).id == plan.head)
        #expect(try await git.git(root, ["status", "--porcelain"]).isEmpty)

        var todo = plan.instructions
        todo[todo.count - 1].action = .edit
        _ = try await git.perform(root, .interactiveRebase(plan, todo))
        let paused = try #require(await git.operationState(root))
        #expect(paused.isEditStop)
        #expect(try await git.detail(root, instruction.id).message == detail.message)
        #expect(try await git.commitFileDiff(root, instruction.id, renamed.path, original: renamed.original) == rename)
        _ = try await git.perform(root, .operation(paused, .abort))
        #expect(try await git.headSummary(root).id == plan.head)
    }

    private func fixture(_ git: GitService, conflicting: Bool = false) async throws -> (URL, String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try await git.git(root, ["init", "-b", "main"])
        _ = try await git.git(root, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(root, ["config", "user.email", "test@example.test"])
        _ = try await git.git(root, ["config", "commit.gpgsign", "false"])
        _ = try await git.git(root, ["commit", "--allow-empty", "-m", "Base"])
        let base = try await git.headSummary(root).id
        for name in ["First", "Second", "Third"] {
            try (name + "\n").write(to: root.appendingPathComponent(conflicting ? "work.txt" : name),
                                      atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .stageAll)
            _ = try await git.perform(root, .commit(name))
        }
        _ = try await git.git(root, ["branch", "other"])
        return (root, base)
    }
}
