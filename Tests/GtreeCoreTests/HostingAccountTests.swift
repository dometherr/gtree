import Foundation
import Testing
@testable import GtreeCore

struct HostingAccountTests {
    @Test func recognizesSupportedRemotesWithoutRetainingCredentials() async throws {
        #expect(HostedRepository(remote: "origin", address: "git@github.com:acme/project.git")?.path == "acme/project")
        #expect(HostedRepository(remote: "origin", address: "ssh://git@gitlab.com:22/acme/team/project.git")?.path == "acme/team/project")
        #expect(HostedRepository(remote: "origin", address: "https://fixture-user@github.com/acme/project")?.path == "acme/project")
        for address in ["https://github.com.evil.test/acme/project", "https://github.com@evil.test/acme/project", "https://gitlab.com/acme/../project",
                        "https://fixture-user:fixture-secret@github.com/acme/project", "http://github.com/acme/project", "https://github.com/acme/%2Fproject",
                        "https://github.com/acme/project?token=fixture-secret", "https://gitlab.com:8443/acme/project"] {
            #expect(HostedRepository(remote: "origin", address: address) == nil)
        }
        let git = GitService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-hosting-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["remote", "add", "origin", "git@github.com:acme/project.git"])
        _ = try await git.git(directory, ["remote", "add", "upstream", "https://gitlab.com/acme/team/project.git"])
        #expect(try await git.hostedRepositories(directory).map(\.provider) == [.github, .gitlab])
    }

    @Test func validatesOAuthStateStoresIdentityAndSeparatesProviderCredentials() async throws {
        let vault = FixtureCredentialStore()
        let service = service(vault)
        let authorization = try await service.beginGitLab(clientID: "fixture-client")
        let queries = try #require(URLComponents(url: authorization.url, resolvingAgainstBaseURL: false)?.queryItems)
        let state = try #require(queries.first { $0.name == "state" }?.value)
        #expect(queries.first { $0.name == "code_challenge_method" }?.value == "S256")
        #expect(queries.first { $0.name == "code_challenge" }?.value?.count == 43)
        let wrong = try #require(URL(string: "\(GitLabAuthorization.callback)?code=fixture-code&state=wrong"))
        await #expect(throws: HostingFailure.authorizationDenied) { try await service.completeGitLab(authorization, callback: wrong) }
        #expect(try await service.accounts().isEmpty)
        let callback = try #require(URL(string: "\(GitLabAuthorization.callback)?code=fixture-code&state=\(state)"))
        let account = try await service.completeGitLab(authorization, callback: callback)
        #expect(account.provider == .gitlab && account.username == "canopy-reviewer")
        #expect(try await service.accounts() == [account])
        await #expect(throws: HostingFailure.expired) { try await service.completeGitLab(authorization, callback: callback) }
        let github = try #require(HostedRepository(remote: "origin", address: "git@github.com:acme/project.git"))
        await #expect(throws: HostingFailure.authorizationRequired) { try await service.request(account: account, repository: github, path: "/repos/acme/project") }
        let gitlab = try #require(HostedRepository(remote: "origin", address: "git@gitlab.com:acme/team/project.git"))
        await #expect(throws: HostingFailure.invalidAddress) { try await service.request(account: account, repository: gitlab, path: "/projects/other") }
        _ = try await service.request(account: account, repository: gitlab, path: "/projects/acme%2Fteam%2Fproject")
        #expect(try await service.disconnect(account))
        #expect(try await service.accounts().isEmpty)
    }

    @Test func refreshesExpiringCredentialsAndRejectsHostAndPathManipulation() async throws {
        let vault = FixtureCredentialStore()
        let account = HostingAccount(provider: .gitlab, userID: "8", username: "canopy-reviewer")
        try vault.save(HostingCredential(account: account, clientID: "fixture-client", accessToken: "fixture-expired", refreshToken: "fixture-refresh", expiresAt: .distantPast))
        let service = service(vault)
        let gitlab = try #require(HostedRepository(remote: "origin", address: "git@gitlab.com:acme/team/project.git"))
        _ = try await service.request(account: account, repository: gitlab, path: "/projects/acme%2Fteam%2Fproject")
        #expect(try vault.load(account)?.accessToken == "fixture-access")
        await #expect(throws: HostingFailure.invalidAddress) { try await service.request(account: account, repository: gitlab, path: "/projects/acme%2Fteam%2Fproject/%2e%2e/other") }
        await #expect(throws: HostingFailure.invalidAddress) { try await service.request(account: account, repository: gitlab, path: "/projects/acme%2Fteam%2Fproject", query: [URLQueryItem(name: "access_token", value: "fixture-secret")]) }
    }

    @Test func ordinaryHostedRequestReadsOnlyTheRequestedCredentialOnce() async throws {
        let vault = FixtureCredentialStore()
        let account = HostingAccount(provider: .gitlab, userID: "8", username: "canopy-reviewer")
        try vault.save(HostingCredential(account: account, clientID: "fixture-client", accessToken: "fixture-access",
                                        refreshToken: "fixture-refresh", expiresAt: .distantFuture))
        let service = service(vault)
        let gitlab = try #require(HostedRepository(remote: "origin", address: "git@gitlab.com:acme/team/project.git"))
        _ = try await service.request(account: account, repository: gitlab, path: "/projects/acme%2Fteam%2Fproject")
        #expect(vault.loadCount == 1)
        #expect(try await service.disconnect(account))
        await #expect(throws: HostingFailure.authorizationRequired) {
            try await service.request(account: account, repository: gitlab, path: "/projects/acme%2Fteam%2Fproject")
        }
    }

    @Test func deviceFlowRequiresExpiringTokensAndCanBeCancelled() async throws {
        let vault = FixtureCredentialStore()
        let service = service(vault)
        let first = try await service.beginGitHub(clientID: "fixture-client")
        await service.cancelAuthorization(provider: .github)
        await #expect(throws: HostingFailure.expired) { try await service.completeGitHub(first) }
        let second = try await service.beginGitHub()
        let account = try await service.completeGitHub(second)
        #expect(account.provider == .github && account.username == "canopy-reviewer")
        #expect(try vault.load(account)?.refreshToken == "fixture-refresh")
        #expect(try vault.load(account)?.clientID == GitHubAppRegistration.clientID)
        let access = try await service.githubRepositoryAccess(for: account)
        #expect(access.installationCount == 1 && access.repositoryCount == 3 && !access.includesAllRepositories)
        #expect(try await service.disconnect(account) == false)
        #expect(try await service.accounts().isEmpty)
    }

    private func service(_ vault: FixtureCredentialStore) -> HostingAccountService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HostingFixtureProtocol.self]
        return HostingAccountService(transport: HostingTransport(configuration: configuration), store: vault)
    }
}

final class FixtureCredentialStore: HostingCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: HostingCredential] = [:]
    private var reads = 0
    var loadCount: Int { lock.withLock { reads } }
    func load(_ account: HostingAccount) throws -> HostingCredential? {
        lock.withLock {
            reads += 1
            return values[account.id]
        }
    }
    func save(_ credential: HostingCredential) throws { lock.withLock { values[credential.account.id] = credential } }
    func remove(_ account: HostingAccount) throws { lock.withLock { _ = values.removeValue(forKey: account.id) } }
    func accounts() throws -> [HostingAccount] { lock.withLock { values.values.map(\.account) } }
}

private final class HostingFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let json: String
        var status = 200
        switch (url.host, url.path) {
        case ("github.com", "/login/device/code"):
            json = #"{"device_code":"fixture-device","user_code":"ABCD-EFGH","verification_uri":"https://github.com/login/device","expires_in":60,"interval":1}"#
        case ("github.com", "/login/oauth/access_token"), ("gitlab.com", "/oauth/token"):
            json = #"{"access_token":"fixture-access","refresh_token":"fixture-refresh","expires_in":3600,"token_type":"bearer"}"#
        case ("api.github.com", "/user"), ("gitlab.com", "/api/v4/user"):
            json = #"{"id":8,"login":"canopy-reviewer","username":"canopy-reviewer"}"#
            if request.value(forHTTPHeaderField: "Authorization") != "Bearer fixture-access" { status = 401 }
        case ("gitlab.com", "/api/v4/projects/acme/team/project"), ("gitlab.com", "/api/v4/projects/acme%2Fteam%2Fproject"):
            json = #"{"id":12}"#
            if request.value(forHTTPHeaderField: "Authorization") != "Bearer fixture-access" { status = 401 }
        case ("api.github.com", "/user/installations"):
            json = """
            {"installations":[{"id":5,"app_id":43,"repository_selection":"all","suspended_at":null},{"id":6,"app_id":\(GitHubAppRegistration.appID),"repository_selection":"selected","suspended_at":null},{"id":7,"app_id":\(GitHubAppRegistration.appID),"repository_selection":"all","suspended_at":"2025-01-01"}]}
            """
            if request.value(forHTTPHeaderField: "Authorization") != "Bearer fixture-access" { status = 401 }
        case ("api.github.com", "/user/installations/6/repositories"):
            json = #"{"total_count":3,"repositories":[]}"#
            if request.value(forHTTPHeaderField: "Authorization") != "Bearer fixture-access" { status = 401 }
        case ("gitlab.com", "/oauth/revoke"):
            json = "{}"
        default:
            json = #"{"message":"fixture-secret"}"#
            status = 400
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
