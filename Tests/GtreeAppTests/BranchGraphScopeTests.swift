import Foundation
import Testing
@testable import Gtree
@testable import GtreeCore

struct BranchGraphScopeTests {
    @Test func focusedGraphKeepsMergedAncestryAndDropsUnrelatedTips() async throws {
        let git = GitService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Graph Tests"])
        _ = try await git.git(directory, ["config", "user.email", "graph@example.test"])
        _ = try await git.git(directory, ["config", "commit.gpgsign", "false"])
        _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Common ancestor"])
        let root = try await git.headSummary(directory).id

        _ = try await git.git(directory, ["switch", "-c", "feature/merged"])
        _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Merged work"])
        let merged = try await git.headSummary(directory).id
        _ = try await git.git(directory, ["switch", "main"])
        _ = try await git.git(directory, ["merge", "--no-ff", "--no-edit", "feature/merged"])
        let main = try await git.headSummary(directory).id

        _ = try await git.git(directory, ["switch", "-c", "feature/topic", root])
        try "Topic source\n".write(to: directory.appendingPathComponent("topic.txt"), atomically: true, encoding: .utf8)
        _ = try await git.git(directory, ["add", "--", "topic.txt"])
        _ = try await git.git(directory, ["commit", "-m", "Topic work", "-m", "Inspect this commit from the canvas."])
        let topic = try await git.headSummary(directory).id
        _ = try await git.git(directory, ["switch", "-c", "feature/unrelated", root])
        _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Unrelated work"])
        let unrelated = try await git.headSummary(directory).id
        _ = try await git.git(directory, ["switch", "main"])

        let local = try await git.overview(directory)
        let noTopic = BranchGraphScope(repository: local, topicID: nil, baseID: nil, includeRemote: true, focus: true)
        #expect(noTopic.topic == nil && noTopic.base?.commit == main)
        #expect(noTopic.focusedPair == nil)
        #expect(!noTopic.hasRemoteBranches && !noTopic.includesRemoteBranches)
        #expect(noTopic.tips.contains(unrelated))
        let sameRef = BranchGraphScope(repository: local, topicID: "refs/heads/main", baseID: nil,
                                       includeRemote: false, focus: true)
        #expect(sameRef.focusedPair == nil)
        #expect(sameRef.tips == noTopic.tips)

        _ = try await git.git(directory, ["switch", "-c", "remote-fixture", root])
        _ = try await git.git(directory, ["commit", "--allow-empty", "-m", "Remote-tracking work"])
        let remote = try await git.headSummary(directory).id
        _ = try await git.git(directory, ["switch", "main"])
        _ = try await git.git(directory, ["update-ref", "refs/remotes/origin/review", remote])
        _ = try await git.git(directory, ["branch", "-D", "remote-fixture"])
        let repository = try await git.overview(directory)

        let topicID = "refs/heads/feature/topic"
        let allLocal = BranchGraphScope(repository: repository, topicID: topicID, baseID: nil, includeRemote: false, focus: false)
        #expect(allLocal.hasRemoteBranches && !allLocal.branches.contains { $0.commit == remote })
        let localGraph = try await git.branchGraph(directory, tips: allLocal.tips)
        #expect(localGraph.nodes.contains { $0.id == unrelated })
        #expect(!localGraph.nodes.contains { $0.id == remote })

        let all = BranchGraphScope(repository: repository, topicID: topicID, baseID: nil, includeRemote: true, focus: false)
        #expect(all.branches.contains { $0.id == "refs/remotes/origin/review" })
        let allGraph = try await git.branchGraph(directory, tips: all.tips)
        #expect(allGraph.nodes.contains { $0.id == remote })

        let focused = BranchGraphScope(repository: repository, topicID: topicID, baseID: nil, includeRemote: true, focus: true)
        #expect(Set(focused.tips) == [main, topic])
        let graph = try await git.branchGraph(directory, tips: focused.tips)
        #expect(Set(graph.nodes.map(\.id)) == [main, merged, topic, root])
        #expect(focused.branches.contains { $0.commit == merged })
        let detail = try await git.detail(directory, topic, outputLimit: 2_000_000, localOnly: true)
        #expect(detail.message.contains("Inspect this commit from the canvas."))
        #expect(detail.files.map(\.path) == ["topic.txt"])
        let diff = try await git.commitFileDiff(directory, topic, "topic.txt", localOnly: true)
        #expect(diff.contains("+Topic source"))

        let remoteTopic = BranchGraphScope(repository: repository, topicID: "refs/remotes/origin/review", baseID: nil,
                                           includeRemote: true, focus: true)
        #expect(Set(remoteTopic.tips) == [main, remote])
        let hiddenRemoteTopic = BranchGraphScope(repository: repository, topicID: "refs/remotes/origin/review", baseID: nil,
                                                 includeRemote: false, focus: true)
        #expect(hiddenRemoteTopic.focusedPair == nil)
        #expect(hiddenRemoteTopic.tips == allLocal.tips)

        let otherBase = BranchGraphScope(repository: repository, topicID: topicID, baseID: "refs/heads/feature/unrelated",
                                         includeRemote: false, focus: true)
        #expect(Set(otherBase.tips) == [unrelated, topic])
        #expect(otherBase.current?.commit == main)
        #expect(try await git.headSummary(directory).id == main)
        #expect(try await git.git(directory, ["status", "--porcelain"]).isEmpty)
    }

    @MainActor @Test func openingGraphFromHistoryKeepsTheHistoryQueryAndReference() {
        let model = WorkspaceModel()
        let reference = Ref(id: "refs/heads/main", commit: "main", name: "main", kind: "local", upstream: "", tracking: "")
        model.query = "merge"
        model.ref = reference
        model.openBranchGraph()
        #expect(model.tab == .branchGraph)
        #expect(!WorkspaceTab.sidebarTabs.contains(.branchGraph))
        #expect(model.navigationSelected(.history))
        model.navigate(.history)
        #expect(model.tab == .history)
        #expect(model.query == "merge")
        #expect(model.ref == reference)
    }
}
