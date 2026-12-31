import Foundation

public enum AgentReviewPurpose: String, Codable, Sendable { case review, question, draft, conflict }

public struct AgentReviewFile: Codable, Equatable, Sendable {
    public enum Format: String, Codable, Sendable { case source, unifiedDiff, selectedLines }
    public let path: String
    public let content: String
    public let format: Format
    /// Optional complete post-change file from the context's immutable head.
    /// The patch stays authoritative for finding coordinates.
    public let headSource: String?

    public init(path: String, content: String, format: Format = .source, headSource: String? = nil) {
        self.path = path; self.content = content; self.format = format; self.headSource = headSource
    }

    var textBytes: Int { path.utf8.count + content.utf8.count + (headSource?.utf8.count ?? 0) }

    func acceptsHeadSource(_ source: String) -> Bool {
        guard format == .unifiedDiff, !source.isEmpty, !source.contains("\0"),
              source.utf8.count <= AgentReviewContext.fileByteLimit,
              !AgentReviewContext.containsCredential(source) else { return false }
        let diff = UnifiedDiff(content)
        guard diff.hasCompleteHunks else { return false }
        var sourceLines = source.components(separatedBy: "\n")
        if source.utf8.last == 10 { sourceLines.removeLast() }
        let afterLines = diff.lines.filter { $0.newNumber != nil }
        return !afterLines.isEmpty && afterLines.allSatisfy { line in
            guard let number = line.newNumber, number > 0, number <= sourceLines.count else { return false }
            return sourceLines[number - 1] == line.text
        }
    }
}

public struct AgentReviewContext: Codable, Equatable, Sendable {
    public let revision: String
    public let files: [AgentReviewFile]
    public let omittedFileCount: Int
    static let fileByteLimit = 60_000
    static let totalByteLimit = 180_000

    public init(revision: String, files: [AgentReviewFile], additionalOmitted: Int = 0) throws {
        guard revision.utf8.count <= 128, !Self.containsCredential(revision),
              additionalOmitted >= 0, additionalOmitted <= Int.max - files.count else { throw AgentReviewFailure.sensitiveInput }
        var admitted: [AgentReviewFile] = []
        var supplemental: [Int: String] = [:]
        var bytes = 0
        // Preserve patch coverage first. File context consumes only the
        // remaining transfer budget, so it cannot crowd out approved diffs.
        for file in files {
            let size = file.path.utf8.count + file.content.utf8.count
            guard !file.content.isEmpty, size <= Self.fileByteLimit, bytes + size <= Self.totalByteLimit, admitted.count < 40,
                  !Self.sensitivePath(file.path), !Self.containsCredential(file.path), !Self.containsCredential(file.content) else { continue }
            if let source = file.headSource { supplemental[admitted.count] = source }
            admitted.append(AgentReviewFile(path: file.path, content: file.content, format: file.format))
            bytes += size
        }
        guard !admitted.isEmpty else { throw AgentReviewFailure.noReviewableContent }
        for index in admitted.indices {
            guard let source = supplemental[index], bytes + source.utf8.count <= Self.totalByteLimit else { continue }
            let file = admitted[index]
            guard file.acceptsHeadSource(source) else { continue }
            admitted[index] = AgentReviewFile(path: file.path, content: file.content, format: file.format, headSource: source)
            bytes += source.utf8.count
        }
        self.revision = revision
        self.files = admitted
        omittedFileCount = files.count - admitted.count + additionalOmitted
    }

    public static func fromHosted(revision: String, files: [HostedReviewFile], headSources: [String: String] = [:]) throws -> AgentReviewContext {
        try AgentReviewContext(revision: revision, files: files.map { file in
            let patch = file.patch ?? ""
            let complete = patch.utf8.count <= Self.fileByteLimit && file.validatedDiff() != nil
            return AgentReviewFile(path: file.path, content: complete ? patch : "", format: .unifiedDiff, headSource: headSources[file.path])
        })
    }


    static func sensitivePath(_ path: String) -> Bool {
        let components = path.lowercased().split(separator: "/")
        guard let name = components.last else { return true }
        let credentialDirectories: Set<Substring> = [".ssh", ".aws", ".gnupg", ".git", ".codex", ".secrets", ".kube", ".azure", ".docker", ".config"]
        let credentialNames: Set<Substring> = ["credentials", "auth.json", ".netrc", ".npmrc", ".pypirc", ".git-credentials", ".gitconfig",
                                                ".pgpass", ".my.cnf", ".htpasswd", "kubeconfig", "kubeconfig.yaml", "kubeconfig.yml",
                                                "local.properties", "google-services.json", "googleservice-info.plist", "service-account.json"]
        let credentialExtensions = [".pem", ".key", ".p12", ".pfx", ".p8", ".jks", ".keystore", ".kdbx", ".tfstate", ".tfstate.backup", ".tfvars", ".tfvars.json", ".env"]
        let configExtensions = [".json", ".yaml", ".yml", ".toml", ".ini", ".properties", ".xml", ".txt", ".plist"]
        let credentialConfig = ["credential", "secret", "service-account", "service_account", "private-key", "private_key"].contains { name.hasPrefix($0) } &&
            configExtensions.contains { name.hasSuffix($0) }
        let clusterCredential = components.contains("kube") && ["config", "credentials"].contains(name)
        return components.contains(where: credentialDirectories.contains) || credentialNames.contains(name) ||
            name.hasPrefix(".env") || name.hasPrefix("id_rsa") || name.hasPrefix("id_ed25519") || name.hasPrefix("id_ecdsa") ||
            credentialExtensions.contains(where: { name.hasSuffix($0) }) || credentialConfig || clusterCredential
    }

    static func containsCredential(_ content: String) -> Bool {
        let patterns = [
            #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
            #"\b(?:gh[pousr]_|github_pat_|glpat-|sk-(?:proj-)?|npm_|xox[baprs]-)[A-Za-z0-9_-]{12,}"#,
            #"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#,
            #"(?i)\b(?:authorization|proxy-authorization)["']?\s*[:=]\s*["']?(?:bearer|basic)\s+[A-Za-z0-9+/=_-]{8,}"#,
            #"(?i)\b(?:password|passwd|api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|secret[_-]?access[_-]?key|private[_-]?key|auth[_-]?token)["']?\s*[:=]\s*(?:["'][^"'\s]{8,}["']|[A-Za-z0-9_!@#$%^&*+/=.-]{12,}(?=\s|[,;}#]|$))"#
        ]
        return patterns.contains { content.range(of: $0, options: .regularExpression) != nil }
    }

    /// Only admit coordinates present in the exact transferred text. Build
    /// each relevant file's index once even when many findings refer to it.
    private enum FindingScope {
        case source(Int)
        case coordinates(old: Set<Int>, new: Set<Int>)

        func contains(_ finding: AgentReviewFinding) -> Bool {
            guard finding.line > 0, ["old", "new"].contains(finding.side) else { return false }
            switch self {
            case .source(let count): return finding.side == "new" && finding.line <= count
            case .coordinates(let old, let new): return (finding.side == "old" ? old : new).contains(finding.line)
            }
        }
    }

    private func scope(for file: AgentReviewFile) -> FindingScope {
        switch file.format {
        case .source:
            return .source(file.content.components(separatedBy: "\n").count - (file.content.utf8.last == 10 ? 1 : 0))
        case .unifiedDiff:
            let lines = UnifiedDiff(file.content).lines
            return .coordinates(old: Set(lines.compactMap(\.oldNumber)), new: Set(lines.compactMap(\.newNumber)))
        case .selectedLines:
            var old: Set<Int> = [], new: Set<Int> = []
            for line in file.content.split(separator: "\n") {
                let parts = line.split(separator: "|", maxSplits: 2)
                guard parts.count == 3 else { continue }
                let oldField = parts[0].trimmingCharacters(in: .whitespaces)
                let newField = parts[1].trimmingCharacters(in: .whitespaces)
                if oldField.hasPrefix("old "), let number = Int(oldField.dropFirst(4)) { old.insert(number) }
                if newField.hasPrefix("new "), let number = Int(newField.dropFirst(4)) { new.insert(number) }
            }
            return .coordinates(old: old, new: new)
        }
    }

    public func contains(_ finding: AgentReviewFinding) -> Bool {
        files.first { $0.path == finding.path }.map { scope(for: $0).contains(finding) } ?? false
    }

    func admittedFindings(_ findings: [AgentReviewFinding]) -> [AgentReviewFinding] {
        let paths = Set(findings.map(\.path))
        var scopes: [String: FindingScope] = [:]
        for file in files where paths.contains(file.path) && scopes[file.path] == nil {
            scopes[file.path] = scope(for: file)
        }
        return findings.filter { scopes[$0.path]?.contains($0) == true }
    }

}

public struct AgentReviewMessage: Codable, Equatable, Sendable {
    public let role: String
    public let text: String
    public init(role: String, text: String) { self.role = role; self.text = text }
}

public struct AgentReviewInput: Codable, Equatable, Sendable {
    public let purpose: AgentReviewPurpose
    public let context: AgentReviewContext
    public let question: String
    public let conversation: [AgentReviewMessage]

    public init(purpose: AgentReviewPurpose, context: AgentReviewContext, question: String = "", conversation: [AgentReviewMessage] = []) throws {
        let admitted = Array(conversation.suffix(8)).filter { $0.text.utf8.count <= 12_000 }
        guard question.utf8.count <= 8_000, !AgentReviewContext.containsCredential(question),
              admitted.allSatisfy({ ["user", "assistant"].contains($0.role) && !AgentReviewContext.containsCredential($0.text) }) else { throw AgentReviewFailure.sensitiveInput }
        self.purpose = purpose; self.context = context; self.question = question
        self.conversation = admitted
    }

    /// Codable is public for transport; recheck decoded inputs before sending.
    func validateForTransfer() throws {
        let recomputed = try AgentReviewContext(revision: context.revision, files: context.files, additionalOmitted: context.omittedFileCount)
        let verified = try AgentReviewInput(purpose: purpose, context: recomputed, question: question, conversation: conversation)
        guard verified == self else { throw AgentReviewFailure.sensitiveInput }
    }

}

public struct AgentReviewFinding: Codable, Equatable, Sendable {
    public enum Category: String, CaseIterable, Codable, Sendable {
        case correctness, security, dataIntegrity, performance, testing
    }

    public let path: String
    public let side: String
    public let line: Int
    public let severity: String
    public let message: String
    public let category: Category?

    public init(path: String, side: String, line: Int, severity: String, message: String, category: Category? = nil) {
        self.path = path
        self.side = side
        self.line = line
        self.severity = severity
        self.message = message
        self.category = category
    }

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

    public func constrained(to context: AgentReviewContext) -> AgentReviewOutput {
        AgentReviewOutput(summary: summary, findings: context.admittedFindings(findings), title: title, description: description)
    }
}

public enum AgentReviewFailure: LocalizedError, Equatable, Sendable {
    case staleLocalSnapshot
    case runtimeMissing, untrustedRuntime, unsafeConfiguration, signInRequired, isolatedModeUnavailable, unavailable, timedOut, malformedResponse, noReviewableContent, sensitiveInput
    case usageLimit, rateLimited, serverBusy, modelUnavailable, contextTooLarge, reviewRestricted, interrupted, providerFailure, providerUnauthorized
    public var errorDescription: String? {
        switch self {
        case .staleLocalSnapshot: "The local changes or active workspace changed. Open a fresh review to approve the current text."
        case .runtimeMissing: "Install the supported Codex runtime to connect ChatGPT."
        case .untrustedRuntime: "Gtree could not verify the Codex publisher signature. Install an official signed Codex runtime."
        case .unsafeConfiguration: "Codex did not confirm the supported OpenAI connection settings. Review your local Codex configuration."
        case .signInRequired: "Sign in to the local Codex runtime with your ChatGPT account."
        case .isolatedModeUnavailable: "This Codex runtime cannot start an isolated review. Update Codex to continue."
        case .unavailable: "The local Codex connection failed. Check the runtime and retry."
        case .timedOut: "The agent took too long to respond. Try a smaller review scope."
        case .malformedResponse: "The agent completed the review without a valid structured result."
        case .usageLimit: "ChatGPT reported that the account or session usage limit was reached."
        case .rateLimited: "ChatGPT is rate limiting requests. Wait before trying again."
        case .serverBusy: "The ChatGPT service is temporarily overloaded. Try again later."
        case .modelUnavailable: "The selected review model is unavailable. Choose another model."
        case .contextTooLarge: "The selected review context exceeds the model’s limit. Choose a smaller scope."
        case .reviewRestricted: "The provider declined this review under its policy."
        case .interrupted: "The review was interrupted before the agent finished."
        case .providerFailure: "The ChatGPT provider could not complete the review. Check the connection and retry."
        case .providerUnauthorized: "ChatGPT rejected review authorization. Check your connected ChatGPT account and retry."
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
