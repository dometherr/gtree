import Foundation

public struct BranchGraphSnapshot: Sendable {
    public struct Node: Identifiable, Sendable {
        public let id: String
        public let parents: [String]
        public let subject: String
        public let author: String
        public let date: Date?

        init(id: String, parents: [String], subject: String, author: String = "", date: Date? = nil) {
            self.id = id
            self.parents = parents
            self.subject = subject
            self.author = author
            self.date = date
        }
    }

    public let nodes: [Node]
    public let hasMore: Bool
}

public struct BranchGraphRelationship: Sendable {
    public let topicOnly: Int
    public let baseOnly: Int
    public let mergeBases: Set<String>
}

extension GitService {
    public func branchGraph(_ directory: URL, tips: [String]) throws -> BranchGraphSnapshot {
        guard !tips.isEmpty else { return BranchGraphSnapshot(nodes: [], hasMore: false) }
        let limit = 240
        guard tips.count <= 384 else {
            throw GitFailure(message: "There are too many branch tips to display together. Choose a topic and base and focus the graph.")
        }
        for id in tips { try validateCommit(id) }
        let raw = try git(directory, ["--no-replace-objects", "--no-lazy-fetch", "log", "-z", "--topo-order", "--no-notes", "--no-show-signature",
                                      "--format=%H%x00%P%x00%s%x00%an%x00%at", "-n", String(limit + 1)] + tips + ["--"],
                          outputLimit: 2_000_000)
        let fields = raw.components(separatedBy: "\0")
        let fieldCount = 5
        guard (fields.count - 1).isMultiple(of: fieldCount), fields.last == "" else {
            throw GitFailure(message: "Could not read branch graph history.")
        }
        let positions = stride(from: 0, to: fields.count - 1, by: fieldCount)
        let nodes = positions.prefix(limit).map { index in
            BranchGraphSnapshot.Node(id: fields[index], parents: fields[index + 1].split(separator: " ").map(String.init),
                                     subject: fields[index + 2], author: fields[index + 3],
                                     date: TimeInterval(fields[index + 4]).map(Date.init(timeIntervalSince1970:)))
        }
        return BranchGraphSnapshot(nodes: nodes, hasMore: fields.count > limit * fieldCount + 1)
    }

    public func branchGraphRelationship(_ directory: URL, topic: String, base: String) throws -> BranchGraphRelationship {
        try validateCommit(topic)
        try validateCommit(base)
        let counts = try git(directory, ["--no-replace-objects", "--no-lazy-fetch", "rev-list", "--left-right", "--count", "\(topic)...\(base)", "--"],
                             outputLimit: 1_024).split(whereSeparator: \.isWhitespace)
        guard counts.count == 2, let topicOnly = Int(counts[0]), let baseOnly = Int(counts[1]) else {
            throw GitFailure(message: "Could not read the relationship between these branches.")
        }
        let bases = try git(directory, ["--no-replace-objects", "--no-lazy-fetch", "merge-base", "--all", topic, base], accepted: [0, 1],
                            outputLimit: 64_000).split(whereSeparator: \.isNewline).map(String.init)
        return BranchGraphRelationship(topicOnly: topicOnly, baseOnly: baseOnly, mergeBases: Set(bases))
    }
}
