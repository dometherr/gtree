import Foundation

/// An entry in a committed Git tree or a working tree. Object IDs are empty for untracked entries and working folders.
public struct RepositoryTreeEntry: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case directory, file, symbolicLink, submodule }

    public let path: String
    public let objectID: String
    public let mode: String
    public let kind: Kind
    public let size: Int?
    public var id: String { path }
    public var name: String { String(path.split(separator: "/").last ?? "") }
    public var parentPath: String {
        guard let separator = path.lastIndex(of: "/") else { return "" }
        return String(path[..<separator])
    }
}

public enum RepositoryFilePreview: Equatable, Sendable {
    case text(String)
    case binary(Data)
    case tooLarge(bytes: Int)
    case submodule(commit: String)
}
