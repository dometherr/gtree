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

    @Test func planningRejectsTipMissingAndUnrelatedCommits() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try await git.interactiveRebasePlan(root, base: base)
        let unrelated = try await git.git(root, ["commit-tree", "HEAD^{tree}", "-m", "Unrelated"])
            .trimmingCharacters(in: .newlines)
        for candidate in [plan.head, unrelated, String(repeating: "f", count: plan.head.count)] {
            await #expect(throws: InteractiveRebasePlanningError.invalidRange) {
                try await git.interactiveRebasePlan(root, base: candidate)
            }
        }
        _ = try await git.git(root, ["switch", "--detach", plan.head])
        await #expect(throws: InteractiveRebasePlanningError.detachedHead) {
            try await git.interactiveRebasePlan(root, base: base)
        }
        _ = try await git.git(root, ["switch", "--orphan", "unborn"])
        await #expect(throws: InteractiveRebasePlanningError.unbornHead) {
            try await git.interactiveRebasePlan(root, base: base)
        }
    }

    @Test func planningAcceptsTwoHundredCommitsAndRejectsOlderBases() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try await git.headSummary(root).id
        let tree = try await git.git(root, ["rev-parse", "HEAD^{tree}"]).trimmingCharacters(in: .newlines)
        let nextBase = try await git.git(root, ["rev-parse", "HEAD~2"]).trimmingCharacters(in: .newlines)
        var head = original
        for index in 4...201 {
            head = try await git.git(root, ["commit-tree", tree, "-p", head, "-m", "Commit \(index)"])
                .trimmingCharacters(in: .newlines)
        }
        _ = try await git.git(root, ["update-ref", "HEAD", head, original])
        #expect(try await git.interactiveRebasePlan(root, base: nextBase).instructions.count == 200)
        await #expect(throws: InteractiveRebasePlanningError.invalidRange) {
            try await git.interactiveRebasePlan(root, base: base)
        }
    }

    @Test func dirtyPreflightAndStaleStartPreserveAllWorkingChanges() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try await git.interactiveRebasePlan(root, base: base)
        let tracked = root.appendingPathComponent("First")
        try "Unstaged edit\n".write(to: tracked, atomically: true, encoding: .utf8)
        for status in [" M First\n", "M  First\n", "?? New.txt\n"] {
            switch status {
            case "M  First\n":
                _ = try await git.git(root, ["add", "--", "First"])
            case "?? New.txt\n":
                _ = try await git.git(root, ["restore", "--staged", "--worktree", "--", "First"])
                try "Untracked\n".write(to: root.appendingPathComponent("New.txt"), atomically: true, encoding: .utf8)
            default: break
            }
            #expect(try await git.git(root, ["status", "--porcelain"]) == status)
            await #expect(throws: InteractiveRebasePlanningError.dirtyWorktree) {
                try await git.interactiveRebasePlan(root, base: base)
            }
            await #expect(throws: InteractiveRebasePlanningError.dirtyWorktree) {
                try await git.perform(root, .interactiveRebase(plan, plan.instructions))
            }
            #expect(try await git.git(root, ["status", "--porcelain"]) == status)
            #expect(try await git.headSummary(root).id == plan.head)
            #expect(try await git.operationState(root) == nil)
        }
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
        let reopened = GitService()
        let firstStop = try #require(await reopened.operationState(root))
        await #expect(throws: InteractiveRebasePlanningError.operationInProgress(.rebase)) {
            try await reopened.interactiveRebasePlan(root, base: base)
        }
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
        await #expect(throws: GitFailure.self) {
            try await git.perform(root, .commit("Unrelated draft"))
        }
        #expect(try await git.operationState(root) == state)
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
        let reopened = GitService()
        var state = try #require(await reopened.operationState(root))
        #expect(state.kind == .rebase)
        #expect(state.paths == ["work.txt"])
        await #expect(throws: InteractiveRebasePlanningError.operationInProgress(.rebase)) {
            try await reopened.interactiveRebasePlan(root, base: base)
        }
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

    @Test func pausedEditBlocksStalePlansOnlyInTheSelectedLinkedWorktree() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git)
        let linked = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: linked)
            try? FileManager.default.removeItem(at: root)
        }
        _ = try await git.git(root, ["worktree", "add", linked.path, "other"])
        let plan = try await git.interactiveRebasePlan(linked, base: base)
        let main = try await git.interactiveRebasePlan(root, base: base)
        var todo = plan.instructions
        todo[0].action = .edit
        _ = try await git.perform(linked, .interactiveRebase(plan, todo))

        let reopened = GitService()
        let state = try #require(await reopened.operationState(linked))
        #expect(state.isEditStop && state.canManage)
        #expect(try await reopened.operationState(root) == nil)
        #expect(try await reopened.interactiveRebasePlan(root, base: base) == main)
        await #expect(throws: InteractiveRebasePlanningError.operationInProgress(.rebase)) {
            try await reopened.perform(linked, .interactiveRebase(plan, todo))
        }
        #expect(try await reopened.operationState(linked) == state)
        #expect(try await reopened.headSummary(root).id == main.head)

        _ = try await reopened.perform(linked, .operation(state, .abort))
        #expect(try await reopened.interactiveRebasePlan(linked, base: base) == plan)
    }

    @Test func surfacesUnsupportedApplyRebaseWithoutAllowingNativeMutation() async throws {
        let git = GitService()
        let (root, base) = try await fixture(git, conflicting: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let feature = try await git.headSummary(root).id
        _ = try await git.git(root, ["switch", "-c", "upstream", base])
        try "Upstream\n".write(to: root.appendingPathComponent("work.txt"), atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stageAll)
        _ = try await git.perform(root, .commit("Upstream"))
        _ = try await git.git(root, ["switch", "main"])
        _ = try await git.git(root, ["rebase", "--apply", "upstream"], accepted: [1])

        let reopened = GitService()
        let active = try #require(await reopened.operationState(root))
        #expect(active.kind == .rebase && !active.canManage)
        await #expect(throws: InteractiveRebasePlanningError.operationInProgress(.rebase)) {
            try await reopened.interactiveRebasePlan(root, base: base)
        }
        await #expect(throws: GitFailure.self) {
            try await reopened.perform(root, .operation(active, .abort))
        }
        #expect(try await reopened.operationState(root) == active)
        _ = try await git.git(root, ["rebase", "--abort"])
        #expect(try await git.headSummary(root).id == feature)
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
