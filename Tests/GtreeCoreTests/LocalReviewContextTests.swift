import Foundation
import Testing
@testable import GtreeCore

struct LocalReviewContextTests {
    @Test func distinguishesLocalLayersAndFiltersSensitiveOrUnsupportedFiles() async throws {
        let git = GitService()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await git.git(root, ["init", "-b", "main"])
        _ = try await git.git(root, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(root, ["config", "user.email", "test@example.test"])
        _ = try await git.git(root, ["config", "commit.gpgsign", "false"])
        let tracked = root.appendingPathComponent("change.txt")
        try "original\n".write(to: tracked, atomically: true, encoding: .utf8)
        try "ignored.txt\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stageAll)
        _ = try await git.perform(root, .commit("Original"))
        try "index version\n".write(to: tracked, atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stage(["change.txt"]))
        try "working version\n".write(to: tracked, atomically: true, encoding: .utf8)
        for name in ["new.txt", ".env", "ignored.txt"] {
            try "\(name) contents\n".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try Data([0, 1, 2]).write(to: root.appendingPathComponent("binary"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: tracked)
        let before = try await git.git(root, ["status", "--porcelain=v1"])
        let review = try await git.localReviewContext(root)
        #expect(review.files.map(\.path) == ["Staged/change.txt", "Unstaged/change.txt", "Untracked/new.txt"])
        #expect(review.files[0].content.contains("+index version"))
        #expect(!review.files[0].content.contains("working version"))
        #expect(review.files[1].content.contains("-index version"))
        #expect(review.files[1].content.contains("+working version"))
        #expect(review.omittedFileCount == 3)
        #expect(try await git.git(root, ["status", "--porcelain=v1"]) == before)
        #expect(try await git.localReviewContext(root) == review)
        try "external edit\n".write(to: tracked, atomically: true, encoding: .utf8)
        #expect(try await git.localReviewContext(root) != review)
    }

    @Test func reviewsAnUnbornIndexAgainstTheEmptyTree() async throws {
        let git = GitService()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await git.git(root, ["init", "-b", "main"])
        try "initial text\n".write(to: root.appendingPathComponent("first.txt"), atomically: true, encoding: .utf8)
        _ = try await git.perform(root, .stage(["first.txt"]))
        let review = try await git.localReviewContext(root)
        #expect(review.revision.hasPrefix("local-unborn-"))
        #expect(try #require(review.files.first).content.contains("+initial text"))
    }
}
