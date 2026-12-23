import Foundation

public struct GitHubReviewProvider: HostedReviewProvider {
    public let repository: HostedRepository
    public let account: HostingAccount
    private let service: HostingAccountService
    private var project: String { "/repos/\(repository.path)" }

    public init(repository: HostedRepository, account: HostingAccount, service: HostingAccountService) throws {
        guard repository.provider == .github, account.provider == .github else { throw HostingFailure.authorizationRequired }
        self.repository = repository
        self.account = account
        self.service = service
    }

    public func list(state: HostedRequestState, page: Int) async throws -> HostedRequestPage {
        guard (1...1000).contains(page) else { throw HostedReviewFailure.invalidInput }
        let response = try await fetch("/pulls", query: [URLQueryItem(name: "state", value: state == .open ? "open" : "closed")] + paging(page))
        let values: [Pull] = try decode(response)
        let requests = try values.map(normalize).filter { $0.state == state }
        return HostedRequestPage(requests: requests, hasMore: hasNext(response))
    }

    public func detail(_ number: Int) async throws -> HostedReviewRequest {
        guard number > 0 else { throw HostedReviewFailure.invalidInput }
        let response = try await fetch("/pulls/\(number)")
        let pull: Pull = try decode(response)
        let request = try normalize(pull)
        guard request.id == number else { throw HostingFailure.invalidResponse }
        return request
    }

    public func capabilities() async throws -> HostedReviewCapabilities {
        let info: Project = try decode(try await fetch(""))
        var methods: Set<HostedMergeMethod> = []
        if info.allowMergeCommit == true { methods.insert(.merge) }
        if info.allowSquashMerge == true { methods.insert(.squash) }
        if info.allowRebaseMerge == true { methods.insert(.rebase) }
        return HostedReviewCapabilities(mergeMethods: methods, requestChanges: true, canResolveDiscussions: true)
    }

    public func branches() async throws -> HostedBranchCatalog {
        async let entries: [Branch] = pages("/branches")
        async let info: Project = decode(try await fetch(""))
        let (branches, project) = try await (entries, info)
        return HostedBranchCatalog(names: branches.map(\.name), defaultBranch: project.defaultBranch)
    }

    public func branchRevision(source: String, target: String) async throws -> HostedRevision {
        guard !source.isEmpty, !target.isEmpty, source != target, source != ".", source != "..", target != ".", target != ".." else { throw HostedReviewFailure.invalidInput }
        async let head = branch(source)
        async let base = branch(target)
        let revision = try await HostedRevision(head: head, base: base, start: nil)
        guard revision.isValid else { throw HostingFailure.invalidResponse }
        return revision
    }

    public func files(_ request: HostedReviewRequest) async throws -> [HostedReviewFile] {
        let current = try await validate(request, openOnly: false)
        return try await files(afterDetail: current)
    }

    public func files(afterDetail request: HostedReviewRequest) async throws -> [HostedReviewFile] {
        guard request.id > 0, request.revision?.isValid == true else { throw HostedReviewFailure.staleRevision }
        let entries: [File] = try await pages("/pulls/\(request.id)/files")
        let current = try await validateReadSnapshot(request)
        if let expected = current.changedFileCount, expected != entries.count { throw HostedReviewFailure.incompleteResult }
        return entries.map { HostedReviewFile(path: $0.filename, previousPath: $0.previousFilename, status: $0.status,
                                             patch: $0.patch, additions: $0.additions, deletions: $0.deletions) }
    }

    public func discussions(_ request: HostedReviewRequest) async throws -> [HostedDiscussion] {
        let current = try await validate(request, openOnly: false)
        return try await discussions(afterDetail: current)
    }

    public func discussions(afterDetail request: HostedReviewRequest) async throws -> [HostedDiscussion] {
        guard request.id > 0, request.revision?.isValid == true else { throw HostedReviewFailure.staleRevision }
        async let inline: [InlineComment] = pages("/pulls/\(request.id)/comments")
        async let general: [GeneralComment] = pages("/issues/\(request.id)/comments")
        async let reviews: [Review] = pages("/pulls/\(request.id)/reviews")
        async let threads = reviewThreads(request.id)
        let (inlineComments, generalComments, reviewComments, threadStates) = try await (inline, general, reviews, threads)
        _ = try await validateReadSnapshot(request)
        let grouped = Dictionary(grouping: inlineComments, by: { $0.inReplyToId ?? $0.id })
        var result = grouped.keys.sorted().compactMap { id -> HostedDiscussion? in
            guard let comments = grouped[id], let root = comments.first(where: { $0.id == id }) else { return nil }
            let thread = root.nodeId.flatMap { threadStates[$0] }
            let outdated = thread?.isOutdated ?? (root.commitId != request.revision?.head || root.line == nil)
            let anchor = root.line.map { HostedLineAnchor(path: root.path, side: root.side == "LEFT" ? .old : .new, line: $0) }
            return HostedDiscussion(id: "inline:\(id)", anchor: anchor, outdated: outdated, resolved: thread?.isResolved, canReply: true,
                                    comments: comments.sorted { $0.id < $1.id }.map { HostedReviewComment(id: "inline:\($0.id)", author: $0.user?.login ?? "Unknown", body: $0.body, kind: nil) },
                                    providerThreadID: thread?.id)
        }
        result += generalComments.map {
            HostedDiscussion(id: "comment:\($0.id)", anchor: nil, outdated: false, resolved: nil, canReply: false,
                             comments: [HostedReviewComment(id: "comment:\($0.id)", author: $0.user?.login ?? "Unknown", body: $0.body, kind: nil)])
        }
        result += reviewComments.filter { $0.state != "PENDING" }.map {
            HostedDiscussion(id: "review:\($0.id)", anchor: nil, outdated: $0.commitId != request.revision?.head, resolved: nil, canReply: false,
                             comments: [HostedReviewComment(id: "review:\($0.id)", author: $0.user?.login ?? "Unknown", body: $0.body ?? "", kind: $0.state)])
        }
        return result
    }

    public func create(_ draft: HostedRequestDraft) async throws -> HostedReviewRequest {
        try validateBody(draft.title)
        guard draft.title.utf8.count <= 256, draft.description.utf8.count <= 65_536,
              draft.expectedRevision.isValid, try await branchRevision(source: draft.source, target: draft.target) == draft.expectedRevision else { throw HostedReviewFailure.staleRevision }
        let response = try await fetch("/pulls", method: "POST", body: ["title": draft.title, "body": draft.description, "head": draft.source, "base": draft.target])
        let pull: Pull = try decode(response)
        return try normalize(pull)
    }

    public func comment(_ request: HostedReviewRequest, body: String, anchor: HostedLineAnchor?) async throws {
        try validateBody(body)
        if let anchor {
            let changedFiles = try await files(request)
            guard changedFiles.contains(where: { $0.contains(anchor) }), let revision = request.revision else { throw HostedReviewFailure.unavailablePatch }
            _ = try await validate(request)
            _ = try await fetch("/pulls/\(request.id)/comments", method: "POST", body: ["body": body, "commit_id": revision.head,
                                                     "path": anchor.path, "line": anchor.line, "side": anchor.side == .old ? "LEFT" : "RIGHT"])
        } else {
            _ = try await validate(request)
            _ = try await fetch("/issues/\(request.id)/comments", method: "POST", body: ["body": body])
        }
    }

    public func reply(_ request: HostedReviewRequest, discussion: HostedDiscussion, body: String) async throws {
        try validateBody(body)
        guard discussion.canReply, discussion.id.hasPrefix("inline:"), let id = Int(discussion.id.dropFirst(7)), id > 0,
              try await discussions(request).contains(where: { $0.id == discussion.id && $0.canReply }) else { throw HostedReviewFailure.invalidInput }
        _ = try await validate(request)
        _ = try await fetch("/pulls/\(request.id)/comments/\(id)/replies", method: "POST", body: ["body": body])
    }

    public func resolve(_ request: HostedReviewRequest, discussion: HostedDiscussion, resolved: Bool) async throws {
        guard let node = discussion.providerThreadID,
              try await discussions(request).contains(where: { $0.id == discussion.id && $0.providerThreadID == node && $0.resolved != nil }) else {
            throw HostedReviewFailure.invalidInput
        }
        _ = try await validate(request)
        let mutation = resolved ? "resolveReviewThread" : "unresolveReviewThread"
        let query = "mutation($id: ID!) { \(mutation)(input: {threadId: $id}) { thread { id isResolved } } }"
        let response = try await service.graphQL(account: account, repository: repository, query: query, variables: ["id": node])
        let envelope: GraphQL<[String: ThreadMutation]> = try decode(response)
        guard envelope.errors?.isEmpty != false, let thread = envelope.data?[mutation]?.thread,
              thread.id == node, thread.isResolved == resolved else { throw HostedReviewFailure.incompleteResult }
    }

    public func review(_ request: HostedReviewRequest, decision: HostedReviewDecision, body: String) async throws {
        if decision != .approve || !body.isEmpty { try validateBody(body) }
        let current = try await validate(request)
        guard let revision = current.revision, decision != .approve || current.authorID != account.userID else { throw HostedReviewFailure.unsupportedAction }
        let event = switch decision { case .approve: "APPROVE"; case .requestChanges: "REQUEST_CHANGES"; case .comment: "COMMENT" }
        _ = try await fetch("/pulls/\(request.id)/reviews", method: "POST", body: ["body": body, "event": event, "commit_id": revision.head])
    }

    public func merge(_ request: HostedReviewRequest, method: HostedMergeMethod) async throws {
        let permitted = try await capabilities()
        let current = try await validate(request)
        guard current.mergeable, !current.draft, permitted.mergeMethods.contains(method), let revision = current.revision else { throw HostedReviewFailure.blockedMerge }
        let response = try await fetch("/pulls/\(request.id)/merge", method: "PUT", body: ["sha": revision.head, "merge_method": method.rawValue])
        let result: MergeResult = try decode(response)
        guard result.merged else { throw HostedReviewFailure.blockedMerge }
    }

    private func normalize(_ pull: Pull) throws -> HostedReviewRequest {
        guard pull.number > 0, ["open", "closed"].contains(pull.state), let target = pull.base.repo?.fullName,
              target.caseInsensitiveCompare(repository.path) == .orderedSame else { throw HostingFailure.invalidResponse }
        let revision = HostedRevision(head: pull.head.sha, base: pull.base.sha, start: nil)
        guard revision.isValid else { throw HostingFailure.invalidResponse }
        let state: HostedRequestState = pull.merged == true || pull.mergedAt != nil ? .merged : pull.state == "open" ? .open : .closed
        let blocked = ["blocked", "dirty", "behind", "unknown", "draft"].contains(pull.mergeableState ?? "unknown")
        return HostedReviewRequest(id: pull.number, title: pull.title, description: pull.body ?? "", author: pull.user?.login ?? "Unknown",
                                   authorID: pull.user.map { String($0.id) } ?? "", sourceBranch: pull.head.ref, targetBranch: pull.base.ref,
                                   sourceProject: pull.head.repo?.fullName ?? "", targetProject: target, state: state, draft: pull.draft ?? false,
                                   revision: revision, mergeable: pull.mergeable == true && !blocked, mergeStatus: pull.mergeableState ?? "pending", changedFileCount: pull.changedFiles)
    }

    private func branch(_ name: String) async throws -> String {
        let result: Branch = try decode(try await fetch("/branches/\(HostingTransport.component(name))"))
        guard result.name == name else { throw HostingFailure.invalidResponse }
        return result.commit.sha
    }

    private func fetch(_ suffix: String, query: [URLQueryItem] = [], method: String = "GET", body: [String: any Sendable]? = nil) async throws -> HostingResponse {
        let json: Data?
        if let body { json = try JSONSerialization.data(withJSONObject: body) } else { json = nil }
        return try await service.request(account: account, repository: repository, path: project + suffix, query: query, method: method, json: json)
    }

    private func pages<T: Decodable>(_ suffix: String) async throws -> [T] {
        var all: [T] = []
        for page in 1...30 {
            let response = try await fetch(suffix, query: paging(page))
            all += try decode(response) as [T]
            if !hasNext(response) { return all }
        }
        throw HostedReviewFailure.incompleteResult
    }

    private func reviewThreads(_ number: Int) async throws -> [String: ReviewThread] {
        let parts = repository.path.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw HostingFailure.invalidAddress }
        let query = """
            query($owner: String!, $name: String!, $number: Int!, $cursor: String) {
              repository(owner: $owner, name: $name) {
                pullRequest(number: $number) {
                  reviewThreads(first: 100, after: $cursor) {
                    nodes { id isResolved isOutdated comments(first: 1) { nodes { id } } }
                    pageInfo { hasNextPage endCursor }
                  }
                }
              }
            }
            """
        var result: [String: ReviewThread] = [:]
        var cursor: String?
        for _ in 1...30 {
            var variables: [String: any Sendable] = ["owner": parts[0], "name": parts[1], "number": number]
            if let cursor { variables["cursor"] = cursor }
            let response = try await service.graphQL(account: account, repository: repository, query: query, variables: variables)
            let envelope: GraphQL<ThreadQuery> = try decode(response)
            guard envelope.errors?.isEmpty != false, let page = envelope.data?.repository?.pullRequest?.reviewThreads else { throw HostingFailure.invalidResponse }
            for thread in page.nodes {
                if let root = thread.comments.nodes.first?.id { result[root] = thread }
            }
            if !page.pageInfo.hasNextPage { return result }
            guard let next = page.pageInfo.endCursor, next != cursor else { throw HostedReviewFailure.incompleteResult }
            cursor = next
        }
        throw HostedReviewFailure.incompleteResult
    }

    private func paging(_ page: Int) -> [URLQueryItem] { [URLQueryItem(name: "per_page", value: "100"), URLQueryItem(name: "page", value: String(page))] }
    private func hasNext(_ response: HostingResponse) -> Bool { response.headers["link"]?.contains("rel=\"next\"") == true }
    private func decode<T: Decodable>(_ response: HostingResponse) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let result = try? decoder.decode(T.self, from: response.data) else { throw HostingFailure.invalidResponse }
        return result
    }
}

private extension GitHubReviewProvider {
    struct User: Decodable { let id: Int64; let login: String }
    struct Repo: Decodable { let fullName: String }
    struct Ref: Decodable { let ref: String; let sha: String; let repo: Repo? }
    struct Pull: Decodable {
        let number: Int; let title: String; let body: String?; let user: User?; let state: String
        let head: Ref; let base: Ref; let draft: Bool?; let merged: Bool?; let mergedAt: String?
        let mergeable: Bool?; let mergeableState: String?
        let changedFiles: Int?
    }
    struct Project: Decodable { let defaultBranch: String?; let allowMergeCommit: Bool?; let allowSquashMerge: Bool?; let allowRebaseMerge: Bool? }
    struct Branch: Decodable { struct Commit: Decodable { let sha: String }; let name: String; let commit: Commit }
    struct File: Decodable { let filename: String; let previousFilename: String?; let status: String; let patch: String?; let additions: Int; let deletions: Int }
    struct InlineComment: Decodable { let id: Int64; let nodeId: String?; let user: User?; let body: String; let path: String; let line: Int?; let side: String?; let commitId: String; let inReplyToId: Int64? }
    struct GeneralComment: Decodable { let id: Int64; let user: User?; let body: String }
    struct Review: Decodable { let id: Int64; let user: User?; let body: String?; let state: String; let commitId: String? }
    struct MergeResult: Decodable { let merged: Bool }
    struct GraphQL<T: Decodable>: Decodable { struct ErrorEntry: Decodable { let message: String }; let data: T?; let errors: [ErrorEntry]? }
    struct ReviewThread: Decodable {
        struct Root: Decodable { let id: String }
        struct Comments: Decodable { let nodes: [Root] }
        let id: String; let isResolved: Bool; let isOutdated: Bool; let comments: Comments
    }
    struct ThreadQuery: Decodable {
        struct Repository: Decodable {
            struct PullRequest: Decodable {
                struct Threads: Decodable {
                    struct PageInfo: Decodable { let hasNextPage: Bool; let endCursor: String? }
                    let nodes: [ReviewThread]; let pageInfo: PageInfo
                }
                let reviewThreads: Threads
            }
            let pullRequest: PullRequest?
        }
        let repository: Repository?
    }
    struct ThreadMutation: Decodable { struct Thread: Decodable { let id: String; let isResolved: Bool }; let thread: Thread }
}
