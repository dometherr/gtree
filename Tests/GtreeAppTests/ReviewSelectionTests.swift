import Foundation
import Testing
@testable import Gtree
@testable import GtreeCore

@MainActor
struct ReviewSelectionTests {
    @Test func repeatedSelectionAndCachedSwitchesDoNotReloadOrResetThePreview() async throws {
        let provider = DelayedReviewProvider()
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        model.startSample(using: provider)
        try await waitForRead(model)
        let first = try #require(model.requests.first)
        let second = try #require(model.requests.last)
        let selected = try #require(model.files.last)
        model.selectedFile = selected
        model.comment = "Unsubmitted comment"
        let initial = await provider.counts
        for _ in 0..<10 { model.select(first) }
        #expect(!model.loading)
        #expect(model.selectedFile == selected)
        #expect(model.comment == "Unsubmitted comment")
        #expect(await provider.counts == initial)

        model.select(second)
        for _ in 0..<10 { model.select(second) }
        try await waitForRead(model)
        #expect(model.request?.id == second.id)
        let afterSecond = await provider.counts
        #expect(afterSecond.detail == initial.detail + 1)
        #expect(afterSecond.files == initial.files + 1)
        #expect(afterSecond.discussions == initial.discussions + 1)

        model.select(first)
        #expect(!model.loading)
        #expect(model.request?.id == first.id)
        #expect(model.selectedFile == selected)
        #expect(await provider.counts == afterSecond)
        model.select(second)
        #expect(!model.loading)
        #expect(model.request?.id == second.id)
        #expect(await provider.counts == afterSecond)
    }

    @Test func refreshKeepsImmutableFilesAndUpdatesDiscussionsUntilRevisionChanges() async throws {
        let provider = DelayedReviewProvider()
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        model.startSample(using: provider)
        try await waitForRead(model)
        let selected = try #require(model.files.last)
        model.selectedFile = selected
        let initial = await provider.counts
        let finding = AgentReviewFinding(path: selected.path, side: "new", line: 1, severity: "low", message: "Fixture")
        #expect(model.reviewAnchor(for: finding) != nil)
        await provider.addDiscussion()
        model.refresh()
        #expect(model.selectedFile == selected)
        #expect(!model.files.isEmpty)
        let switched = try #require(model.files.first)
        model.selectedFile = switched
        try await waitForRead(model)
        #expect(model.selectedFile == switched)
        #expect(model.discussions.count == 1)
        #expect(await provider.counts.detail == initial.detail + 1)
        #expect(await provider.counts.files == initial.files)
        #expect(await provider.counts.discussions == initial.discussions + 1)

        await provider.advanceRevision()
        model.refresh()
        try await waitForRead(model)
        #expect(model.request?.revision?.head == String(repeating: "c", count: 40))
        #expect(await provider.counts.files == initial.files + 1)
        #expect(model.selectedFile?.patch?.contains("new revision") == true)
        #expect(model.reviewAnchor(for: finding) == nil)
        let updated = AgentReviewFinding(path: selected.path, side: "new", line: 2, severity: "low", message: "Fixture")
        #expect(model.reviewAnchor(for: updated)?.line == 2)
    }

    @Test func canceledSlowSelectionCannotOverwriteARestoredSnapshot() async throws {
        let provider = DelayedReviewProvider()
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        model.startSample(using: provider)
        try await waitForRead(model)
        let first = try #require(model.requests.first)
        let second = try #require(model.requests.last)
        model.select(second)
        model.select(first)
        #expect(!model.loading)
        #expect(model.request?.id == first.id)
        try await Task.sleep(for: .milliseconds(140))
        #expect(model.request?.id == first.id)
        #expect(model.files.count == 2)
        #expect(model.agentReview.key == model.privateReviewKey)
    }

    @Test func returningToWarmRequestStatesRestoresTheListAndDiffWithoutProviderCalls() async throws {
        let provider = DelayedReviewProvider()
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        model.startSample(using: provider)
        try await waitForRead(model)
        let selected = try #require(model.files.last)
        model.selectedFile = selected
        model.chooseState(.merged)
        try await waitForRead(model)
        #expect(model.request?.state == .merged)
        model.chooseState(.closed)
        try await waitForRead(model)
        #expect(model.request?.state == .closed)
        let calls = await provider.counts
        let start = ContinuousClock.now
        for _ in 0..<4 {
            model.chooseState(.open)
            #expect(model.selectedFile == selected && !model.loading)
            model.chooseState(.merged)
            #expect(model.request?.state == .merged && !model.loading)
            model.chooseState(.closed)
            #expect(model.request?.state == .closed && !model.loading)
        }
        print("Warm request-state transitions: 12 switches in \(start.duration(to: .now))")
        #expect(await provider.counts == calls)
    }

    @Test func coldFilesAppearBeforeSlowDiscussionsAndReviewActionsStayGated() async throws {
        let provider = DelayedReviewProvider()
        await provider.slowDiscussions()
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        model.startSample(using: provider)
        for _ in 0..<150 where model.files.isEmpty && model.loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.request != nil)
        #expect(!model.files.isEmpty && model.selectedFile != nil)
        #expect(model.loading && model.filesReady && !model.discussionsReady && !model.reviewReady && !model.canRunAIReview)
        try await waitForRead(model)
        #expect(model.reviewReady && model.canRunAIReview)
    }

    @Test func discussionsAppearBeforeSlowFilesAndReviewActionsStayGated() async throws {
        let provider = DelayedReviewProvider()
        await provider.addDiscussion()
        await provider.slowFiles()
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        model.startSample(using: provider)
        for _ in 0..<150 where !model.discussionsReady && model.loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.request != nil && model.discussions.count == 1)
        #expect(model.discussionsReady && !model.filesReady && model.selectedFile == nil)
        #expect(model.loading && !model.reviewReady && !model.canRunAIReview)
        try await waitForRead(model)
        #expect(model.filesReady && model.discussionsReady && model.reviewReady && model.canRunAIReview)
    }

    @Test func inlineReplyTargetsTheSelectedSampleThreadAndPreservesTheSideDraft() async throws {
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        model.startSample()
        try await waitForRead(model)
        let request = try #require(model.request)
        let thread = try #require(model.discussions.first { $0.anchor != nil })
        model.comment = "Side panel draft"
        var sent = false
        model.publishInlineReply("Inline fixture reply", to: thread, in: request) { sent = true }
        for _ in 0..<200 where model.writing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(sent && !model.failed)
        #expect(model.comment == "Side panel draft")
        #expect(model.discussions.first { $0.id == thread.id }?.comments.last?.body == "Inline fixture reply")

        model.chooseState(.merged)
        try await waitForRead(model)
        sent = false
        model.publishInlineReply("Stale fixture reply", to: thread, in: request) { sent = true }
        #expect(!model.writing && !sent)
    }

    @Test func resolutionUsesTheCurrentSampleThreadAndRejectsStaleActions() async throws {
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(),
                                      service: HostingAccountService())
        model.startSample()
        try await waitForRead(model)
        let request = try #require(model.request)
        let thread = try #require(model.discussions.first { $0.resolved == false })
        let anchor = try #require(thread.anchor)
        let stale = HostedDiscussion(id: thread.id,
            anchor: HostedLineAnchor(path: anchor.path, side: anchor.side, line: anchor.line + 1),
            outdated: false, resolved: false, canReply: thread.canReply, comments: thread.comments)
        model.comment = "Unsubmitted side-panel draft"
        model.resolve(stale, resolved: true, in: request)
        #expect(!model.writing)

        model.resolve(thread, resolved: true, in: request)
        #expect(model.writing)
        for _ in 0..<200 where model.writing { try await Task.sleep(for: .milliseconds(10)) }
        let resolved = try #require(model.discussions.first { $0.id == thread.id })
        #expect(resolved.resolved == true)
        #expect(resolved.comments == thread.comments)
        #expect(model.comment == "Unsubmitted side-panel draft")

        model.resolve(thread, resolved: true, in: request)
        #expect(!model.writing)
        model.resolve(resolved, resolved: false, in: request)
        for _ in 0..<200 where model.writing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.discussions.first { $0.id == thread.id }?.resolved == false)
        #expect(!model.failed)

        model.chooseState(.merged)
        try await waitForRead(model)
        model.resolve(thread, resolved: true, in: request)
        #expect(!model.writing)
    }

    private func waitForRead(_ model: HostedReviewModel) async throws {
        for _ in 0..<200 where model.loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!model.loading)
        #expect(!model.failed)
    }
}

private actor DelayedReviewProvider: HostedReviewProvider {
    struct Counts: Equatable, Sendable {
        var lists = 0
        var detail = 0
        var files = 0
        var discussions = 0
    }
    private(set) var counts = Counts()
    nonisolated let repository = HostedRepository(remote: "sample", address: "git@github.com:canopy-example/canopy.git")!
    nonisolated let account = HostingAccount(provider: .github, userID: "sample", username: "canopy-reviewer")
    private var head = String(repeating: "a", count: 40)
    private var notes: [HostedDiscussion] = []
    private var discussionDelay: Duration = .milliseconds(40)
    private var fileDelay: Duration = .milliseconds(40)

    func list(state: HostedRequestState, page: Int) -> HostedRequestPage {
        counts.lists += 1
        let requests = switch state { case .open: [request(1), request(2)]; case .merged: [request(3)]; case .closed: [request(4)] }
        return HostedRequestPage(requests: requests, hasMore: false)
    }
    func detail(_ number: Int) async throws -> HostedReviewRequest {
        counts.detail += 1
        try await Task.sleep(for: .milliseconds(40))
        return request(number)
    }
    func capabilities() -> HostedReviewCapabilities {
        HostedReviewCapabilities(mergeMethods: [.squash], requestChanges: true, canResolveDiscussions: true)
    }
    func branches() -> HostedBranchCatalog { HostedBranchCatalog(names: [], defaultBranch: nil) }
    func branchRevision(source: String, target: String) throws -> HostedRevision { throw HostedReviewFailure.unsupportedAction }
    func files(_ request: HostedReviewRequest) async throws -> [HostedReviewFile] {
        counts.files += 1
        try await Task.sleep(for: fileDelay)
        let newRevision = head.hasPrefix("c")
        let text = newRevision ? "new revision" : "initial revision"
        let line = newRevision ? 2 : 1
        return ["First.swift", "Second.swift"].map { path in
            HostedReviewFile(path: path, previousPath: nil, status: "added", patch: "@@ -0,0 +\(line) @@\n+\(text)", additions: 1, deletions: 0)
        }
    }
    func discussions(_ request: HostedReviewRequest) async throws -> [HostedDiscussion] {
        counts.discussions += 1
        try await Task.sleep(for: discussionDelay)
        return notes
    }
    func slowDiscussions() { discussionDelay = .milliseconds(600) }
    func slowFiles() { fileDelay = .milliseconds(600) }
    func addDiscussion() {
        notes = [HostedDiscussion(id: "reply", anchor: nil, outdated: false, resolved: nil, canReply: false,
                                  comments: [HostedReviewComment(id: "comment", author: "sample", body: "Local reply", kind: nil)])]
    }
    func advanceRevision() { head = String(repeating: "c", count: 40) }
    func create(_ draft: HostedRequestDraft) throws -> HostedReviewRequest { throw HostedReviewFailure.unsupportedAction }
    func comment(_ request: HostedReviewRequest, body: String, anchor: HostedLineAnchor?) throws { throw HostedReviewFailure.unsupportedAction }
    func reply(_ request: HostedReviewRequest, discussion: HostedDiscussion, body: String) throws { throw HostedReviewFailure.unsupportedAction }
    func resolve(_ request: HostedReviewRequest, discussion: HostedDiscussion, resolved: Bool) throws { throw HostedReviewFailure.unsupportedAction }
    func review(_ request: HostedReviewRequest, decision: HostedReviewDecision, body: String) throws { throw HostedReviewFailure.unsupportedAction }
    func merge(_ request: HostedReviewRequest, method: HostedMergeMethod) throws { throw HostedReviewFailure.unsupportedAction }

    private func request(_ id: Int) -> HostedReviewRequest {
        HostedReviewRequest(id: id, title: "Sample request \(id)", description: "", author: "morgan", authorID: "fictional",
                            sourceBranch: "feature/\(id)", targetBranch: "main", sourceProject: repository.path, targetProject: repository.path,
                            state: id == 3 ? .merged : id == 4 ? .closed : .open, draft: false, revision: HostedRevision(head: head, base: String(repeating: "b", count: 40), start: nil),
                            mergeable: true, mergeStatus: "clean", changedFileCount: 2)
    }
}
