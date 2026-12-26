import Foundation
import Testing
@testable import GtreeCore

struct TagDeletionTests {
    @Test func deletesOnlyTheConfirmedLocalTagObject() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let local = root.appendingPathComponent("local")
        let remote = root.appendingPathComponent("remote.git")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let git = GitService()
        _ = try await git.git(local, ["init", "--initial-branch=main"])
        _ = try await git.git(local, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(local, ["config", "user.email", "test@example.test"])
        _ = try await git.git(local, ["config", "commit.gpgsign", "false"])
        _ = try await git.git(local, ["config", "tag.gpgsign", "false"])
        _ = try await git.git(local, ["commit", "--allow-empty", "-m", "Sample"])
        _ = try await git.git(local, ["tag", "-a", "demo/v1", "-m", "Original annotation"])
        let id = "refs/tags/demo/v1"
        let original = try #require(try await git.overview(local).refs.first { $0.id == id })
        #expect(original.objectID != original.commit)
        _ = try await git.git(root, ["clone", "--bare", "--no-hardlinks", local.path, remote.path])
        _ = try await git.git(local, ["remote", "add", "origin", remote.path])

        _ = try await git.git(local, ["tag", "-fa", "demo/v1", "-m", "Replacement annotation"])
        let moved = try #require(try await git.overview(local).refs.first { $0.id == id })
        #expect(moved.commit == original.commit)
        #expect(moved.objectID != original.objectID)
        await #expect(throws: GitFailure.self) { try await git.perform(local, .deleteTag(original)) }
        #expect(try await git.overview(local).refs.contains(moved))

        let branch = try #require(try await git.overview(local).refs.first { $0.id == "refs/heads/main" })
        await #expect(throws: GitFailure.self) { try await git.perform(local, .deleteTag(branch)) }
        _ = try await git.perform(local, .deleteTag(moved))
        #expect(try await git.overview(local).refs.allSatisfy { $0.id != id })
        let remoteObject = try await git.git(remote, ["show-ref", "--verify", "--hash", id])
        #expect(remoteObject.trimmingCharacters(in: .newlines) == original.objectID)
        #expect(try await git.git(local, ["rev-parse", "HEAD"]).trimmingCharacters(in: .newlines) == moved.commit)
    }
}
