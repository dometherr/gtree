import Foundation

/// Resolves document links against repository paths without consulting the
/// working tree or permitting paths outside the selected Git snapshot.
public struct RepositoryDocumentLink: Equatable {
    public let path: String
    public let fragment: String?

    public init?(href: String, relativeTo document: String) {
        guard let url = URLComponents(string: href), url.scheme == nil, url.host == nil else { return nil }
        fragment = url.fragment
        if url.path.isEmpty {
            path = document
            return
        }
        var components = url.path.hasPrefix("/") ? [] : document.split(separator: "/").dropLast().map(String.init)
        for component in url.path.split(separator: "/") {
            switch component {
            case ".": continue
            case "..":
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default: components.append(String(component))
            }
        }
        guard !components.isEmpty else { return nil }
        path = components.joined(separator: "/")
    }
}
