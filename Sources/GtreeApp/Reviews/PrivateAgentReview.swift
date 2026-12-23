import GtreeCore
import SwiftUI

struct PrivateFinding: Identifiable, Equatable {
    let id = UUID()
    let finding: AgentReviewFinding
    var message: String
    var selected = false
    var publication: Publication = .privateDraft

    enum Publication: Equatable { case privateDraft, published, uncertain }
}

@MainActor
final class PrivateAgentReview: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var running = false
    @Published var summary = ""
    @Published var findings: [PrivateFinding] = []
    @Published var messages: [AgentReviewMessage] = []
    @Published var question = ""
    @Published var notice: String?
    @Published private(set) var failed = false
    private(set) var key = ""
    private let agent: any ReviewAgent
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var drafts: [String: Draft] = [:]
    private var reviewScope: [String] = []
    private var chatScope: [String] = []

    private struct Draft {
        let summary: String
        let findings: [PrivateFinding]
        let messages: [AgentReviewMessage]
        let question: String
        let reviewScope: [String]
        let chatScope: [String]
    }

    init(agent: any ReviewAgent = CodexReviewAgent()) { self.agent = agent }

    func use(_ newKey: String) {
        guard key != newKey else { return }
        cancel()
        if !key.isEmpty { drafts[key] = Draft(summary: summary, findings: findings, messages: messages, question: question, reviewScope: reviewScope, chatScope: chatScope) }
        key = newKey
        let draft = drafts[newKey]
        summary = draft?.summary ?? ""
        findings = draft?.findings ?? []
        messages = draft?.messages ?? []
        question = draft?.question ?? ""
        reviewScope = draft?.reviewScope ?? []
        chatScope = draft?.chatScope ?? []
        notice = nil
    }

    func connect() {
        perform {
            try await self.agent.verifyConnection()
            try Task.checkCancellation()
            self.connected = true
            self.report("Connected to the local ChatGPT account.")
        }
    }

    func run(context: AgentReviewContext, purpose: AgentReviewPurpose, question: String = "") {
        let contextKey = key
        let scope = [context.revision] + context.files.map(\.path)
        var history = purpose == .question && chatScope == scope ? messages : []
        if purpose == .question, reviewScope == scope, !summary.isEmpty {
            let details = findings.map { "\($0.finding.path):\($0.finding.line) \($0.message)" }.joined(separator: "\n")
            history.insert(AgentReviewMessage(role: "assistant", text: String((summary + "\n" + details).prefix(10_000))), at: 0)
        }
        let scopedHistory = history
        perform {
            let input = try AgentReviewInput(purpose: purpose, context: context, question: question, conversation: scopedHistory)
            let response = try await self.agent.respond(to: input)
            try Task.checkCancellation()
            guard self.key == contextKey else { return }
            self.connected = true
            if purpose == .review {
                self.summary = response.summary
                self.reviewScope = scope
                let existing = self.findings
                let refreshed = response.findings.map { finding in
                    existing.first(where: { $0.finding == finding }) ?? PrivateFinding(finding: finding, message: finding.message)
                }
                self.findings = refreshed + existing.filter { item in item.publication != .privateDraft && !refreshed.contains(where: { $0.id == item.id }) }
            } else {
                if self.chatScope != scope { self.messages = []; self.chatScope = scope }
                self.messages += [AgentReviewMessage(role: "user", text: question), AgentReviewMessage(role: "assistant", text: response.summary)]
                if self.question == question { self.question = "" }
                for finding in response.findings where !self.findings.contains(where: { $0.finding == finding }) {
                    self.findings.append(PrivateFinding(finding: finding, message: finding.message))
                }
            }
            self.report("Private response ready.")
        }
    }

    func generateDraft(context: AgentReviewContext, completed: @escaping (AgentReviewOutput) -> Void) {
        perform {
            let input = try AgentReviewInput(purpose: .draft, context: context)
            let output = try await self.agent.respond(to: input)
            try Task.checkCancellation()
            self.connected = true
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
        summary = ""; findings = []; messages = []; question = ""; notice = nil
        reviewScope = []; chatScope = []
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

enum AgentScope: String, CaseIterable { case changedFiles = "Changed files", currentFile = "Current file", repository = "Repository snapshot" }
