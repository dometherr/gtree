import Foundation

public struct GitLabReviewProvider: HostedReviewProvider {
    public let repository: HostedRepository
    public let account: HostingAccount
    private let service: HostingAccountService
    private var project: String { "/projects/\(HostingTransport.component(repository.path))" }

    public init(repository: HostedRepository, account: HostingAccount, service: HostingAccountService) throws {
        guard repository.provider == .gitlab, account.provider == .gitlab else { throw HostingFailure.authorizationRequired }
        self.repository = repository
        self.account = account
        self.service = service
    }

    public func list(state: HostedRequestState, page: Int) async throws -> HostedRequestPage {
        guard (1...1000).contains(page) else { throw HostedReviewFailure.invalidInput }
        let response = try await fetch("/merge_requests", query: [URLQueryItem(name: "state", value: state == .open ? "opened" : state.rawValue)] + paging(page))
        let values: [MergeRequest] = try decode(response)
        return HostedRequestPage(requests: try values.map { try normalize($0, targetHead: nil) }, hasMore: hasNext(response))
    }

    public func detail(_ number: Int) async throws -> HostedReviewRequest {
        guard number > 0 else { throw HostedReviewFailure.invalidInput }
        let request: MergeRequest = try decode(try await fetch("/merge_requests/\(number)"))
        guard request.iid == number else { throw HostingFailure.invalidResponse }
        let targetHead = request.state == "opened" ? try await branch(request.targetBranch) : nil
        return try normalize(request, targetHead: targetHead)
    }

    public func capabilities() async throws -> HostedReviewCapabilities {
        let info: Project = try decode(try await fetch(""))
        var methods: Set<HostedMergeMethod> = []
        if info.squashOption != "always" { methods.insert(.merge) }
        if let option = info.squashOption, option != "never" { methods.insert(.squash) }
        return HostedReviewCapabilities(mergeMethods: methods, requestChanges: true, canResolveDiscussions: true)
    }

    public func branches() async throws -> HostedBranchCatalog {
        async let entries: [Branch] = pages("/repository/branches")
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
        guard !request.filesMayBeTruncated else { throw HostedReviewFailure.incompleteResult }
        let entries: [File] = try await pages("/merge_requests/\(request.id)/diffs")
        let current = try await validateReadSnapshot(request)
        guard !current.filesMayBeTruncated else { throw HostedReviewFailure.incompleteResult }
        if let expected = current.changedFileCount, expected != entries.count { throw HostedReviewFailure.incompleteResult }
        return entries.map { file in
            let status = file.newFile ? "added" : file.deletedFile ? "removed" : file.renamedFile ? "renamed" : "modified"
            let patch = file.collapsed == true || file.tooLarge == true || file.diff?.isEmpty != false ? nil : file.diff
            return HostedReviewFile(path: file.newPath, previousPath: file.oldPath, status: status, patch: patch, additions: nil, deletions: nil)
        }
    }

    public func discussions(_ request: HostedReviewRequest) async throws -> [HostedDiscussion] {
        let current = try await validate(request, openOnly: false)
        return try await discussions(afterDetail: current)
    }

    public func discussions(afterDetail request: HostedReviewRequest) async throws -> [HostedDiscussion] {
        guard request.id > 0, request.revision?.isValid == true else { throw HostedReviewFailure.staleRevision }
        let entries: [Discussion] = try await pages("/merge_requests/\(request.id)/discussions")
        _ = try await validateReadSnapshot(request)
        return entries.compactMap { entry in
            guard let first = entry.notes.first else { return nil }
            let position = first.position
            let anchor = position.flatMap { value -> HostedLineAnchor? in
                guard let path = value.newPath else { return nil }
                if let line = value.newLine { return HostedLineAnchor(path: path, side: .new, line: line) }
                if let line = value.oldLine { return HostedLineAnchor(path: path, side: .old, line: line) }
                return nil
            }
            let outdated = position.map { $0.headSha != request.revision?.head || $0.baseSha != request.revision?.base || $0.startSha != request.revision?.start } ?? false
            let resolvable = entry.notes.filter { $0.resolvable == true }
            return HostedDiscussion(id: entry.id, anchor: anchor, outdated: outdated, resolved: resolvable.isEmpty ? nil : resolvable.allSatisfy { $0.resolved == true },
                                    canReply: first.system != true, comments: entry.notes.map {
                HostedReviewComment(id: String($0.id), author: $0.author?.username ?? "Unknown", body: $0.body, kind: $0.system == true ? "system" : nil)
            }, providerThreadID: entry.id)
        }
    }

    public func create(_ draft: HostedRequestDraft) async throws -> HostedReviewRequest {
        try validateBody(draft.title)
        try validateText(draft.description)
        guard draft.title.utf8.count <= 256, draft.expectedRevision.isValid,
              try await branchRevision(source: draft.source, target: draft.target) == draft.expectedRevision else { throw HostedReviewFailure.staleRevision }
        let response = try await fetch("/merge_requests", method: "POST", body: ["title": draft.title, "description": draft.description,
                                   "source_branch": draft.source, "target_branch": draft.target, "remove_source_branch": false])
        let request: MergeRequest = try decode(response)
        return try normalize(request, targetHead: nil)
    }

    public func comment(_ request: HostedReviewRequest, body: String, anchor: HostedLineAnchor?) async throws {
        try validateBody(body)
        try validateText(body)
        var payload: [String: any Sendable] = ["body": body]
        if let anchor {
            let files = try await files(request)
            guard let file = files.first(where: { $0.contains(anchor) }), let revision = request.revision, let start = revision.start,
                  let line = file.lines.first(where: { anchor.side == .old ? $0.oldNumber == anchor.line : $0.newNumber == anchor.line }) else {
                throw HostedReviewFailure.unavailablePatch
            }
            var position: [String: any Sendable] = ["position_type": "text", "base_sha": revision.base, "head_sha": revision.head,
                "start_sha": start, "old_path": file.previousPath ?? file.path, "new_path": file.path]
            if let old = line.oldNumber { position["old_line"] = old }
            if let new = line.newNumber { position["new_line"] = new }
            payload["position"] = position
        }
        _ = try await validate(request)
        _ = try await fetch("/merge_requests/\(request.id)/discussions", method: "POST", body: payload)
    }

    public func reply(_ request: HostedReviewRequest, discussion: HostedDiscussion, body: String) async throws {
        try validateBody(body)
        try validateText(body)
        guard discussion.canReply, try await discussions(request).contains(where: { $0.id == discussion.id && $0.canReply }) else { throw HostedReviewFailure.invalidInput }
        _ = try await validate(request)
        _ = try await fetch("/merge_requests/\(request.id)/discussions/\(HostingTransport.component(discussion.id))/notes", method: "POST", body: ["body": body])
    }

    public func resolve(_ request: HostedReviewRequest, discussion: HostedDiscussion, resolved: Bool) async throws {
        guard discussion.resolved != nil, try await discussions(request).contains(where: { $0.id == discussion.id && $0.resolved != nil }) else { throw HostedReviewFailure.invalidInput }
        _ = try await validate(request)
        let response = try await fetch("/merge_requests/\(request.id)/discussions/\(HostingTransport.component(discussion.id))", method: "PUT", body: ["resolved": resolved])
        let updated: Discussion = try decode(response)
        let resolvable = updated.notes.filter { $0.resolvable == true }
        guard updated.id == discussion.id, !resolvable.isEmpty, resolvable.allSatisfy({ $0.resolved == resolved }) else { throw HostedReviewFailure.incompleteResult }
    }

    public func review(_ request: HostedReviewRequest, decision: HostedReviewDecision, body: String) async throws {
        if decision != .approve || !body.isEmpty { try validateBody(body); try validateText(body) }
        let current = try await validate(request)
        guard let revision = current.revision else { throw HostedReviewFailure.staleRevision }
        switch decision {
        case .comment:
            try await comment(request, body: body, anchor: nil)
            return
        case .approve:
            let response = try await fetch("/merge_requests/\(request.id)/approve", method: "POST", body: ["sha": revision.head])
            let approval: Approval = try decode(response)
            guard approval.approvedBy.contains(where: { String($0.user.id) == account.userID }) else { throw HostedReviewFailure.incompleteResult }
        case .requestChanges:
            let query = "mutation($project: ID!, $iid: String!) { mergeRequestRequestChanges(input: {projectPath: $project, iid: $iid}) { errors mergeRequest { iid } } }"
            let response = try await service.graphQL(account: account, repository: repository, query: query,
                                                    variables: ["project": repository.path, "iid": String(request.id)])
            let result: GraphQL = try decode(response)
            guard result.errors?.isEmpty != false, let mutation = result.data?.mergeRequestRequestChanges, mutation.errors.isEmpty,
                  mutation.mergeRequest?.iid == String(request.id) else { throw HostedReviewFailure.incompleteResult }
        }
        if !body.isEmpty {
            do { try await comment(request, body: body, anchor: nil) }
            catch { throw HostedReviewFailure.decisionRecordedCommentFailed }
        }
    }

    public func merge(_ request: HostedReviewRequest, method: HostedMergeMethod) async throws {
        let options = try await capabilities(), current = try await validate(request)
        guard options.mergeMethods.contains(method), current.mergeable, !current.draft, let revision = current.revision else { throw HostedReviewFailure.blockedMerge }
        let response = try await fetch("/merge_requests/\(request.id)/merge", method: "PUT", body: ["sha": revision.head,
                                       "squash": method == .squash, "auto_merge": false, "should_remove_source_branch": false])
        let merged: MergeRequest = try decode(response)
        guard merged.iid == request.id, merged.state == "merged" else { throw HostedReviewFailure.incompleteResult }
    }

    private func normalize(_ request: MergeRequest, targetHead: String?) throws -> HostedReviewRequest {
        guard request.iid > 0, request.projectId == request.targetProjectId else { throw HostingFailure.invalidResponse }
        let state: HostedRequestState
        switch request.state {
        case "opened": state = .open
        case "merged": state = .merged
        case "closed", "locked": state = .closed
        default: throw HostingFailure.invalidResponse
        }
        let revision = request.diffRefs.flatMap { refs -> HostedRevision? in
            let result = HostedRevision(head: refs.headSha, base: refs.baseSha, start: refs.startSha, targetHead: targetHead)
            return result.isValid && refs.headSha == request.sha ? result : nil
        }
        let status = request.detailedMergeStatus ?? "pending"
        let count = request.changesCount.flatMap { Int($0) }
        return HostedReviewRequest(id: request.iid, title: request.title, description: request.description ?? "", author: request.author?.username ?? "Unknown",
                                   authorID: request.author.map { String($0.id) } ?? "", sourceBranch: request.sourceBranch, targetBranch: request.targetBranch,
                                   sourceProject: request.sourceProjectId.map(String.init) ?? "", targetProject: String(request.targetProjectId),
                                   state: state, draft: request.draft ?? false, revision: revision, mergeable: status == "mergeable" && revision != nil,
                                   mergeStatus: status, changedFileCount: count, filesMayBeTruncated: request.changesCount?.hasSuffix("+") == true)
    }

    private func validateText(_ text: String) throws {
        guard text.utf8.count <= 65_536 else { throw HostedReviewFailure.invalidInput }
        // GitLab interprets line-leading slash commands as server-side quick actions.
        // Review text, including AI-generated text, cannot invoke those actions.
        guard !text.components(separatedBy: .newlines).contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("/") }) else { throw HostedReviewFailure.quickAction }
    }

    private func branch(_ name: String) async throws -> String {
        let result: Branch = try decode(try await fetch("/repository/branches/\(HostingTransport.component(name))"))
        guard result.name == name else { throw HostingFailure.invalidResponse }
        return result.commit.id
    }

    private func fetch(_ suffix: String, query: [URLQueryItem] = [], method: String = "GET", body: [String: any Sendable]? = nil) async throws -> HostingResponse {
        let json: Data?
        if let body { json = try JSONSerialization.data(withJSONObject: body) } else { json = nil }
        return try await service.request(account: account, repository: repository, path: project + suffix, query: query, method: method, json: json)
    }

    private func pages<T: Decodable>(_ suffix: String) async throws -> [T] {
        var all: [T] = []
        var cursor: String?
        var seenCursors = Set<String>()
        for page in 1...30 {
            let query = cursor.map {
                [URLQueryItem(name: "per_page", value: "100"), URLQueryItem(name: "page_token", value: $0)]
            } ?? paging(page)
            let response = try await fetch(suffix, query: query)
            all += try decode(response) as [T]
            if !hasNext(response) { return all }
            if let link = response.headers["link"],
               let next = link.split(separator: ",").first(where: { $0.contains("rel=\"next\"") }),
               let start = next.firstIndex(of: "<"), let end = next.firstIndex(of: ">"), start < end,
               let url = URLComponents(string: String(next[next.index(after: start)..<end])),
               let token = url.queryItems?.first(where: { $0.name == "page_token" })?.value {
                // Reuse only the opaque cursor on our existing trusted provider endpoint.
                // Never forward credentials to the address supplied by a pagination link.
                guard !token.isEmpty, token.utf8.count <= 4096, seenCursors.insert(token).inserted else {
                    throw HostedReviewFailure.incompleteResult
                }
                cursor = token
            } else if cursor != nil {
                throw HostedReviewFailure.incompleteResult
            }
        }
        throw HostedReviewFailure.incompleteResult
    }

    private func paging(_ page: Int) -> [URLQueryItem] { [URLQueryItem(name: "per_page", value: "100"), URLQueryItem(name: "page", value: String(page))] }
    private func hasNext(_ response: HostingResponse) -> Bool {
        if let next = response.headers["x-next-page"], !next.isEmpty { return true }
        return response.headers["link"]?.contains("rel=\"next\"") == true
    }
    private func decode<T: Decodable>(_ response: HostingResponse) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let value = try? decoder.decode(T.self, from: response.data) else { throw HostingFailure.invalidResponse }
        return value
    }
}

private extension GitLabReviewProvider {
    struct User: Decodable { let id: Int64; let username: String }
    struct DiffRefs: Decodable { let headSha: String; let baseSha: String; let startSha: String }
    struct MergeRequest: Decodable {
        let iid: Int; let title: String; let description: String?; let author: User?; let state: String
        let sourceBranch: String; let targetBranch: String; let projectId: Int64; let sourceProjectId: Int64?; let targetProjectId: Int64
        let sha: String?; let diffRefs: DiffRefs?; let draft: Bool?; let detailedMergeStatus: String?; let changesCount: String?
    }
    struct Project: Decodable { let defaultBranch: String?; let squashOption: String? }
    struct Branch: Decodable { struct Commit: Decodable { let id: String }; let name: String; let commit: Commit }
    struct File: Decodable {
        let oldPath: String; let newPath: String; let diff: String?; let newFile: Bool; let renamedFile: Bool; let deletedFile: Bool
        let collapsed: Bool?; let tooLarge: Bool?
    }
    struct Note: Decodable {
        struct Position: Decodable { let newPath: String?; let oldLine: Int?; let newLine: Int?; let baseSha: String?; let startSha: String?; let headSha: String? }
        let id: Int64; let body: String; let author: User?; let system: Bool?; let resolvable: Bool?; let resolved: Bool?; let position: Position?
    }
    struct Discussion: Decodable { let id: String; let notes: [Note] }
    struct Approval: Decodable { struct Approver: Decodable { let user: User }; let approvedBy: [Approver] }
    struct GraphQL: Decodable {
        struct Data: Decodable {
            struct Mutation: Decodable { struct Result: Decodable { let iid: String }; let errors: [String]; let mergeRequest: Result? }
            let mergeRequestRequestChanges: Mutation
        }
        struct ErrorEntry: Decodable { let message: String }
        let data: Data?; let errors: [ErrorEntry]?
    }
}
