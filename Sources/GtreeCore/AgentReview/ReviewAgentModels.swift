import Foundation

public enum AgentReviewPurpose: String, Codable, Sendable { case review, question, draft }

public struct AgentReviewFile: Codable, Equatable, Sendable {
    public let path: String
    public let content: String
    public init(path: String, content: String) { self.path = path; self.content = content }
}

public struct AgentReviewContext: Codable, Equatable, Sendable {
    public let revision: String
    public let files: [AgentReviewFile]
    public let omittedFileCount: Int

    public init(revision: String, files: [AgentReviewFile], additionalOmitted: Int = 0) throws {
        var admitted: [AgentReviewFile] = []
        var bytes = 0
        for file in files {
            let size = file.path.utf8.count + file.content.utf8.count
            guard !file.content.isEmpty, size <= 60_000, bytes + size <= 180_000, admitted.count < 40,
                  !Self.sensitivePath(file.path), !Self.containsCredential(file.path), !Self.containsCredential(file.content) else { continue }
            admitted.append(file)
            bytes += size
        }
        guard !admitted.isEmpty else { throw AgentReviewFailure.noReviewableContent }
        self.revision = revision
        self.files = admitted
        omittedFileCount = files.count - admitted.count + max(0, additionalOmitted)
    }

    public static func fromHosted(revision: String, files: [HostedReviewFile]) throws -> AgentReviewContext {
        try AgentReviewContext(revision: revision, files: files.map { AgentReviewFile(path: $0.path, content: $0.patch ?? "") })
    }

    static func sensitivePath(_ path: String) -> Bool {
        let components = path.lowercased().split(separator: "/")
        guard let name = components.last else { return true }
        return components.contains { [".ssh", ".aws", ".gnupg", ".git", ".codex", ".secrets"].contains($0) } ||
            name.hasPrefix(".env") || name.hasPrefix("id_rsa") || name.hasPrefix("id_ed25519") ||
            ["credentials", "credentials.json", "secrets.json", "auth.json", ".netrc", ".npmrc", ".pypirc"].contains(name) ||
            [".pem", ".key", ".p12", ".pfx"].contains(where: { name.hasSuffix($0) })
    }

    static func containsCredential(_ content: String) -> Bool {
        let patterns = [#"-----BEGIN [A-Z ]*PRIVATE KEY-----"#, #"\b(?:gh[pousr]_|github_pat_|glpat-|sk-(?:proj-)?)[A-Za-z0-9_-]{12,}"#,
                        #"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#, #"(?i)\b(?:password|api[_-]?key|access[_-]?token|client[_-]?secret)\s*[:=]\s*["'][^"'\s]{8,}["']"#]
        return patterns.contains { content.range(of: $0, options: .regularExpression) != nil }
    }
}

public struct AgentReviewMessage: Codable, Equatable, Sendable {
    public let role: String
    public let text: String
    public init(role: String, text: String) { self.role = role; self.text = text }
}

public struct AgentReviewInput: Codable, Sendable {
    public let purpose: AgentReviewPurpose
    public let context: AgentReviewContext
    public let question: String
    public let conversation: [AgentReviewMessage]

    public init(purpose: AgentReviewPurpose, context: AgentReviewContext, question: String = "", conversation: [AgentReviewMessage] = []) throws {
        guard question.utf8.count <= 8_000, !AgentReviewContext.containsCredential(question),
              !conversation.contains(where: { AgentReviewContext.containsCredential($0.text) }) else { throw AgentReviewFailure.sensitiveInput }
        self.purpose = purpose; self.context = context; self.question = question
        self.conversation = Array(conversation.suffix(8)).filter { $0.text.utf8.count <= 12_000 }
    }
}

public struct AgentReviewFinding: Codable, Equatable, Sendable {
    public let path: String
    public let side: String
    public let line: Int
    public let severity: String
    public let message: String

    private var proposedAnchor: HostedLineAnchor? {
        guard ["old", "new"].contains(side), line > 0 else { return nil }
        return HostedLineAnchor(path: path, side: side == "old" ? .old : .new, line: line)
    }

    public func anchor(in files: [HostedReviewFile]) -> HostedLineAnchor? {
        guard let anchor = proposedAnchor else { return nil }
        return files.contains(where: { $0.contains(anchor) }) ? anchor : nil
    }

    public func anchor(in index: HostedReviewAnchorIndex) -> HostedLineAnchor? {
        guard let anchor = proposedAnchor, index.contains(anchor) else { return nil }
        return anchor
    }
}

/// Immutable lookup for presenting findings against one validated review snapshot.
/// Hosted writes still verify the exact revision and patch through the provider.
public struct HostedReviewAnchorIndex: Sendable {
    private struct LineNumbers: Sendable {
        var old: Set<Int> = []
        var new: Set<Int> = []
    }

    private var paths: [String: LineNumbers] = [:]

    public init(files: [HostedReviewFile]) {
        for file in files {
            guard let diff = file.validatedDiff() else { continue }
            var numbers = paths[file.path] ?? LineNumbers()
            for line in diff.lines {
                if let old = line.oldNumber { numbers.old.insert(old) }
                if let new = line.newNumber { numbers.new.insert(new) }
            }
            paths[file.path] = numbers
        }
    }

    public func contains(_ anchor: HostedLineAnchor) -> Bool {
        guard anchor.line > 0, let numbers = paths[anchor.path] else { return false }
        return anchor.side == .old ? numbers.old.contains(anchor.line) : numbers.new.contains(anchor.line)
    }

    /// Include hash table storage in the review snapshot's approximate cache budget.
    public var estimatedByteCount: Int {
        paths.reduce(0) { $0 + $1.key.utf8.count + ($1.value.old.count + $1.value.new.count) * MemoryLayout<Int>.stride * 3 }
    }
}

public struct AgentReviewOutput: Codable, Equatable, Sendable {
    public let summary: String
    public let findings: [AgentReviewFinding]
    public let title: String?
    public let description: String?
}

public enum AgentReviewFailure: LocalizedError, Equatable, Sendable {
    case runtimeMissing, signInRequired, isolatedModeUnavailable, unavailable, timedOut, malformedResponse, noReviewableContent, sensitiveInput
    public var errorDescription: String? {
        switch self {
        case .runtimeMissing: "Install the supported Codex runtime to connect ChatGPT."
        case .signInRequired: "Sign in to the local Codex runtime with your ChatGPT account."
        case .isolatedModeUnavailable: "This Codex runtime cannot start an isolated review. Update Codex to continue."
        case .unavailable: "The local Codex connection failed. Check the runtime and retry."
        case .timedOut: "The agent took too long to respond. Try a smaller review scope."
        case .malformedResponse: "The agent returned an incomplete or unexpected result."
        case .noReviewableContent: "No reviewable text remains after filtering sensitive and oversized files."
        case .sensitiveInput: "The request appears to contain credentials or is too large. Edit the request before sending it."
        }
    }
}

public struct AgentReviewModel: Codable, Hashable, Sendable, Identifiable {
    public let model: String
    public let displayName: String
    public let defaultReasoningEffort: String?
    public let isDefault: Bool
    public var id: String { model }

    public init(model: String, displayName: String, defaultReasoningEffort: String? = nil, isDefault: Bool = false) {
        self.model = model; self.displayName = displayName
        self.defaultReasoningEffort = defaultReasoningEffort; self.isDefault = isDefault
    }
}

public protocol ReviewAgent: Sendable {
    func verifyConnection() async throws
    func listModels() async throws -> [AgentReviewModel]
    func respond(to input: AgentReviewInput, model: AgentReviewModel?) async throws -> AgentReviewOutput
}

public extension ReviewAgent {
    func respond(to input: AgentReviewInput) async throws -> AgentReviewOutput {
        try await respond(to: input, model: nil)
    }
}
