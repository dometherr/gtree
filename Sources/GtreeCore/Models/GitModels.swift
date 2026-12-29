import Foundation

public struct GitFailure: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
}

public struct Change: Hashable, Identifiable, Sendable {
    public let path: String
    public let index: String
    public let worktree: String
    public let original: String?
    public var id: String { path }
    public var isStaged: Bool { ![" ", "?", "!"].contains(index) }
    public var isUnstaged: Bool { ![" ", "!"].contains(worktree) }
    public var isUnmerged: Bool { ["DD", "AU", "UD", "UA", "DU", "AA", "UU"].contains(index + worktree) }
    public var supportsLineActions: Bool {
        original == nil && !isUnmerged &&
            !["U", "R", "C"].contains(index) && !["U", "R", "C"].contains(worktree)
    }
}

public struct Commit: Hashable, Identifiable, Sendable {
    public let id: String
    public let parents: [String]
    public let author: String
    public let email: String
    public let date: Date?
    public let subject: String
    public let refs: [String]
    public var short: String { String(id.prefix(7)) }
    public var initials: String { author.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() }
}

public struct Ref: Identifiable, Hashable, Sendable {
    public let id: String
    public let commit: String
    public let name: String
    public let kind: String
    public let upstream: String
    public let tracking: String
    public let objectID: String

    init(id: String, commit: String, name: String, kind: String, upstream: String, tracking: String,
         objectID: String? = nil) {
        self.id = id
        self.commit = commit
        self.name = name
        self.kind = kind
        self.upstream = upstream
        self.tracking = tracking
        self.objectID = objectID ?? commit
    }
}

public struct Stash: Identifiable, Hashable, Sendable {
    public let id: String
    public let message: String
}

public enum RepositorySync: Equatable, Sendable {
    case localOnly
    case noUpstream
    case upstreamGone(String)
    case tracking(upstream: String, ahead: Int, behind: Int)
}

public struct Repository: Equatable, Sendable {
    public let path: URL
    public let name: String
    public let branch: String
    public let headCommit: String?
    public let changes: [Change]
    public let commits: [Commit]
    public let hasMoreCommits: Bool
    public let refs: [Ref]
    public let stashes: [Stash]
    public let remotes: [String]
    public let worktrees: [URL]
    public let sync: RepositorySync
    public let version: String
    public internal(set) var operation: GitOperationState? = nil
    public var staged: [Change] { changes.filter(\.isStaged) }
    public var unstaged: [Change] { changes.filter(\.isUnstaged) }
}

public struct CommitFile: Identifiable, Hashable, Sendable {
    public let path: String
    public let status: String
    public let original: String?
    public var id: String { path }
}

public struct CommitDetail: Sendable {
    public let message: String
    public let files: [CommitFile]
    public let stats: String
}

public struct BranchComparison: Sendable {
    public let repository: URL
    public let source: Ref
    public let target: Ref
    public let sourceCommit: String
    public let targetCommit: String
    public let sourceOnlyCommits: Int
    public let targetOnlyCommits: Int
    public let hasCommonAncestor: Bool
    public let files: [CommitFile]
    public let stats: String
}

public struct GitResult: Sendable {
    public let command: String
    public let output: String
}

public enum GitAction: Sendable {
    case stage([String]), unstage([String]), stageAll, commit(String)
    case workingFile(WorkingFilePlan), discardAll(DiscardAllPlan)
    case amend(CommitAmendPlan, includeStaged: Bool, message: String?)
    case operation(GitOperationState, GitOperationAction, message: String? = nil)
    case interactiveRebase(InteractiveRebasePlan, [RebaseInstruction])
    case branch(String, String?), switchBranch(String), merge(String)
    case deleteBranch(BranchDeletionPlan)
    case fetch, fetchRemote(String), pull, push, stash(String), stashApply(String)
    case tag(String, String), deleteTag(Ref), revert(String), cherryPick(String)
}

