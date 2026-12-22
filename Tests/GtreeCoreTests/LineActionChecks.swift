import Foundation
import Testing
@testable import GtreeCore

extension GitServiceTests {
    @Test func lineActions() async throws {
        let git = GitService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-lines-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        let name = "file with spaces.txt"
        let file = directory.appendingPathComponent(name)
        let original = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
        try original.write(to: file, atomically: true, encoding: .utf8)
        _ = try await git.perform(directory, .stageAll)
        _ = try await git.perform(directory, .commit("Base"))
        _ = try await git.git(directory, ["config", "diff.noprefix", "true"])
        let modified = original.replacingOccurrences(of: "line 2\n", with: "REPLACED\n").replacingOccurrences(of: "line 18\n", with: "SECOND\n")
        try modified.write(to: file, atomically: true, encoding: .utf8)
        func current(_ staged: Bool, path: String = name) async throws -> (Change, String, UnifiedDiff) {
            let repo = try await git.overview(directory)
            let file = try #require((staged ? repo.staged : repo.unstaged).first(where: { $0.path == path }))
            let patch = try await git.fileDiff(directory, file, staged: staged)
            return (file, patch, UnifiedDiff(patch))
        }
        let (change, patch, doc) = try await current(false)
        let first = Set(doc.lines.filter { $0.text == "line 2" || $0.text == "REPLACED" }.map(\.id))
        #expect(doc.supportsLineActions && first.count == 2)
        _ = try await git.performLineAction(directory, change: change, staged: false, expectedDiff: patch, selection: first, action: .stage)
        let partial = try await git.git(directory, ["show", ":\(name)"])
        #expect(partial == original.replacingOccurrences(of: "line 2\n", with: "REPLACED\n"))
        #expect((try? String(contentsOf: file, encoding: .utf8)) == modified)
        do {
            _ = try await git.performLineAction(directory, change: change, staged: false, expectedDiff: patch, selection: first, action: .stage)
            Issue.record("A stale selection must be rejected")
        } catch {}
        let (staged, stagedPatch, stagedDoc) = try await current(true)
        let add = Set(stagedDoc.lines.filter { $0.kind == .addition }.map(\.id))
        _ = try await git.performLineAction(directory, change: staged, staged: true, expectedDiff: stagedPatch, selection: add, action: .unstage)
        let withoutAddition = try await git.git(directory, ["show", ":\(name)"])
        #expect(withoutAddition == original.replacingOccurrences(of: "line 2\n", with: ""))
        #expect((try? String(contentsOf: file, encoding: .utf8)) == modified)
        let (unstaged, rejectPatch, rejectDoc) = try await current(false)
        let second = Set(rejectDoc.lines.filter { $0.text == "line 18" || $0.text == "SECOND" }.map(\.id))
        _ = try await git.performLineAction(directory, change: unstaged, staged: false, expectedDiff: rejectPatch, selection: second, action: .discard)
        #expect((try? String(contentsOf: file, encoding: .utf8)) == modified.replacingOccurrences(of: "SECOND\n", with: "line 18\n"))
        let unchangedIndex = try await git.git(directory, ["show", ":\(name)"])
        #expect(unchangedIndex == withoutAddition)

        let newName = "untracked file.txt"
        let newFile = directory.appendingPathComponent(newName)
        try "first\nsecond\nthird".write(to: newFile, atomically: true, encoding: .utf8)
        let (newChange, newPatch, newDoc) = try await current(false, path: newName)
        let third = Set(newDoc.lines.filter { $0.text == "third" }.map(\.id))
        _ = try await git.performLineAction(directory, change: newChange, staged: false, expectedDiff: newPatch, selection: third, action: .stage)
        let newPartial = try await git.git(directory, ["show", ":\(newName)"])
        #expect(newPartial == "third")
        #expect((try? String(contentsOf: newFile, encoding: .utf8)) == "first\nsecond\nthird")
        let (newStaged, newStagedPatch, newStagedDoc) = try await current(true, path: newName)
        _ = try await git.performLineAction(directory, change: newStaged, staged: true, expectedDiff: newStagedPatch, selection: Set(newStagedDoc.lines.filter(\.isChange).map(\.id)), action: .unstage)
        let files = try await git.git(directory, ["ls-files", "--", newName], literalPaths: true)
        #expect(files.isEmpty)

        // Reverse a partially staged deletion without touching the working-tree deletion.
        _ = try await git.perform(directory, .stageAll)
        _ = try await git.perform(directory, .commit("Second"))
        try FileManager.default.removeItem(at: file)
        let (deleted, deletedPatch, deletedDoc) = try await current(false)
        let removed = Set(deletedDoc.lines.filter { $0.kind == .deletion && $0.text == "line 1" }.map(\.id))
        _ = try await git.performLineAction(directory, change: deleted, staged: false, expectedDiff: deletedPatch, selection: removed, action: .stage)
        let partiallyDeleted = try await git.git(directory, ["show", ":\(name)"])
        #expect(!partiallyDeleted.hasPrefix("line 1\n") && partiallyDeleted.contains("line 3\n"))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        print("Line-action checks passed: partial staging, unstaging, discarding, stale protection, untracked files, deletion and no-newline handling.")
    }
}
