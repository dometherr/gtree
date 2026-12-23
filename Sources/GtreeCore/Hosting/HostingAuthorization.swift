import Foundation
import CryptoKit
import Security

/// Publisher registration identifiers are public. User authorization tokens remain in Keychain.
public enum GitHubAppRegistration {
    public static let clientID = "Iv23liDsInKK0bqNH8pQ"
    public static let appID: Int64 = 6359501
    public static let installationURL = URL(string: "https://github.com/apps/gtree-desktop/installations/new")!
}

public struct GitHubRepositoryAccess: Equatable, Sendable {
    public let installationCount: Int
    public let repositoryCount: Int
    public let includesAllRepositories: Bool
}

private struct GitHubInstallationPage: Decodable {
    struct Installation: Decodable {
        let id: Int64
        let appId: Int64
        let repositorySelection: String
        let suspendedAt: String?
    }
    let installations: [Installation]
}

private struct GitHubRepositoryCount: Decodable {
    let totalCount: Int
}

public struct GitHubDeviceAuthorization: Sendable {
    public let userCode: String
    public let verificationURL: URL
    fileprivate let deviceCode: String
    fileprivate let clientID: String
    fileprivate let expiresAt: Date
    fileprivate let interval: Int
}

public struct GitLabAuthorization: Sendable {
    public static let callbackScheme = "dev.gtree.workspace"
    public static let callback = "\(callbackScheme)://oauth/gitlab"
    public let url: URL
    fileprivate let clientID: String
    fileprivate let state: String
    fileprivate let verifier: String
    fileprivate let expiresAt: Date
}

private struct DeviceResponse: Decodable {
    let deviceCode: String
    let userCode: String
    let verificationUri: URL
    let expiresIn: Int
    let interval: Int
}

private struct TokenResponse: Decodable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Int?
    let tokenType: String?
    let error: String?
}

private struct IdentityResponse: Decodable {
    let id: Int64
    let login: String?
    let username: String?
}

public actor HostingAccountService {
    private let transport: HostingTransport
    private let store: any HostingCredentialStore
    private var generations: [String: UUID] = [:]
    private var refreshes: [String: Task<HostingCredential, Error>] = [:]
    private var activeGitLabState: String?
    private var activeDeviceCode: String?
    private var authorizationGeneration = UUID()
    private var gitLabExchangeInProgress = false
    private var githubPollingInProgress = false

    public init() {
        transport = HostingTransport()
        store = KeychainHostingCredentialStore()
    }

    init(transport: HostingTransport, store: any HostingCredentialStore) {
        self.transport = transport
        self.store = store
    }

    public func accounts() throws -> [HostingAccount] { try store.accounts() }
    public func verifyCredentialStorage() throws { try store.checkAvailability() }

    public func beginGitHub(clientID: String = GitHubAppRegistration.clientID) async throws -> GitHubDeviceAuthorization {
        try validateClientID(clientID)
        try store.checkAvailability()
        let generation = UUID()
        authorizationGeneration = generation
        activeDeviceCode = nil
        githubPollingInProgress = false
        let response = try await transport.form(provider: .github, path: "/login/device/code", fields: ["client_id": clientID, "scope": "offline_access"])
        guard authorizationGeneration == generation else { throw HostingFailure.expired }
        let device: DeviceResponse = try decode(response.data)
        guard device.verificationUri.absoluteString == "https://github.com/login/device", !device.deviceCode.isEmpty,
              !device.userCode.isEmpty, (1...1800).contains(device.expiresIn), (1...120).contains(device.interval) else {
            throw HostingFailure.invalidResponse
        }
        activeDeviceCode = device.deviceCode
        return GitHubDeviceAuthorization(userCode: device.userCode, verificationURL: device.verificationUri, deviceCode: device.deviceCode,
                                         clientID: clientID, expiresAt: Date().addingTimeInterval(Double(device.expiresIn)), interval: device.interval)
    }

    public func completeGitHub(_ authorization: GitHubDeviceAuthorization) async throws -> HostingAccount {
        guard activeDeviceCode == authorization.deviceCode, !githubPollingInProgress else { throw HostingFailure.expired }
        githubPollingInProgress = true
        defer { if activeDeviceCode == authorization.deviceCode { activeDeviceCode = nil; githubPollingInProgress = false } }
        var interval = authorization.interval
        while Date() < authorization.expiresAt {
            guard activeDeviceCode == authorization.deviceCode else { throw HostingFailure.expired }
            try await Task.sleep(for: .seconds(interval))
            guard Date() < authorization.expiresAt, activeDeviceCode == authorization.deviceCode else { throw HostingFailure.expired }
            let response = try await transport.form(provider: .github, path: "/login/oauth/access_token", fields: [
                "client_id": authorization.clientID, "device_code": authorization.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
            ])
            let token: TokenResponse = try decode(response.data)
            switch token.error {
            case "authorization_pending": continue
            case "slow_down": interval = min(interval + 5, 180); continue
            case "access_denied": throw HostingFailure.authorizationDenied
            case "expired_token": throw HostingFailure.expired
            case nil:
                let credential = try await identify(provider: .github, clientID: authorization.clientID, token: token)
                try Task.checkCancellation()
                guard activeDeviceCode == authorization.deviceCode else { throw HostingFailure.expired }
                activeDeviceCode = nil
                githubPollingInProgress = false
                try save(credential)
                return credential.account
            default: throw HostingFailure.authorizationDenied
            }
        }
        throw HostingFailure.expired
    }

    public func beginGitLab(clientID: String) throws -> GitLabAuthorization {
        try validateClientID(clientID)
        try store.checkAvailability()
        let state = try randomString(), verifier = try randomString()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        guard var components = URLComponents(string: "https://gitlab.com/oauth/authorize") else { throw HostingFailure.invalidAddress }
        components.queryItems = ["client_id": clientID, "redirect_uri": GitLabAuthorization.callback, "response_type": "code", "state": state,
                                 "scope": "api", "code_challenge": challenge, "code_challenge_method": "S256"].sorted(by: { $0.key < $1.key })
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw HostingFailure.invalidAddress }
        activeGitLabState = state
        gitLabExchangeInProgress = false
        return GitLabAuthorization(url: url, clientID: clientID, state: state, verifier: verifier, expiresAt: Date().addingTimeInterval(600))
    }

    public func completeGitLab(_ authorization: GitLabAuthorization, callback: URL) async throws -> HostingAccount {
        guard activeGitLabState == authorization.state, !gitLabExchangeInProgress, Date() < authorization.expiresAt,
              let components = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              components.scheme == GitLabAuthorization.callbackScheme, components.host == "oauth", components.path == "/gitlab",
              components.user == nil, components.password == nil, components.port == nil, components.fragment == nil else {
            throw HostingFailure.expired
        }
        let states = components.queryItems?.filter { $0.name == "state" } ?? []
        let codes = components.queryItems?.filter { $0.name == "code" } ?? []
        guard states.count == 1, states.first?.value == authorization.state, codes.count == 1, let code = codes.first?.value, !code.isEmpty else {
            throw HostingFailure.authorizationDenied
        }
        gitLabExchangeInProgress = true
        defer { if activeGitLabState == authorization.state { activeGitLabState = nil; gitLabExchangeInProgress = false } }
        let response = try await transport.form(provider: .gitlab, path: "/oauth/token", fields: [
            "client_id": authorization.clientID, "code": code, "grant_type": "authorization_code",
            "redirect_uri": GitLabAuthorization.callback, "code_verifier": authorization.verifier
        ])
        let token: TokenResponse = try decode(response.data)
        let credential = try await identify(provider: .gitlab, clientID: authorization.clientID, token: token)
        try Task.checkCancellation()
        guard activeGitLabState == authorization.state else { throw HostingFailure.expired }
        try save(credential)
        return credential.account
    }

    public func cancelAuthorization(provider: HostingProvider) {
        if provider == .github {
            authorizationGeneration = UUID()
            activeDeviceCode = nil
            githubPollingInProgress = false
        } else {
            activeGitLabState = nil
            gitLabExchangeInProgress = false
        }
    }

    /// Remove local credentials. A GitHub App user can revoke its authorization in GitHub settings.
    /// GitLab supports direct token revocation with its public client ID.
    public func disconnect(_ account: HostingAccount) async throws -> Bool {
        let credential = try store.load(account)
        invalidate(account)
        try store.remove(account)
        guard account.provider == .gitlab, let credential else { return false }
        do {
            _ = try await transport.form(provider: .gitlab, path: "/oauth/revoke", fields: ["client_id": credential.clientID, "token": credential.accessToken])
            return true
        } catch { return false }
    }

    /// Read only the registered app's installation metadata and accessible repository counts.
    public func githubRepositoryAccess(for account: HostingAccount) async throws -> GitHubRepositoryAccess {
        guard account.provider == .github else { throw HostingFailure.authorizationRequired }
        let credential = try await validCredential(account)
        guard credential.clientID == GitHubAppRegistration.clientID,
              try store.load(account)?.accessToken == credential.accessToken else { throw HostingFailure.authorizationRequired }
        let generation = generations[account.id]
        var installations: [GitHubInstallationPage.Installation] = []
        var seenIDs: Set<Int64> = []
        var page = 1
        while true {
            let result = try await transport.request(provider: .github, path: "/user/installations", query: [URLQueryItem(name: "per_page", value: "100"), URLQueryItem(name: "page", value: String(page))], token: credential.accessToken)
            guard generation == generations[account.id] else { throw HostingFailure.authorizationRequired }
            let decoded: GitHubInstallationPage = try decode(result.data)
            for installation in decoded.installations where installation.appId == GitHubAppRegistration.appID && installation.suspendedAt == nil {
                guard installation.id > 0 else { throw HostingFailure.invalidResponse }
                if seenIDs.insert(installation.id).inserted { installations.append(installation) }
            }
            guard result.headers["link"]?.contains("rel=\"next\"") == true else { break }
            guard page < 10 else { throw HostingFailure.invalidResponse }
            page += 1
        }
        var repositoryCount = 0
        for installation in installations {
            let result = try await transport.request(provider: .github, path: "/user/installations/\(installation.id)/repositories", query: [URLQueryItem(name: "per_page", value: "1")], token: credential.accessToken)
            guard generation == generations[account.id] else { throw HostingFailure.authorizationRequired }
            let count: GitHubRepositoryCount = try decode(result.data)
            let (sum, overflow) = repositoryCount.addingReportingOverflow(count.totalCount)
            guard count.totalCount >= 0, !overflow else { throw HostingFailure.invalidResponse }
            repositoryCount = sum
        }
        return GitHubRepositoryAccess(installationCount: installations.count, repositoryCount: repositoryCount,
                                      includesAllRepositories: installations.contains { $0.repositorySelection == "all" })
    }

    func request(account: HostingAccount, repository: HostedRepository, path: String,
                        query: [URLQueryItem] = [], method: String = "GET", json: Data? = nil) async throws -> HostingResponse {
        guard account.provider == repository.provider else { throw HostingFailure.authorizationRequired }
        let project = account.provider == .github ? "/repos/\(repository.path)" : "/projects/\(HostingTransport.component(repository.path))"
        guard path == project || path.hasPrefix(project + "/") else { throw HostingFailure.invalidAddress }
        let credential = try await validCredential(account)
        let generation = generations[account.id]
        guard try store.load(account)?.accessToken == credential.accessToken else { throw HostingFailure.authorizationRequired }
        let response = try await transport.request(provider: account.provider, path: path, query: query, method: method,
                                                   token: credential.accessToken, json: json)
        guard generation == generations[account.id] else { throw HostingFailure.authorizationRequired }
        return response
    }

    func graphQL(account: HostingAccount, repository: HostedRepository, query: String,
                       variables: [String: any Sendable]) async throws -> HostingResponse {
        guard account.provider == repository.provider else { throw HostingFailure.authorizationRequired }
        let credential = try await validCredential(account)
        let generation = generations[account.id]
        guard try store.load(account)?.accessToken == credential.accessToken else { throw HostingFailure.authorizationRequired }
        let json = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let response = try await transport.request(provider: repository.provider, path: "/graphql", method: "POST", token: credential.accessToken, json: json)
        guard generation == generations[account.id] else { throw HostingFailure.authorizationRequired }
        return response
    }

    private func validCredential(_ account: HostingAccount) async throws -> HostingCredential {
        guard let current = try store.load(account), current.account.provider == account.provider else { throw HostingFailure.authorizationRequired }
        guard let expiration = current.expiresAt, expiration.timeIntervalSinceNow < 60 else { return current }
        if let ongoing = refreshes[account.id] { return try await ongoing.value }
        guard let refreshToken = current.refreshToken else { throw HostingFailure.authorizationRequired }
        let generation = generations[account.id]
        let task = Task { [transport] in
            var fields = ["client_id": current.clientID, "grant_type": "refresh_token", "refresh_token": refreshToken]
            if account.provider == .gitlab { fields["redirect_uri"] = GitLabAuthorization.callback }
            let endpoint = account.provider == .github ? "/login/oauth/access_token" : "/oauth/token"
            let response = try await transport.form(provider: account.provider, path: endpoint, fields: fields)
            let token: TokenResponse = try self.decode(response.data)
            let next = try self.credential(account: current.account, clientID: current.clientID, token: token)
            guard generation == self.generations[account.id] else { throw HostingFailure.authorizationRequired }
            try self.store.save(next)
            return next
        }
        refreshes[account.id] = task
        defer { if generation == generations[account.id] { refreshes[account.id] = nil } }
        return try await task.value
    }

    private func invalidate(_ account: HostingAccount) {
        generations[account.id] = UUID()
        refreshes.removeValue(forKey: account.id)?.cancel()
    }

    private func save(_ credential: HostingCredential) throws {
        invalidate(credential.account)
        try store.save(credential)
    }

    private func identify(provider: HostingProvider, clientID: String, token: TokenResponse) async throws -> HostingCredential {
        guard let accessToken = token.accessToken, token.error == nil else { throw HostingFailure.authorizationDenied }
        let response = try await transport.request(provider: provider, path: "/user", token: accessToken)
        let identity: IdentityResponse = try decode(response.data)
        guard identity.id > 0, let username = provider == .github ? identity.login : identity.username, !username.isEmpty else { throw HostingFailure.invalidResponse }
        return try credential(account: HostingAccount(provider: provider, userID: String(identity.id), username: username), clientID: clientID, token: token)
    }

    private func credential(account: HostingAccount, clientID: String, token: TokenResponse) throws -> HostingCredential {
        guard token.error == nil, let value = token.accessToken, !value.isEmpty, !value.contains(where: \.isWhitespace),
              token.tokenType?.lowercased() == "bearer", let refresh = token.refreshToken, !refresh.isEmpty,
              let expires = token.expiresIn, expires > 0 else { throw HostingFailure.authorizationRequired }
        return HostingCredential(account: account, clientID: clientID, accessToken: value, refreshToken: refresh, expiresAt: Date().addingTimeInterval(Double(expires)))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let result = try? decoder.decode(T.self, from: data) else { throw HostingFailure.invalidResponse }
        return result
    }

    private func validateClientID(_ value: String) throws {
        guard !value.isEmpty, value.utf8.count <= 256, value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else {
            throw HostingFailure.invalidAddress
        }
    }

    private func randomString() throws -> String {
        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!) }
        guard status == errSecSuccess else { throw HostingFailure.unavailable }
        return Self.base64URL(bytes)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
