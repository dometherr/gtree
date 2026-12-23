import Foundation
import Testing
@testable import GtreeCore

extension GitServiceTests {
    @Test func repositoryInspectionDoesNotRunFilesystemMonitorHooks() async throws {
        let git = GitService()
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("gtree-fsmonitor-review-" + UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        try "sample\n".write(to: directory.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        _ = try await git.perform(directory, .stageAll)
        _ = try await git.perform(directory, .commit("Base"))

        let marker = directory.appendingPathComponent("monitor-ran")
        let hook = directory.appendingPathComponent(".git/fsmonitor-test")
        try "#!/bin/sh\ntouch monitor-ran\n".write(to: hook, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hook.path)
        _ = try await git.git(directory, ["config", "core.fsmonitor", hook.path])

        #expect(try await git.overview(directory).changes.isEmpty)
        #expect(!fm.fileExists(atPath: marker.path))

        // Prove the harmless hook would execute if the override were removed.
        _ = try await git.git(directory, ["-c", "core.fsmonitor=\(hook.path)", "status", "--porcelain=v1"])
        #expect(fm.fileExists(atPath: marker.path))
    }

    @Test func supportsUnbornBranchesAndUnusualPaths() async throws {
        let git = GitService()
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent("gtree-path-review-" + UUID().uuidString)
        let directory = parent.appendingPathComponent("repository\n")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: parent) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        let root = try await git.repository(directory)
        #expect(root.path == directory.standardizedFileURL.path)
        let initial = try await git.overview(directory)
        #expect(initial.headCommit == nil)
        _ = try await git.perform(directory, .branch("feature/initial", nil))
        #expect(try await git.overview(directory).branch == "feature/initial")

        let filename = "\u{0301}notes.txt"
        let changes = GitService.parseStatus("?? \(filename)\0")
        #expect(changes.first?.path == filename)
    }

    @Test func previewsRespectByteLimitsAndValidUnicode() async throws {
        let git = GitService()
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("gtree-preview-review-" + UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])

        let unicode = "Valid replacement character: \u{FFFD}\n"
        try Data(unicode.utf8).write(to: directory.appendingPathComponent("unicode.txt"))
        try Data([0xFF, 0xFE, 0xA0]).write(to: directory.appendingPathComponent("binary.dat"))
        try Data(repeating: 65, count: 2_000_001).write(to: directory.appendingPathComponent("large.txt"))
        _ = try await git.perform(directory, .stageAll)
        #expect(try await git.fileContents(directory, path: "unicode.txt", staged: true) == unicode)
        await #expect(throws: GitFailure.self) { try await git.fileContents(directory, path: "large.txt", staged: true) }
        await #expect(throws: GitFailure.self) { try await git.fileContents(directory, path: "binary.dat", staged: true) }

        // The old record separators are legal characters in commit subjects.
        let subject = "Control \u{1E} and \u{1F} separators"
        _ = try await git.perform(directory, .commit(subject))
        let repo = try await git.overview(directory)
        let commit = try #require(repo.headCommit)
        #expect(repo.commits.first?.subject == subject)
        #expect(try await git.fileContents(directory, path: "unicode.txt", staged: false, commit: commit) == unicode)
        await #expect(throws: GitFailure.self) { try await git.fileContents(directory, path: "large.txt", staged: false, commit: commit) }
    }

    @Test func mergeDetailsAndRenameDiffUseTheSameParent() async throws {
        let git = GitService()
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("gtree-merge-review-" + UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        try "Keep this content\n".write(to: directory.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)
        _ = try await git.perform(directory, .stageAll)
        _ = try await git.perform(directory, .commit("Base"))
        _ = try await git.perform(directory, .branch("feature/rename", nil))
        _ = try await git.git(directory, ["mv", "old.txt", "new.txt"])
        _ = try await git.perform(directory, .commit("Rename file"))
        _ = try await git.perform(directory, .switchBranch("main"))
        try "Already on main\n".write(to: directory.appendingPathComponent("main.txt"), atomically: true, encoding: .utf8)
        _ = try await git.perform(directory, .stageAll)
        _ = try await git.perform(directory, .commit("Main-only file"))
        _ = try await git.git(directory, ["merge", "--no-ff", "feature/rename", "-m", "Merge rename"])
        let repo = try await git.overview(directory)
        let id = try #require(repo.headCommit)
        let detail = try await git.detail(directory, id)
        #expect(detail.files.count == 1)
        let rename = try #require(detail.files.first)
        #expect(rename.path == "new.txt")
        #expect(rename.original == "old.txt")
        #expect(rename.status == "R")
        let patch = try await git.commitFileDiff(directory, id, rename.path, original: rename.original)
        #expect(patch.contains("rename from old.txt"))
        #expect(patch.contains("rename to new.txt"))
        #expect(!patch.contains("main.txt"))
    }
}
