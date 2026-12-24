import Combine
import CryptoKit
import GtreeCore
import SwiftUI

struct PrivateFinding: Identifiable, Equatable {
    let id = UUID()
    let finding: AgentReviewFinding
    var message: String
    var selected = false
    var publication: Publication = .privateDraft
    var reviewScope: [String] = []

    enum Publication: Equatable { case privateDraft, published, uncertain }
}

@MainActor
final class AgentConnectionStatus: ObservableObject {
    @Published fileprivate(set) var connected = false
    @Published fileprivate(set) var models: [AgentReviewModel] = []
}

@MainActor
final class AgentQuestionDraft: ObservableObject {
    @Published var text = ""
}

@MainActor
final class PrivateAgentReview: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var running = false
    @Published private(set) var models: [AgentReviewModel] = []
    @Published private(set) var loadingModels = false
    @Published private(set) var modelCatalogError: String?
    @Published var summary = ""
    @Published var findings: [PrivateFinding] = []
    @Published var messages: [AgentReviewMessage] = []
    @Published private(set) var lineConversations: [HostedLineAnchor: [AgentReviewMessage]] = [:]
    let questionDraft = AgentQuestionDraft()
    var question: String {
        get { questionDraft.text }
        set { questionDraft.text = newValue }
    }
    @Published var notice: String?
    @Published private(set) var failed = false
    private(set) var key = ""
    private let agent: any ReviewAgent
    private let connection: AgentConnectionStatus?
    private var connectionObservation: AnyCancellable?
    private var modelsObservation: AnyCancellable?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var drafts: [String: Draft] = [:]
    private var reviewScope: [String] = []
    private var chatScope: [String] = []
    private var lineConversationScopes: [HostedLineAnchor: [String]] = [:]

    private struct Draft {
        let summary: String
        let findings: [PrivateFinding]
        let messages: [AgentReviewMessage]
        let lineConversations: [HostedLineAnchor: [AgentReviewMessage]]
        let question: String
        let reviewScope: [String]
        let chatScope: [String]
        let lineConversationScopes: [HostedLineAnchor: [String]]
    }

    init(agent: any ReviewAgent = CodexReviewAgent(), connection: AgentConnectionStatus? = nil) {
        self.agent = agent
        self.connection = connection
        connectionObservation = connection?.$connected.sink { [weak self] connected in self?.connected = connected }
        modelsObservation = connection?.$models.sink { [weak self] models in self?.models = models }
    }

    private func markConnected(_ value: Bool) {
        connected = value
        connection?.connected = value
    }

    func use(_ newKey: String) {
        guard key != newKey else { return }
        cancel()
        if !key.isEmpty { drafts[key] = Draft(summary: summary, findings: findings, messages: messages, lineConversations: lineConversations, question: question, reviewScope: reviewScope, chatScope: chatScope, lineConversationScopes: lineConversationScopes) }
        key = newKey
        let draft = drafts[newKey]
        summary = draft?.summary ?? ""
        findings = draft?.findings ?? []
        messages = draft?.messages ?? []
        lineConversations = draft?.lineConversations ?? [:]
        question = draft?.question ?? ""
        reviewScope = draft?.reviewScope ?? []
        chatScope = draft?.chatScope ?? []
        lineConversationScopes = draft?.lineConversationScopes ?? [:]
        notice = nil
    }

    func connect() {
        guard !running else { return }
        markConnected(false)
        models = []; connection?.models = []
        perform {
            try await self.agent.verifyConnection()
            try Task.checkCancellation()
            self.markConnected(true)
            self.report("Connected to the local ChatGPT account.")
        }
    }

    func loadModels() {
        guard connected, !loadingModels, models.isEmpty else { return }
        loadingModels = true; modelCatalogError = nil
        Task {
            defer { loadingModels = false }
            do {
                let available = try await agent.listModels()
                guard connected else { return }
                models = available; connection?.models = available
                if available.isEmpty { modelCatalogError = "No review models available. Check your Codex account." }
            } catch { modelCatalogError = "Unable to load review models. Retry the connection." }
        }
    }

    private func contextScope(_ context: AgentReviewContext) -> [String] {
        [context.revision] + context.files.map { file in
            let supplemental = file.headSource.map { String(describing: SHA256.hash(data: Data($0.utf8))) } ?? "none"
            return "\(file.path)|\(file.format.rawValue)|\(SHA256.hash(data: Data(file.content.utf8)))|\(supplemental)"
        }
    }

    /// Freeze the precise transfer before presenting consent, including the
    /// history from the exact same admitted file and line scope.
    func prepareInput(context: AgentReviewContext, purpose: AgentReviewPurpose, question: String = "", lineAnchor: HostedLineAnchor? = nil) throws -> AgentReviewInput {
        let scope = contextScope(context)
        let anchor = purpose == .question ? lineAnchor : nil
        var history: [AgentReviewMessage] = []
        if purpose == .question {
            if let anchor, lineConversationScopes[anchor] == scope {
                history = lineConversations[anchor] ?? []
            } else if anchor == nil, chatScope == scope {
                history = messages
            }
        }
        if let anchor {
            let matching = findings.filter { item in
                item.reviewScope == scope && item.finding.path == anchor.path && item.finding.side == anchor.side.rawValue && item.finding.line == anchor.line
            }.map { $0.finding.message }.joined(separator: "\n")
            if !matching.isEmpty { history.insert(AgentReviewMessage(role: "assistant", text: String(matching.prefix(10_000))), at: 0) }
        }
        if purpose == .question, reviewScope == scope, !summary.isEmpty {
            history.insert(AgentReviewMessage(role: "assistant", text: String(summary.prefix(10_000))), at: 0)
        }
        return try AgentReviewInput(purpose: purpose, context: context, question: question, conversation: history)
    }

    func run(context: AgentReviewContext, purpose: AgentReviewPurpose, question: String = "", model: AgentReviewModel? = nil, lineAnchor: HostedLineAnchor? = nil) {
        do {
            let input = try prepareInput(context: context, purpose: purpose, question: question, lineAnchor: lineAnchor)
            run(input: input, model: model, lineAnchor: lineAnchor)
        } catch { report(error.localizedDescription, failed: true) }
    }

    func run(input: AgentReviewInput, model: AgentReviewModel? = nil, lineAnchor: HostedLineAnchor? = nil) {
        let contextKey = key
        let scope = contextScope(input.context)
        let purpose = input.purpose
        let question = input.question
        let anchor = purpose == .question ? lineAnchor : nil
        perform {
            let response = try await self.agent.respond(to: input, model: model)
            try Task.checkCancellation()
            guard self.key == contextKey else { return }
            self.markConnected(true)
            if purpose == .review {
                self.summary = response.summary
                self.reviewScope = scope
                let existing = self.findings
                var refreshed: [PrivateFinding] = []
                for finding in response.findings where !refreshed.contains(where: { $0.finding == finding }) {
                    var item = existing.first(where: { $0.finding == finding }) ?? PrivateFinding(finding: finding, message: finding.message)
                    item.reviewScope = scope
                    refreshed.append(item)
                }
                self.findings = refreshed + existing.filter { item in item.publication != .privateDraft && !refreshed.contains(where: { $0.id == item.id }) }
            } else {
                let exchange = [AgentReviewMessage(role: "user", text: question), AgentReviewMessage(role: "assistant", text: response.summary)]
                if let anchor {
                    if self.lineConversationScopes[anchor] != scope {
                        self.lineConversations[anchor] = []
                        self.lineConversationScopes[anchor] = scope
                    }
                    self.lineConversations[anchor, default: []] += exchange
                } else {
                    if self.chatScope != scope { self.messages = []; self.chatScope = scope }
                    self.messages += exchange
                }
                if self.question == question { self.question = "" }
                for finding in response.findings where !self.findings.contains(where: { $0.finding == finding }) {
                    self.findings.append(PrivateFinding(finding: finding, message: finding.message, reviewScope: scope))
                }
            }
            self.report("Private response ready.")
        }
    }

    func generateDraft(input: AgentReviewInput, completed: @escaping (AgentReviewOutput) -> Void) {
        guard input.purpose == .draft else { return }
        perform {
            let output = try await self.agent.respond(to: input)
            try Task.checkCancellation()
            self.markConnected(true)
            guard output.title != nil, output.description != nil else { throw AgentReviewFailure.malformedResponse }
            completed(output)
            self.report("Draft generated. Review and edit it before creating your request.")
        }
    }

    func mark(_ id: UUID, publication: PrivateFinding.Publication, expectedKey: String) {
        guard key == expectedKey, let index = findings.firstIndex(where: { $0.id == id }) else { return }
        findings[index].publication = publication
        findings[index].selected = false
    }

    func clear() {
        cancel()
        summary = ""; findings = []; messages = []; lineConversations = [:]; question = ""; notice = nil
        reviewScope = []; chatScope = []; lineConversationScopes = [:]
        drafts.removeValue(forKey: key)
    }

    func removeDrafts(for accountID: String) {
        let prefix = accountID + "|"
        if key.hasPrefix(prefix) { clear(); key = "" }
        drafts = drafts.filter { !$0.key.hasPrefix(prefix) }
    }

    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        running = false
    }

    private func perform(_ operation: @escaping () async throws -> Void) {
        guard !running else { return }
        let token = UUID()
        generation = token
        running = true
        notice = nil
        task = Task {
            defer { if generation == token { running = false; task = nil } }
            do { try Task.checkCancellation(); try await operation() }
            catch { if generation == token, !Task.isCancelled { report(error.localizedDescription, failed: true) } }
        }
    }

    private func report(_ message: String, failed: Bool = false) { notice = message; self.failed = failed }
}

enum AgentScope: String, CaseIterable { case changedFiles = "Changed files", currentFile = "Current file", selectedLines = "Selected lines", repository = "Repository snapshot" }
