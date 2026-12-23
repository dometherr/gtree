import Foundation
import Testing
@testable import GtreeCore

struct GitLabReviewTests {
    @Test func browsesDiscussionsAndSubmitsConfirmedRevisionScopedActions() async throws {
        let provider = try makeProvider()
        #expect(try await provider.list(state: .open, page: 1).requests.count == 1)
        let request = try await provider.detail(7)
        #expect(request.mergeable && request.revision?.targetHead == String(repeating: "c", count: 40))
        #expect(try await provider.capabilities().mergeMethods == [.merge, .squash])
        let files = try await provider.files(request)
        #expect(files.count == 1 && files[0].previousPath == "old.md")
        #expect(try await provider.files(afterDetail: request) == files)
        let discussions = try await provider.discussions(request)
        #expect(try await provider.discussions(afterDetail: request) == discussions)
        let discussion = try #require(discussions.first)
        #expect(discussion.resolved == false && discussion.anchor?.line == 2)
        try await provider.comment(request, body: "Review context", anchor: HostedLineAnchor(path: "README.md", side: .new, line: 1))
        try await provider.reply(request, discussion: discussion, body: "Thanks")
        try await provider.resolve(request, discussion: discussion, resolved: true)
        try await provider.review(request, decision: .approve, body: "")
        try await provider.review(request, decision: .requestChanges, body: "Please update the example")
        try await provider.merge(request, method: .squash)
        let branches = try await provider.branches()
        #expect(branches.names == ["feature", "main"])
        #expect(branches.defaultBranch == "main")
        let revision = try await provider.branchRevision(source: "feature", target: "main")
        let draft = HostedRequestDraft(source: "feature", target: "main", title: "Improve canopy", description: "Preview", expectedRevision: revision)
        #expect(try await provider.create(draft).id == 7)
    }

    @Test func rejectsQuickActionsStaleTargetAndUnsupportedMergeMethod() async throws {
        let provider = try makeProvider()
        var request = try await provider.detail(7)
        await #expect(throws: HostedReviewFailure.quickAction) { try await provider.comment(request, body: "Review note\n /merge", anchor: nil) }
        let revision = try await provider.branchRevision(source: "feature", target: "main")
        let unsafe = HostedRequestDraft(source: "feature", target: "main", title: "Canopy", description: "/assign @reviewer", expectedRevision: revision)
        await #expect(throws: HostedReviewFailure.quickAction) { try await provider.create(unsafe) }
        await #expect(throws: HostedReviewFailure.blockedMerge) { try await provider.merge(request, method: .rebase) }
        let old = try #require(request.revision)
        request = HostedReviewRequest(id: request.id, title: request.title, description: request.description, author: request.author,
            authorID: request.authorID, sourceBranch: request.sourceBranch, targetBranch: request.targetBranch, sourceProject: request.sourceProject,
            targetProject: request.targetProject, state: request.state, draft: request.draft,
            revision: HostedRevision(head: old.head, base: old.base, start: old.start, targetHead: String(repeating: "f", count: 40)), mergeable: true, mergeStatus: "mergeable")
        await #expect(throws: HostedReviewFailure.staleRevision) { try await provider.review(request, decision: .approve, body: "") }
        await #expect(throws: HostedReviewFailure.staleRevision) { try await provider.files(afterDetail: request) }
        await #expect(throws: HostedReviewFailure.staleRevision) { try await provider.discussions(afterDetail: request) }
    }

    private func makeProvider() throws -> GitLabReviewProvider {
        let account = HostingAccount(provider: .gitlab, userID: "8", username: "reviewer")
        let vault = FixtureCredentialStore()
        try vault.save(HostingCredential(account: account, clientID: "fixture-client", accessToken: "fixture-access", refreshToken: "fixture-refresh", expiresAt: .distantFuture))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitLabReviewFixture.self]
        let service = HostingAccountService(transport: HostingTransport(configuration: configuration), store: vault)
        let repository = try #require(HostedRepository(remote: "origin", address: "git@gitlab.com:acme/team/canopy.git"))
        return try GitLabReviewProvider(repository: repository, account: account, service: service)
    }
}

private final class GitLabReviewFixture: URLProtocol, @unchecked Sendable {
    private static let head = String(repeating: "a", count: 40)
    private static let base = String(repeating: "b", count: 40)
    private static let start = String(repeating: "c", count: 40)
    private static var mergeRequest: String {
        #"{"iid":7,"project_id":12,"source_project_id":12,"target_project_id":12,"title":"Improve canopy","description":"Preview","author":{"id":4,"username":"author"},"state":"opened","draft":false,"detailed_merge_status":"mergeable","source_branch":"feature","target_branch":"main","sha":"\#(head)","diff_refs":{"head_sha":"\#(head)","base_sha":"\#(base)","start_sha":"\#(start)"},"changes_count":"1"}"#
    }
    private static var discussion: String {
        #"{"id":"fixture-thread","notes":[{"id":101,"body":"Question","author":{"id":4,"username":"author"},"resolvable":true,"resolved":false,"system":false,"position":{"new_path":"README.md","new_line":2,"base_sha":"\#(base)","head_sha":"\#(head)","start_sha":"\#(start)"}}]}"#
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? "GET"
        let path = url.path.replacingOccurrences(of: "/api/v4/projects/acme/team/canopy", with: "").replacingOccurrences(of: "/api/v4/projects/acme%2Fteam%2Fcanopy", with: "")
        let body = requestBody().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var status = 200
        let json: String
        if request.value(forHTTPHeaderField: "Authorization") != "Bearer fixture-access" || url.host != "gitlab.com" { status = 401; json = "{}" }
        else {
            switch (method, path) {
            case ("GET", "/merge_requests"): json = "[\(Self.mergeRequest)]"
            case ("GET", "/merge_requests/7"): json = Self.mergeRequest
            case ("GET", "/repository/branches"):
                json = url.query?.contains("page_token=fixture-next") == true ? #" [{"name":"main","commit":{"id":"\#(Self.start)"}}] "# : #" [{"name":"feature","commit":{"id":"\#(Self.head)"}}] "#
            case ("GET", "/repository/branches/main"): json = #"{"name":"main","commit":{"id":"\#(Self.start)"}}"#
            case ("GET", "/repository/branches/feature"): json = #"{"name":"feature","commit":{"id":"\#(Self.head)"}}"#
            case ("GET", ""): json = #"{"default_branch":"main","squash_option":"default_off"}"#
            case ("GET", "/merge_requests/7/diffs"):
                json = #"[{"old_path":"old.md","new_path":"README.md","diff":"@@ -1,2 +1,2 @@\n context\n-old\n+new","new_file":false,"renamed_file":true,"deleted_file":false,"collapsed":false,"too_large":false}]"#
            case ("GET", "/merge_requests/7/discussions"): json = "[\(Self.discussion)]"
            case ("POST", "/merge_requests/7/discussions"):
                json = Self.discussion
                if let position = body["position"] as? [String: Any] {
                    if position["old_line"] as? Int != 1 || position["new_line"] as? Int != 1 || position["old_path"] as? String != "old.md" || position["head_sha"] as? String != Self.head || position["base_sha"] as? String != Self.base || position["start_sha"] as? String != Self.start { status = 400 }
                } else if body["body"] as? String != "Please update the example" { status = 400 }
            case ("POST", "/merge_requests/7/discussions/fixture-thread/notes"): json = "{}"
            case ("PUT", "/merge_requests/7/discussions/fixture-thread"): json = Self.discussion.replacingOccurrences(of: #""resolved":false"#, with: #""resolved":true"#)
            case ("POST", "/merge_requests/7/approve"):
                json = #"{"approved_by":[{"user":{"id":8,"username":"reviewer"}}]}"#
                if body["sha"] as? String != Self.head { status = 400 }
            case ("POST", "/api/graphql"):
                json = #"{"data":{"mergeRequestRequestChanges":{"errors":[],"mergeRequest":{"iid":"7"}}}}"#
                if let variables = body["variables"] as? [String: Any], variables["project"] as? String == "acme/team/canopy", variables["iid"] as? String == "7" {} else { status = 400 }
            case ("PUT", "/merge_requests/7/merge"):
                json = Self.mergeRequest.replacingOccurrences(of: #""state":"opened""#, with: #""state":"merged""#)
                if body["sha"] as? String != Self.head || body["squash"] as? Bool != true || body["auto_merge"] as? Bool != false || body["should_remove_source_branch"] as? Bool != false { status = 400 }
            case ("POST", "/merge_requests"): json = Self.mergeRequest
            default: status = 400; json = "{}"
            }
        }
        var headers = ["Content-Type": "application/json"]
        if path == "/repository/branches", URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name: "page", value: "1")) == true {
            headers["Link"] = "<https://gitlab.com/api/v4/projects/12/repository/branches?page_token=fixture-next>; rel=\"next\""
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    private func requestBody() -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}
