import Foundation

public struct RecentRepository: Codable, Equatable, Identifiable, Sendable {
    public let path: URL
    public let name: String
    public var id: String { path.path }
}

/// Bounded most-recently-used history, independent of which repository tabs
/// are currently open. Store paths only, never repository contents.
public struct RecentRepositoryHistory: Codable, Equatable, Sendable {
    private static let maximumCount = 20
    public private(set) var entries: [RecentRepository] = []

    public init() {}

    public init(data: Data?) {
        guard let data, let saved = try? JSONDecoder().decode(Self.self, from: data) else { return }
        for entry in saved.entries.reversed() { record(path: entry.path, name: entry.name) }
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    public mutating func record(path: URL, name: String) {
        guard path.isFileURL else { return }
        let normalized = URL(fileURLWithPath: path.path, isDirectory: true).standardizedFileURL
        let entry = RecentRepository(path: normalized, name: name.isEmpty ? normalized.lastPathComponent : name)
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        if entries.count > Self.maximumCount { entries.removeLast(entries.count - Self.maximumCount) }
    }

    public mutating func clear() {
        entries.removeAll()
    }
}
