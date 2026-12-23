import Foundation

/// A disposable in-memory review workspace with fictional Canopy changes.
/// It has no transport, credentials, or repository write access.
public actor SampleReviewProvider: HostedReviewProvider {
    public nonisolated let repository = HostedRepository(remote: "sample", address: "git@github.com:canopy-example/canopy.git")!
    public nonisolated let account = HostingAccount(provider: .github, userID: "sample", username: "canopy-reviewer")
    private let revision = HostedRevision(head: String(repeating: "a", count: 40), base: String(repeating: "b", count: 40), start: nil)
    private var state: HostedRequestState = .open
    private var title = "Improve canopy navigation"
    private var description = "Add keyboard navigation and document the updated workspace controls."
    private var source = "feature/navigation"
    private var target = "main"
    private var requestedChanges = false
    private var notes = [HostedDiscussion(id: "sample-thread", anchor: HostedLineAnchor(path: "Sources/Navigation.swift", side: .new, line: 3),
        outdated: false, resolved: false, canReply: true,
        comments: [HostedReviewComment(id: "sample-comment", author: "morgan", body: "Can we cover the empty-list case in the keyboard navigation test?", kind: nil)])]

    public init() {}

    public func list(state: HostedRequestState, page: Int) -> HostedRequestPage {
        HostedRequestPage(requests: state == self.state && page == 1 ? [request] : [], hasMore: false)
    }

    public func detail(_ number: Int) throws -> HostedReviewRequest {
        guard number == 1 else { throw HostedReviewFailure.invalidInput }
        return request
    }

    public func capabilities() -> HostedReviewCapabilities {
        HostedReviewCapabilities(mergeMethods: [.merge, .squash, .rebase], requestChanges: true, canResolveDiscussions: true)
    }

    public func branches() -> HostedBranchCatalog {
        HostedBranchCatalog(names: ["main", "develop", "feature/navigation", "feature/search"], defaultBranch: "main")
    }

    public func branchRevision(source: String, target: String) throws -> HostedRevision {
        guard source != target, branches().names.contains(source), branches().names.contains(target) else { throw HostedReviewFailure.invalidInput }
        return revision
    }

    public func files(_ request: HostedReviewRequest) throws -> [HostedReviewFile] {
        [HostedReviewFile(path: "Sources/Navigation.swift", previousPath: nil, status: "modified",
            patch: "@@ -1,6 +1,8 @@\n struct Navigation {\n     func move(_ direction: Int) {\n-        selection += direction\n+        guard !items.isEmpty else { return }\n+        let next = selection + direction\n+        selection = min(max(next, 0), items.count - 1)\n         refresh()\n     }\n }", additions: 3, deletions: 1),
         HostedReviewFile(path: "README.md", previousPath: nil, status: "modified",
            patch: "@@ -1,3 +1,5 @@\n # Canopy\n \n-A sample workspace.\n+A sample workspace for tracking a small project.\n+\n+Use the arrow keys to navigate items.", additions: 3, deletions: 1)]
    }

    /// Fictional complete source at the sample's fixed head. Kept consistent
    /// with the synthetic patches and never read from a real repository.
    public func agentReviewContext(files: [HostedReviewFile], expectedRevision: String) throws -> AgentReviewContext {
        guard state == .open, expectedRevision == revision.head else { throw HostedReviewFailure.staleRevision }
        let sources = [
            "Sources/Navigation.swift": """
            struct Navigation {
                func move(_ direction: Int) {
                    guard !items.isEmpty else { return }
                    let next = selection + direction
                    selection = min(max(next, 0), items.count - 1)
                    refresh()
                }
            }

            // Navigation refreshes the current workspace after moving.
            """,
            "README.md": """
            # Canopy

            A sample workspace for tracking a small project.

            Use the arrow keys to navigate items.

            ## Workspace

            Canopy uses fictional items for local review.
            """
        ]
        return try AgentReviewContext.fromHosted(revision: revision.head, files: files, headSources: sources)
    }

    public func discussions(_ request: HostedReviewRequest) -> [HostedDiscussion] { notes }

    public func create(_ draft: HostedRequestDraft) throws -> HostedReviewRequest {
        guard draft.expectedRevision == revision else { throw HostedReviewFailure.staleRevision }
        title = draft.title
        description = draft.description
        source = draft.source
        target = draft.target
        requestedChanges = false
        state = .open
        notes = []
        return request
    }

    public func comment(_ request: HostedReviewRequest, body: String, anchor: HostedLineAnchor?) throws {
        try validateBody(body)
        let id = UUID().uuidString
        notes.append(HostedDiscussion(id: id, anchor: anchor, outdated: false, resolved: anchor == nil ? nil : false, canReply: true,
                                     comments: [HostedReviewComment(id: id, author: account.username, body: body, kind: nil)]))
    }

    public func reply(_ request: HostedReviewRequest, discussion: HostedDiscussion, body: String) throws {
        try validateBody(body)
        guard let position = notes.firstIndex(where: { $0.id == discussion.id }) else { throw HostedReviewFailure.invalidInput }
        let previous = notes[position]
        notes[position] = HostedDiscussion(id: previous.id, anchor: previous.anchor, outdated: false, resolved: previous.resolved, canReply: true,
            comments: previous.comments + [HostedReviewComment(id: UUID().uuidString, author: account.username, body: body, kind: nil)])
    }

    public func resolve(_ request: HostedReviewRequest, discussion: HostedDiscussion, resolved: Bool) throws {
        guard let position = notes.firstIndex(where: { $0.id == discussion.id }) else { throw HostedReviewFailure.invalidInput }
        let previous = notes[position]
        notes[position] = HostedDiscussion(id: previous.id, anchor: previous.anchor, outdated: false, resolved: resolved, canReply: true, comments: previous.comments)
    }

    public func review(_ request: HostedReviewRequest, decision: HostedReviewDecision, body: String) {
        if decision == .requestChanges { requestedChanges = true }
        if decision == .approve { requestedChanges = false }
        notes.append(HostedDiscussion(id: UUID().uuidString, anchor: nil, outdated: false, resolved: nil, canReply: false,
            comments: [HostedReviewComment(id: UUID().uuidString, author: account.username, body: body, kind: decision.rawValue)]))
    }

    public func merge(_ request: HostedReviewRequest, method: HostedMergeMethod) throws {
        guard state == .open, !requestedChanges else { throw HostedReviewFailure.blockedMerge }
        state = .merged
    }

    private var request: HostedReviewRequest {
        HostedReviewRequest(id: 1, title: title, description: description, author: "morgan", authorID: "fictional", sourceBranch: source,
                            targetBranch: target, sourceProject: repository.path, targetProject: repository.path, state: state, draft: false,
                            revision: revision, mergeable: state == .open && !requestedChanges,
                            mergeStatus: state == .open ? (requestedChanges ? "changes requested" : "clean") : "merged", changedFileCount: 2)
    }
}
