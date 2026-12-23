import Foundation

/// Authenticated HTTP traffic stays on the explicitly supported provider hosts.
/// Redirects are denied so an authorization header or OAuth body cannot be forwarded.
final class HostingRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct HostingResponse: Sendable {
    public let data: Data
    public let headers: [String: String]
}

public struct HostingTransport: Sendable {
    private let session: URLSession
    private let maxResponseBytes = 16_000_000

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        session = URLSession(configuration: configuration, delegate: HostingRedirectDelegate(), delegateQueue: nil)
    }

    init(configuration: URLSessionConfiguration) {
        session = URLSession(configuration: configuration, delegate: HostingRedirectDelegate(), delegateQueue: nil)
    }

    public func request(provider: HostingProvider, path: String, query: [URLQueryItem] = [], method: String = "GET",
                        token: String? = nil, json: Data? = nil) async throws -> HostingResponse {
        let prefix = provider == .github ? "" : path == "/graphql" ? "/api" : "/api/v4"
        guard path.hasPrefix("/"), !path.contains("?"), !path.contains("#"), !path.contains("\\") else { throw HostingFailure.invalidAddress }
        guard var components = URLComponents(string: "https://\(provider.apiHost)\(prefix)\(path)"),
              components.percentEncodedPath == prefix + path, components.host == provider.apiHost,
              !components.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !components.path.contains("\\"),
              !query.contains(where: { ["access_token", "private_token"].contains($0.name.lowercased()) }) else { throw HostingFailure.invalidAddress }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw HostingFailure.invalidAddress }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = json
        if let json, json.count > maxResponseBytes { throw HostingFailure.invalidResponse }
        if json != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue(provider == .github && path != "/graphql" ? "application/vnd.github+json" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("Gtree", forHTTPHeaderField: "User-Agent")
        if provider == .github { request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version") }
        if let token {
            guard !token.isEmpty, !token.contains(where: \.isWhitespace) else { throw HostingFailure.authorizationRequired }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return try await send(request, expectedHost: provider.apiHost)
    }

    func form(provider: HostingProvider, path: String, fields: [String: String]) async throws -> HostingResponse {
        guard ["/login/device/code", "/login/oauth/access_token", "/oauth/token", "/oauth/revoke"].contains(path),
              (provider == .github) == path.hasPrefix("/login/") else { throw HostingFailure.invalidAddress }
        guard let url = URL(string: "https://\(provider.host)\(path)") else { throw HostingFailure.invalidAddress }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(fields.sorted(by: { $0.key < $1.key }).map { "\(Self.component($0.key))=\(Self.component($0.value))" }.joined(separator: "&").utf8)
        return try await send(request, expectedHost: provider.host)
    }

    public static func component(_ string: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private func send(_ request: URLRequest, expectedHost: String) async throws -> HostingResponse {
        guard request.url?.scheme == "https", request.url?.host == expectedHost,
              request.url?.port == nil, request.url?.user == nil, request.url?.password == nil else { throw HostingFailure.invalidAddress }
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard data.count <= maxResponseBytes, let http = response as? HTTPURLResponse,
                  http.url?.host == expectedHost, http.url?.scheme == "https" else { throw HostingFailure.invalidResponse }
            switch http.statusCode {
            case 200..<300: break
            case 401: throw HostingFailure.authorizationRequired
            case 403:
                if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" { throw HostingFailure.rateLimited }
                throw HostingFailure.authorizationDenied
            case 429: throw HostingFailure.rateLimited
            case 500..<600: throw HostingFailure.unavailable
            default: throw HostingFailure.rejected(http.statusCode)
            }
            let names = ["link", "x-next-page", "x-total-pages", "x-ratelimit-remaining", "x-ratelimit-reset", "retry-after"]
            let headers = names.reduce(into: [String: String]()) { result, name in
                result[name] = http.value(forHTTPHeaderField: name)
            }
            return HostingResponse(data: data, headers: headers)
        } catch let failure as HostingFailure { throw failure }
        catch {
            if Task.isCancelled { throw CancellationError() }
            // Do not propagate server bodies or underlying errors that may contain secret material.
            throw HostingFailure.unavailable
        }
    }
}
