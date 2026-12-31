import Foundation
import Testing
@testable import Gtree
@testable import GtreeCore

@MainActor
struct LocalReviewResultTests {
    @Test func mapsOnlyApprovedChangedLinesToTheCorrectPreviewLayer() async throws {
        let git = GitService()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await git.git(root, ["init", "-b", "main"])
        _ = try await git.git(root, ["config", "user.name", "Gtree Test"])
        _ = try await git.git(root, ["config", "user.email", "test@example.test"])
        _ = try await git.git(root, ["config", "commit.gpgsign", "false"])
        let shared = root.appendingPathComponent("Settings.txt")
        try "unchanged\noriginal\n".write(to: shared, atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stageAll)
        _ = try await git.perform(root, .commit("Fixture"))
        try "unchanged\nindex version\n".write(to: shared, atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stage(["Settings.txt"]))
        try "unchanged\nworking version\n".write(to: shared, atomically: true, encoding: .utf8)
        for index in 1...21 {
            try "new fixture \(index)\n".write(to: root.appendingPathComponent("New-\(index).txt"), atomically: true, encoding: .utf8)
        }
        try "fictional excluded configuration\n".write(to: root.appendingPathComponent(".env"), atomically: true, encoding: .utf8)

        let overview = try await git.overview(root)
        #expect(overview.changes.count == 23)
        let clock = ContinuousClock()
        let start = clock.now
        let context = try await git.localReviewContext(root)
        print("23-change local review context: \(start.duration(to: clock.now))")
        #expect(context.files.count == 23)
        #expect(context.omittedFileCount == 1)
        let output = AgentReviewOutput(summary: "Mock review", findings: [
            finding("Staged/Settings.txt", "new", 2),
            finding("Unstaged/Settings.txt", "old", 2),
            finding("Untracked/New-1.txt", "new", 1),
            finding("Staged/Settings.txt", "new", 1),
            finding("Staged/Settings.txt", "new", 200),
            finding("Untracked/.env", "new", 1),
            finding("Untracked/New-1.txt", "old", 1),
            finding("Staged/Settings.txt", "new", 2)
        ], title: nil, description: nil)
        let result = LocalReviewResult(repository: root, context: context, output: output)
        #expect(result.findings.count == 3)
        let tracked = try #require(overview.changes.first { $0.path == "Settings.txt" })
        let untracked = try #require(overview.changes.first { $0.path == "New-1.txt" })
        let staged = LocalReviewFile(tracked, staged: true)
        let unstaged = LocalReviewFile(tracked, staged: false)
        let stagedPatch = try await git.fileDiff(root, tracked, staged: true)
        let unstagedPatch = try await git.fileDiff(root, tracked, staged: false)
        let untrackedPatch = try await git.fileDiff(root, untracked, staged: false)
        let stagedLines = UnifiedDiff(stagedPatch).lines
        let unstagedLines = UnifiedDiff(unstagedPatch).lines
        #expect(result.count(for: staged) == 1)
        #expect(result.count(for: unstaged) == 1)
        #expect(result.items(for: staged, lines: stagedLines).new.count == 1)
        #expect(result.items(for: unstaged, lines: unstagedLines).old.count == 1)
        #expect(result.items(for: staged, lines: unstagedLines).isEmpty)
        #expect(result.items(for: LocalReviewFile(untracked, staged: false), lines: UnifiedDiff(untrackedPatch).lines).new.count == 1)

        let otherContext = stagedPatch.replacingOccurrences(of: " unchanged\n", with: " edited context\n")
        #expect(otherContext != stagedPatch)
        #expect(result.items(for: staged, lines: UnifiedDiff(otherContext).lines).isEmpty)
        let narrowerPatch = stagedPatch.replacingOccurrences(of: "@@ -1,2 +1,2 @@", with: "@@ -2 +2 @@")
            .replacingOccurrences(of: " unchanged\n", with: "")
        #expect(result.items(for: staged, lines: UnifiedDiff(narrowerPatch).lines).new.count == 1)
        let sourceWithoutNewline = untrackedPatch + "\\ No newline at end of file\n"
        #expect(result.items(for: LocalReviewFile(untracked, staged: false),
                             lines: UnifiedDiff(sourceWithoutNewline).lines).isEmpty)

        let workspace = WorkspaceModel()
        workspace.repo = overview
        workspace.navigate(.changes)
        workspace.acceptLocalReview(result)
        let old = try #require(result.findings.first { $0.file == unstaged })
        workspace.openLocalFinding(old)
        #expect(workspace.selectedFile?.change.path == tracked.path)
        #expect(workspace.selectedFile?.staged == false)
        #expect(workspace.localReviewNavigation?.finding.anchor.side == .old)
        try "unchanged\nsame status edit\n".write(to: shared, atomically: true, encoding: .utf8)
        #expect(try await git.localReviewContext(root) != context)
        let changedPatch = try await git.fileDiff(root, tracked, staged: false)
        #expect(result.items(for: unstaged, lines: UnifiedDiff(changedPatch).lines).isEmpty)
        workspace.inspectorVisible = false
        await workspace.revalidateLocalReview(id: result.id)
        #expect(workspace.localReviewNavigation == nil)
        #expect(workspace.localReviewResult?.count(for: unstaged) == 0)
        workspace.repo = nil
        #expect(workspace.localReviewResult == nil)
    }

    private func finding(_ path: String, _ side: String, _ line: Int) -> AgentReviewFinding {
        AgentReviewFinding(path: path, side: side, line: line, severity: "medium",
                           message: "Fictional evidence", category: .correctness)
    }
}
