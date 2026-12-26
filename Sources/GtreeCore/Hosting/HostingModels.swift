import Foundation

public enum HostingProvider: String, Codable, CaseIterable, Hashable, Sendable {
    case github, gitlab

    public var title: String { self == .github ? "GitHub" : "GitLab" }
    public var host: String { self == .github ? "github.com" : "gitlab.com" }
    public var apiHost: String { self == .github ? "api.github.com" : host }
    public var requestName: String { self == .github ? "Pull request" : "Merge request" }
}

public struct HostedRepository: Hashable, Sendable {
    public let provider: HostingProvider
    public let remote: String
    public let path: String

    /// Only the public SaaS hosts are supported. The returned identity contains no URL credentials.
    public init?(remote: String, address: String) {
        guard !remote.isEmpty, !remote.hasPrefix("-"), !address.contains(where: \.isWhitespace) else { return nil }
        let host: String
        let rawPath: String
        if address.contains("://") {
            guard let url = URLComponents(string: address), let urlHost = url.host,
                  ["https", "ssh"].contains(url.scheme?.lowercased() ?? ""),
                  url.password == nil, url.query == nil, url.fragment == nil,
                  url.port == nil || (url.scheme == "ssh" && url.port == 22) || (url.scheme == "https" && url.port == 443),
                  url.percentEncodedPath.hasPrefix("/") else { return nil }
            host = urlHost.lowercased()
            rawPath = String(url.percentEncodedPath.dropFirst())
        } else {
            let parts = address.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let sshHost = parts[0].split(separator: "@").last,
                  parts[0].split(separator: "@").count <= 2 else { return nil }
            host = sshHost.lowercased()
            rawPath = String(parts[1])
        }
        guard let provider = HostingProvider.allCases.first(where: { $0.host == host }) else { return nil }
        var project = rawPath
        if project.hasSuffix(".git") { project.removeLast(4) }
        let components = project.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 2, provider != .github || components.count == 2,
              components.allSatisfy(Self.validComponent) else { return nil }
        self.provider = provider
        self.remote = remote
        self.path = project
    }

    public func githubPullRequestURL(_ request: HostedReviewRequest) -> URL? {
        guard provider == .github, request.id > 0,
              path.caseInsensitiveCompare(request.targetProject) == .orderedSame else { return nil }
        return URL(string: "https://github.com/\(path)/pull/\(request.id)")
    }

    private static func validComponent(_ component: Substring) -> Bool {
        guard !component.isEmpty, component != ".", component != ".." else { return false }
        return component.utf8.allSatisfy { byte in
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || [45, 46, 95].contains(byte)
        }
    }
}

public struct HostingAccount: Codable, Hashable, Identifiable, Sendable {
    public let provider: HostingProvider
    public let userID: String
    public let username: String
    public var id: String { "\(provider.rawValue):\(userID)" }

    public init(provider: HostingProvider, userID: String, username: String) {
        self.provider = provider
        self.userID = userID
        self.username = username
    }
}

public enum HostingFailure: LocalizedError, Equatable, Sendable {
    case invalidAddress, invalidResponse, authorizationRequired, authorizationDenied, expired, rateLimited, unavailable, storageUnavailable
    case rejected(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "The hosting address is invalid or unsupported."
        case .invalidResponse: "The hosting service returned an unexpected response."
        case .authorizationRequired: "Connect or reauthorize your hosting account."
        case .authorizationDenied: "The hosting service denied this action."
        case .expired: "The authorization session expired. Connect again."
        case .rateLimited: "The hosting service is rate limiting requests. Try again later."
        case .unavailable: "The hosting service is unavailable. Check your connection and retry."
        case .storageUnavailable: "Secure Keychain storage is unavailable. Account credentials cannot be stored."
        case .rejected(let status): "The hosting service rejected the request (HTTP \(status))."
        }
    }
}

extension GitService {
    public func hostedRepositories(_ directory: URL) throws -> [HostedRepository] {
        let names = try git(directory, ["remote"]).split(separator: "\n").map(String.init)
        return names.compactMap { name in
            guard !name.hasPrefix("-"), let address = try? git(directory, ["remote", "get-url", "--", name])
                .trimmingCharacters(in: .newlines) else { return nil }
            return HostedRepository(remote: name, address: address)
        }
    }
}
