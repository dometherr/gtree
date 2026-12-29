import Foundation
import Testing
@testable import GtreeCore

@Suite struct WorkingFileTests {
    @Test func discardAndRemovePreserveStagedContent() async throws {
        try await withRepository { git, root in
            let selected = root.appendingPathComponent("tracked.txt")
            let deleted = root.appendingPathComponent("folder/deleted.txt")
            try "index".write(to: selected, atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .stage(["tracked.txt"]))
            try Data([0, 255]).write(to: selected)
            let discard = try await prepare(.discard, "tracked.txt", git, root)
            try "changed after confirmation".write(to: selected, atomically: true, encoding: .utf8)
            await #expect(throws: GitFailure.self) { try await git.perform(root, .workingFile(discard)) }
            #expect(try String(contentsOf: selected, encoding: .utf8) == "changed after confirmation")

            let current = try await prepare(.discard, "tracked.txt", git, root)
            _ = try await git.perform(root, .workingFile(current))
            #expect(try String(contentsOf: selected, encoding: .utf8) == "index")
            #expect(try await git.git(root, ["show", ":tracked.txt"]) == "index")

            let remove = try await prepare(.remove, "tracked.txt", git, root)
            _ = try await git.perform(root, .workingFile(remove))
            #expect(!FileManager.default.fileExists(atPath: selected.path))
            #expect(try await git.git(root, ["show", ":tracked.txt"]) == "index")

            try FileManager.default.removeItem(at: deleted.deletingLastPathComponent())
            let restore = try await prepare(.discard, "folder/deleted.txt", git, root)
            _ = try await git.perform(root, .workingFile(restore))
            #expect(try String(contentsOf: deleted, encoding: .utf8) == "baseline")
        }
    }

    @Test func removalTreatsSymlinksLiterallyAndLeavesOtherFiles() async throws {
        try await withRepository { git, root in
            let target = root.appendingPathComponent("tracked.txt")
            let link = root.appendingPathComponent("link")
            let magic = ":(glob)*"
            let literal = root.appendingPathComponent(magic)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            try "literal".write(to: literal, atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .workingFile(prepare(.remove, "link", git, root)))
            _ = try await git.perform(root, .workingFile(prepare(.remove, magic, git, root)))
            #expect(!FileManager.default.fileExists(atPath: link.path))
            #expect(!FileManager.default.fileExists(atPath: literal.path))
            #expect(try String(contentsOf: target, encoding: .utf8) == "baseline")
        }
    }

    @Test func fileStashCapturesOnlyTheSelectedFile() async throws {
        try await withRepository { git, root in
            let selected = root.appendingPathComponent("tracked.txt")
            let unrelated = root.appendingPathComponent("other.txt")
            try "unrelated".write(to: unrelated, atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .stage(["other.txt"]))
            try "index change".write(to: selected, atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .stage(["tracked.txt"]))
            try "working change".write(to: selected, atomically: true, encoding: .utf8)
            await #expect(throws: GitFailure.self) { try await prepare(.stash, "tracked.txt", git, root) }
            #expect(try await git.git(root, ["stash", "list"]).isEmpty)
            _ = try await git.perform(root, .unstage(["other.txt"]))
            _ = try await git.perform(root, .workingFile(prepare(.stash, "tracked.txt", git, root)))
            #expect(try String(contentsOf: selected, encoding: .utf8) == "baseline")
            #expect(try String(contentsOf: unrelated, encoding: .utf8) == "unrelated")
            #expect(try await git.git(root, ["show", "stash@{0}^2:tracked.txt"]) == "index change")
            #expect(try await git.git(root, ["show", "stash@{0}:tracked.txt"]) == "working change")
            #expect(try await git.git(root, ["stash", "show", "--include-untracked", "--name-only"]) == "tracked.txt\n")

            let untracked = ":(glob)*"
            try "untracked".write(to: root.appendingPathComponent(untracked), atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .workingFile(prepare(.stash, untracked, git, root)))
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(untracked).path))
            #expect(try String(contentsOf: unrelated, encoding: .utf8) == "unrelated")
            _ = try await git.perform(root, .stashApply("stash@{0}"))
            #expect(try String(contentsOf: root.appendingPathComponent(untracked), encoding: .utf8) == "untracked")
        }
    }

    @Test func discardAllRestoresTheIndexAndRemovesOnlyListedUntrackedFiles() async throws {
        try await withRepository { git, root in
            let fm = FileManager.default
            let tracked = root.appendingPathComponent("tracked.txt")
            let deleted = root.appendingPathComponent("folder/deleted.txt")
            let ignored = root.appendingPathComponent("ignored.txt")
            let untracked = root.appendingPathComponent(":(glob)*\nspare")
            try "ignored.txt\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .stage([".gitignore"]))
            try "staged".write(to: tracked, atomically: true, encoding: .utf8)
            _ = try await git.perform(root, .stage(["tracked.txt"]))
            try "worktree".write(to: tracked, atomically: true, encoding: .utf8)
            try fm.removeItem(at: deleted)
            try "scratch".write(to: untracked, atomically: true, encoding: .utf8)
            try "ignored".write(to: ignored, atomically: true, encoding: .utf8)
            let index = try await git.git(root, ["write-tree"])

            let plan = try await git.prepareDiscardAll(root, expected: git.status(root).filter(\.isUnstaged))
            #expect(plan.trackedCount == 2)
            #expect(plan.untrackedCount == 1)
            _ = try await git.perform(root, .discardAll(plan))
            #expect(try await git.git(root, ["write-tree"]) == index)
            #expect(try await git.status(root).filter(\.isUnstaged).isEmpty)
            #expect(try String(contentsOf: tracked, encoding: .utf8) == "staged")
            #expect(try String(contentsOf: deleted, encoding: .utf8) == "baseline")
            #expect(try String(contentsOf: ignored, encoding: .utf8) == "ignored")
            #expect(!fm.fileExists(atPath: untracked.path))
        }
    }

    @Test func discardAllCompletesWhenWorkingFilesShareAnInode() async throws {
        try await withRepository { git, root in
            let fm = FileManager.default
            let tracked = root.appendingPathComponent("tracked.txt")
            let first = root.appendingPathComponent("a-link.txt")
            let second = root.appendingPathComponent("b-link.txt")
            let last = root.appendingPathComponent("z-scratch.txt")
            try "working".write(to: tracked, atomically: true, encoding: .utf8)
            try fm.linkItem(at: tracked, to: first)
            try fm.linkItem(at: tracked, to: second)
            try "scratch".write(to: last, atomically: true, encoding: .utf8)
            let plan = try await git.prepareDiscardAll(root, expected: git.status(root).filter(\.isUnstaged))
            _ = try await git.perform(root, .discardAll(plan))
            #expect(try await git.status(root).isEmpty)
            #expect(try String(contentsOf: tracked, encoding: .utf8) == "baseline")
            #expect(!fm.fileExists(atPath: first.path))
            #expect(!fm.fileExists(atPath: second.path))
            #expect(!fm.fileExists(atPath: last.path))
        }
    }

    @Test func discardAllRejectsStaleAndUnsupportedPlansBeforeChangingFiles() async throws {
        try await withRepository { git, root in
            let tracked = root.appendingPathComponent("tracked.txt")
            let other = root.appendingPathComponent("other.txt")
            try "initial edits".write(to: tracked, atomically: true, encoding: .utf8)
            try "other edits".write(to: other, atomically: true, encoding: .utf8)
            let plan = try await git.prepareDiscardAll(root, expected: git.status(root).filter(\.isUnstaged))
            try "newer edits".write(to: tracked, atomically: true, encoding: .utf8)
            await #expect(throws: GitFailure.self) { try await git.perform(root, .discardAll(plan)) }
            #expect(try String(contentsOf: tracked, encoding: .utf8) == "newer edits")
            #expect(try String(contentsOf: other, encoding: .utf8) == "other edits")

            let nested = root.appendingPathComponent("nested")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            _ = try await git.git(nested, ["init"])
            await #expect(throws: GitFailure.self) {
                try await git.prepareDiscardAll(root, expected: git.status(root).filter(\.isUnstaged))
            }
            #expect(try String(contentsOf: other, encoding: .utf8) == "other edits")
            #expect(FileManager.default.fileExists(atPath: nested.appendingPathComponent(".git").path))
        }
    }

    private func prepare(_ action: WorkingFileAction, _ path: String, _ git: GitService, _ root: URL) async throws -> WorkingFilePlan {
        let change = try #require(await git.status(root).first { $0.path == path })
        return try await git.prepareWorkingFile(root, change: change, action: action)
    }

    private func withRepository(_ verify: (GitService, URL) async throws -> Void) async throws {
        let git = GitService()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-working-actions-\(UUID())")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("folder"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await git.git(root, ["init", "-b", "main"])
        _ = try await git.git(root, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(root, ["config", "user.email", "test@example.test"])
        for path in ["tracked.txt", "other.txt", "folder/deleted.txt"] {
            try "baseline".write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        _ = try await git.perform(root, .stageAll)
        _ = try await git.perform(root, .commit("Baseline"))
        try await verify(git, root)
    }
}
