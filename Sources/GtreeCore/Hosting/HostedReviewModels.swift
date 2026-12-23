import Foundation

public enum HostedRequestState: String, CaseIterable, Sendable {
    case open, merged, closed
    public var title: String { rawValue.capitalized }
}

public struct HostedRevision: Equatable, Hashable, Sendable {
    public let head: String
    public let base: String
    public let start: String?
    public var targetHead: String? = nil

    public var isValid: Bool { [head, base].allSatisfy(Self.validSHA) && (start.map(Self.validSHA) ?? true) && (targetHead.map(Self.validSHA) ?? true) }
    private static func validSHA(_ sha: String) -> Bool { (sha.count == 40 || sha.count == 64) && sha.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) } }
}

public struct HostedReviewRequest: Identifiable, Equatable, Sendable {
    public let id: Int
    public let title: String
    public let description: String
    public let author: String
    public let authorID: String
    public let sourceBranch: String
    public let targetBranch: String
    public let sourceProject: String
    public let targetProject: String
    public let state: HostedRequestState
    public let draft: Bool
    public let revision: HostedRevision?
    public let mergeable: Bool
    public let mergeStatus: String
    public var changedFileCount: Int? = nil
    public var filesMayBeTruncated = false
}

public struct HostedReviewFile: Identifiable, Equatable, Sendable {
    public let path: String
    public let previousPath: String?
    public let status: String
    public let patch: String?
    public let additions: Int?
    public let deletions: Int?
    public var id: String { path }

    public var lines: [DiffLine] { patch.map { UnifiedDiff($0).lines } ?? [] }

    func validatedDiff() -> UnifiedDiff? {
        guard let patch else { return nil }
        let diff = UnifiedDiff(patch)
        guard diff.hasCompleteHunks,
              additions.map({ count in diff.lines.filter { $0.kind == .addition }.count == count }) ?? true,
              deletions.map({ count in diff.lines.filter { $0.kind == .deletion }.count == count }) ?? true else { return nil }
        return diff
    }

    func contains(_ anchor: HostedLineAnchor) -> Bool {
        guard path == anchor.path, anchor.line > 0, let diff = validatedDiff() else { return false }
        return diff.lines.contains { anchor.side == .new ? $0.newNumber == anchor.line : $0.oldNumber == anchor.line }
    }
}

public struct HostedLineAnchor: Equatable, Hashable, Sendable {
    public enum Side: String, Sendable { case old, new }
    public let path: String
    public let side: Side
    public let line: Int

    public init(path: String, side: Side, line: Int) {
        self.path = path
        self.side = side
        self.line = line
    }
}

public struct HostedReviewComment: Identifiable, Equatable, Sendable {
    public let id: String
    public let author: String
    public let body: String
    public let kind: String?
}

public struct HostedDiscussion: Identifiable, Equatable, Sendable {
    public let id: String
    public let anchor: HostedLineAnchor?
    public let outdated: Bool
    public let resolved: Bool?
    public let canReply: Bool
    public let comments: [HostedReviewComment]
    public var providerThreadID: String? = nil
}

public struct HostedRequestDraft: Sendable {
    public let source: String
    public let target: String
    public let title: String
    public let description: String
    public let expectedRevision: HostedRevision

    public init(source: String, target: String, title: String, description: String, expectedRevision: HostedRevision) {
        self.source = source
        self.target = target
        self.title = title
        self.description = description
        self.expectedRevision = expectedRevision
    }
}

public enum HostedReviewDecision: String, CaseIterable, Sendable { case approve, requestChanges, comment }
public enum HostedMergeMethod: String, CaseIterable, Hashable, Sendable { case merge, squash, rebase }

public struct HostedReviewCapabilities: Sendable {
    public let mergeMethods: Set<HostedMergeMethod>
    public let requestChanges: Bool
    public let canResolveDiscussions: Bool
}

public struct HostedRequestPage: Sendable {
    public let requests: [HostedReviewRequest]
    public let hasMore: Bool
}

public enum HostedReviewFailure: LocalizedError, Equatable, Sendable {
    case staleRevision, invalidInput, unavailablePatch, blockedMerge, incompleteResult, unsupportedAction, quickAction, decisionRecordedCommentFailed
    public var errorDescription: String? {
        switch self {
        case .staleRevision: "The source or target revision changed. Refresh the request and review it again."
        case .invalidInput: "Check the selected request, branch, and comment content."
        case .unavailablePatch: "The selected diff line is unavailable for this revision."
        case .blockedMerge: "The hosting service has not marked this request ready to merge."
        case .incompleteResult: "The hosting service returned an incomplete result. Refresh before retrying any action."
        case .unsupportedAction: "This action is unavailable for the selected hosting provider or request."
        case .quickAction: "GitLab quick actions can change repository state. Remove command lines beginning with a slash before publishing this text."
        case .decisionRecordedCommentFailed: "Your review decision was recorded, but its accompanying comment could not be confirmed. Refresh discussions before retrying the comment."
        }
    }
}

public struct HostedBranchCatalog: Equatable, Sendable {
    public let names: [String]
    public let defaultBranch: String?

    init(names: [String], defaultBranch: String?) {
        self.names = Array(Set(names.filter { !$0.isEmpty })).sorted()
        self.defaultBranch = defaultBranch.flatMap { names.contains($0) ? $0 : nil }
    }
}

public protocol HostedReviewProvider: Sendable {
    var repository: HostedRepository { get }
    var account: HostingAccount { get }
    func list(state: HostedRequestState, page: Int) async throws -> HostedRequestPage
    func detail(_ number: Int) async throws -> HostedReviewRequest
    func capabilities() async throws -> HostedReviewCapabilities
    func branches() async throws -> HostedBranchCatalog
    func branchRevision(source: String, target: String) async throws -> HostedRevision
    func files(_ request: HostedReviewRequest) async throws -> [HostedReviewFile]
    func discussions(_ request: HostedReviewRequest) async throws -> [HostedDiscussion]
    /// For read-only presentation immediately after obtaining fresh `detail`.
    /// Implementations must revalidate the returned snapshot before exposing it.
    func files(afterDetail request: HostedReviewRequest) async throws -> [HostedReviewFile]
    func discussions(afterDetail request: HostedReviewRequest) async throws -> [HostedDiscussion]
    func create(_ draft: HostedRequestDraft) async throws -> HostedReviewRequest
    func comment(_ request: HostedReviewRequest, body: String, anchor: HostedLineAnchor?) async throws
    func reply(_ request: HostedReviewRequest, discussion: HostedDiscussion, body: String) async throws
    func resolve(_ request: HostedReviewRequest, discussion: HostedDiscussion, resolved: Bool) async throws
    func review(_ request: HostedReviewRequest, decision: HostedReviewDecision, body: String) async throws
    func merge(_ request: HostedReviewRequest, method: HostedMergeMethod) async throws
}

extension HostedReviewProvider {
    public func files(afterDetail request: HostedReviewRequest) async throws -> [HostedReviewFile] { try await files(request) }
    public func discussions(afterDetail request: HostedReviewRequest) async throws -> [HostedDiscussion] { try await discussions(request) }

    func validateReadSnapshot(_ expected: HostedReviewRequest) async throws -> HostedReviewRequest {
        let current = try await validate(expected, openOnly: false)
        guard current.state == expected.state else { throw HostedReviewFailure.staleRevision }
        return current
    }

    func validate(_ expected: HostedReviewRequest, openOnly: Bool = true) async throws -> HostedReviewRequest {
        let current = try await detail(expected.id)
        guard let revision = expected.revision, revision.isValid, current.revision == revision,
              current.sourceBranch == expected.sourceBranch, current.targetBranch == expected.targetBranch,
              current.sourceProject == expected.sourceProject, current.targetProject == expected.targetProject,
              !openOnly || current.state == .open else { throw HostedReviewFailure.staleRevision }
        return current
    }

    func validateBody(_ body: String) throws {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              body.utf8.count <= 65_536 else { throw HostedReviewFailure.invalidInput }
    }
}
