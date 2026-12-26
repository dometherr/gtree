import Foundation
import Testing
@testable import GtreeCore

struct GitHubReviewTests {
    @Test func browsesAndPerformsExplicitRevisionScopedReviewActions() async throws {
        let provider = try makeProvider()
        let page = try await provider.list(state: .open, page: 1)
        #expect(page.requests.count == 1)
        let request = try await provider.detail(7)
        #expect(request.title == "Improve canopy" && request.mergeable)
        #expect(try await provider.capabilities().mergeMethods == [.merge, .squash])
        let files = try await provider.files(request)
        #expect(files.count == 1 && files[0].lines.filter(\.isChange).count == 2)
        #expect(try await provider.files(afterDetail: request) == files)
        let discussions = try await provider.discussions(request)
        #expect(try await provider.discussions(afterDetail: request) == discussions)
        let thread = try #require(discussions.first { $0.id == "inline:101" })
        #expect(thread.resolved == false && thread.comments.count == 2 && thread.anchor?.line == 1)
        let anchor = HostedLineAnchor(path: "README.md", side: .new, line: 1)
        try await provider.comment(request, body: "Looks good", anchor: anchor)
        try await provider.reply(request, discussion: thread, body: "Thanks")
        try await provider.resolve(request, discussion: thread, resolved: true)
        try await provider.review(request, decision: .approve, body: "")
        try await provider.merge(request, method: .squash)
        let branches = try await provider.branches()
        #expect(branches.names == ["feature", "main"])
        #expect(branches.defaultBranch == "main")
        let revision = try await provider.branchRevision(source: "feature", target: "main")
        let draft = HostedRequestDraft(source: "feature", target: "main", title: "Improve canopy", description: "Preview", expectedRevision: revision)
        #expect(try await provider.create(draft).id == 7)
    }

    @Test func rejectsStaleReviewsUnsupportedMergesAndInvalidAnchors() async throws {
        let provider = try makeProvider()
        let current = try await provider.detail(7)
        let stale = HostedReviewRequest(id: current.id, title: current.title, description: current.description, author: current.author,
            authorID: current.authorID, sourceBranch: current.sourceBranch, targetBranch: current.targetBranch, sourceProject: current.sourceProject,
            targetProject: current.targetProject, state: current.state, draft: current.draft,
            revision: HostedRevision(head: String(repeating: "f", count: 40), base: String(repeating: "b", count: 40), start: nil), mergeable: true, mergeStatus: "clean")
        await #expect(throws: HostedReviewFailure.staleRevision) { try await provider.review(stale, decision: .approve, body: "") }
        await #expect(throws: HostedReviewFailure.staleRevision) { try await provider.files(afterDetail: stale) }
        await #expect(throws: HostedReviewFailure.staleRevision) { try await provider.discussions(afterDetail: stale) }
        await #expect(throws: HostedReviewFailure.blockedMerge) { try await provider.merge(current, method: .rebase) }
        await #expect(throws: HostedReviewFailure.unavailablePatch) {
            try await provider.comment(current, body: "Invalid line", anchor: HostedLineAnchor(path: "README.md", side: .new, line: 600))
        }
        let partial = HostedReviewFile(path: "README.md", previousPath: nil, status: "modified", patch: "@@ -1,2 +1,2 @@\n-old\n+new", additions: 1, deletions: 1)
        #expect(!partial.contains(HostedLineAnchor(path: "README.md", side: .new, line: 1)))
        let hostile = UnifiedDiff("@@ -9223372036854775807 +1 @@\n-old\n+new")
        #expect(!hostile.hasCompleteHunks)
    }

    @Test(arguments: HostedRequestState.allCases)
    func pullRequestURLUsesTheValidatedGitHubTarget(_ state: HostedRequestState) throws {
        let request = HostedReviewRequest(id: 42, title: "Review fixture", description: "Fixture",
            author: "reviewer", authorID: "8", sourceBranch: "topic", targetBranch: "main",
            sourceProject: "fork/example", targetProject: "acme/canopy", state: state, draft: false,
            revision: nil, mergeable: false, mergeStatus: "unknown")
        let target = try #require(HostedRepository(remote: "origin", address: "git@github.com:acme/canopy.git"))
        let fork = try #require(HostedRepository(remote: "fork", address: "git@github.com:fork/example.git"))
        let gitlab = try #require(HostedRepository(remote: "other", address: "git@gitlab.com:acme/canopy.git"))
        #expect(target.githubPullRequestURL(request)?.absoluteString == "https://github.com/acme/canopy/pull/42")
        #expect(fork.githubPullRequestURL(request) == nil)
        #expect(gitlab.githubPullRequestURL(request) == nil)
    }

    private func makeProvider() throws -> GitHubReviewProvider {
        let account = HostingAccount(provider: .github, userID: "8", username: "reviewer")
        let vault = FixtureCredentialStore()
        try vault.save(HostingCredential(account: account, clientID: "fixture-client", accessToken: "fixture-access", refreshToken: "fixture-refresh", expiresAt: .distantFuture))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHubReviewFixture.self]
        let service = HostingAccountService(transport: HostingTransport(configuration: configuration), store: vault)
        let repo = try #require(HostedRepository(remote: "origin", address: "git@github.com:acme/canopy.git"))
        return try GitHubReviewProvider(repository: repo, account: account, service: service)
    }
}

private final class GitHubReviewFixture: URLProtocol, @unchecked Sendable {
    private static let head = String(repeating: "a", count: 40)
    private static let base = String(repeating: "b", count: 40)
    private static var pull: String {
        #"{"number":7,"title":"Improve canopy","body":"Preview","user":{"id":4,"login":"author"},"state":"open","draft":false,"mergeable":true,"mergeable_state":"clean","head":{"ref":"feature","sha":"\#(head)","repo":{"full_name":"acme/canopy"}},"base":{"ref":"main","sha":"\#(base)","repo":{"full_name":"acme/canopy"}}}"#
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? "GET"
        let path = url.path.replacingOccurrences(of: "/repos/acme/canopy", with: "")
        let body = requestBody().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var status = 200
        let json: String
        if request.value(forHTTPHeaderField: "Authorization") != "Bearer fixture-access" || url.host != "api.github.com" {
            status = 401; json = "{}"
        } else {
            switch (method, path) {
            case ("GET", "/pulls"): json = "[\(Self.pull)]"
            case ("GET", "/pulls/7"): json = Self.pull
            case ("GET", ""): json = #"{"default_branch":"main","allow_merge_commit":true,"allow_squash_merge":true,"allow_rebase_merge":false}"#
            case ("GET", "/pulls/7/files"): json = #"[{"filename":"README.md","status":"modified","patch":"@@ -1 +1 @@\n-old\n+new","additions":1,"deletions":1}]"#
            case ("GET", "/pulls/7/comments"):
                json = #"[{"id":101,"node_id":"fixture-comment","user":{"id":4,"login":"author"},"body":"Question","path":"README.md","line":1,"side":"RIGHT","commit_id":"\#(Self.head)"},{"id":102,"in_reply_to_id":101,"user":{"id":8,"login":"reviewer"},"body":"Reply","path":"README.md","line":1,"side":"RIGHT","commit_id":"\#(Self.head)"}]"#
            case ("GET", "/issues/7/comments"), ("GET", "/pulls/7/reviews"): json = "[]"
            case ("POST", "/graphql"):
                let query = body["query"] as? String ?? ""
                if query.contains("mutation") { json = #"{"data":{"resolveReviewThread":{"thread":{"id":"fixture-thread","isResolved":true}}}}"# }
                else { json = #"{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"id":"fixture-thread","isResolved":false,"isOutdated":false,"comments":{"nodes":[{"id":"fixture-comment"}]}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}"# }
            case ("POST", "/pulls/7/comments"), ("POST", "/pulls/7/comments/101/replies"), ("POST", "/pulls/7/reviews"):
                json = "{}"
                if path == "/pulls/7/comments" && (body["commit_id"] as? String != Self.head || body["line"] as? Int != 1 || body["side"] as? String != "RIGHT") { status = 400 }
                if path == "/pulls/7/reviews" && (body["commit_id"] as? String != Self.head || body["event"] as? String != "APPROVE") { status = 400 }
            case ("PUT", "/pulls/7/merge"):
                json = #"{"merged":true}"#
                if body["sha"] as? String != Self.head || body["merge_method"] as? String != "squash" { status = 400 }
            case ("GET", "/branches"):
                json = url.query?.contains("page=2") == true ? #" [{"name":"main","commit":{"sha":"\#(Self.base)"}}] "# : #" [{"name":"feature","commit":{"sha":"\#(Self.head)"}}] "#
            case ("GET", "/branches/feature"): json = #"{"name":"feature","commit":{"sha":"\#(Self.head)"}}"#
            case ("GET", "/branches/main"): json = #"{"name":"main","commit":{"sha":"\#(Self.base)"}}"#
            case ("POST", "/pulls"): json = Self.pull
            default: status = 400; json = "{}"
            }
        }
        var headers = ["Content-Type": "application/json"]
        if path == "/branches", URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name: "page", value: "1")) == true {
            headers["Link"] = "<https://api.github.com/repos/acme/canopy/branches?page=2>; rel=\"next\""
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
