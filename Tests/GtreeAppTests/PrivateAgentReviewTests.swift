import Combine
import Foundation
import Testing
@testable import Gtree
@testable import GtreeCore

@MainActor
struct PrivateAgentReviewTests {
    @Test func sharesVerifiedConnectionWithoutSharingPrivateReviewData() async throws {
        let connection = AgentConnectionStatus()
        let settings = PrivateAgentReview(agent: FixtureReviewAgent(), connection: connection)
        let session = PrivateAgentReview(agent: FixtureReviewAgent(), connection: connection)
        settings.connect()
        for _ in 0..<100 where settings.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(settings.connected && session.connected)
        settings.question = "Private draft"
        #expect(session.question.isEmpty)
        let laterSession = PrivateAgentReview(agent: FixtureReviewAgent(), connection: connection)
        #expect(laterSession.connected)
        #expect(laterSession.question.isEmpty)
    }

    @Test func typingQuestionDoesNotInvalidateReviewResultsAndDraftsRestore() {
        let review = PrivateAgentReview(agent: FixtureReviewAgent())
        review.use("sample|request|head")
        var reviewChanges = 0
        var composerChanges = 0
        let reviewObservation = review.objectWillChange.sink { reviewChanges += 1 }
        let composerObservation = review.questionDraft.objectWillChange.sink { composerChanges += 1 }
        for letter in "Review the boundary" { review.question.append(letter) }
        #expect(reviewChanges == 0)
        #expect(composerChanges == "Review the boundary".count)
        review.use("sample|other|head")
        #expect(review.question.isEmpty)
        review.use("sample|request|head")
        #expect(review.question == "Review the boundary")
        withExtendedLifetime((reviewObservation, composerObservation)) {}
    }

    @Test func selectedLineContextContainsOnlySelectedText() async throws {
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        model.startSample()
        for _ in 0..<100 where model.loading { try await Task.sleep(for: .milliseconds(10)) }
        let file = try #require(model.selectedFile)
        let line = try #require(file.lines.first { $0.kind == .addition })
        let context = try await model.reviewContext(scope: .selectedLines, selectedLineIDs: [line.id])
        #expect(context.files.count == 1)
        #expect(context.files.first?.content.contains(line.clipboardText) == true)
        #expect(context.files.first?.content.split(separator: "\n").count == 1)
        #expect(context.files.first?.headSource == nil)
        await #expect(throws: AgentReviewFailure.noReviewableContent) {
            try await model.reviewContext(scope: .selectedLines, selectedLineIDs: [])
        }
    }

    @Test func onlyOpenRequestsCanPrepareAIReviewContext() async throws {
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        #expect(!model.canRunAIReview)
        await #expect(throws: AgentReviewFailure.noReviewableContent) { try await model.reviewContext(scope: .changedFiles) }
        model.startSample()
        for _ in 0..<100 where model.loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.canRunAIReview)
        #expect(model.agentReview.key == model.privateReviewKey)
        try await model.validateAIReview(expectedKey: model.privateReviewKey)
        let context = try await model.reviewContext(scope: .changedFiles)
        #expect(!context.files.isEmpty)
        #expect(context.files.allSatisfy { $0.headSource != nil })
        #expect(context.files.first?.headSource?.contains("Navigation refreshes") == true)
        model.merge(.squash) { _ in }
        for _ in 0..<100 where model.writing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.request?.state == .merged)
        #expect(!model.canRunAIReview)
        await #expect(throws: HostedReviewFailure.staleRevision) { try await model.validateAIReview(expectedKey: model.privateReviewKey) }
        await #expect(throws: AgentReviewFailure.noReviewableContent) { try await model.reviewContext(scope: .changedFiles) }
        model.chooseState(.closed)
        for _ in 0..<100 where model.loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.agentReview.key.isEmpty)
        #expect(!model.canRunAIReview)
    }

    @Test func explicitApprovalIsRestrictedToTheReviewedOpenRequest() async throws {
        let model = HostedReviewModel(directory: FileManager.default.temporaryDirectory, git: GitService(), service: HostingAccountService())
        #expect(!model.canApprove)
        model.startSample()
        for _ in 0..<100 where model.loading { try await Task.sleep(for: .milliseconds(10)) }
        let reviewed = try #require(model.request)
        #expect(model.canApprove)
        model.approve(expected: reviewed)
        for _ in 0..<100 where model.writing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.discussions.contains { $0.comments.contains { $0.kind == "approve" } })
        model.merge(.squash) { _ in }
        for _ in 0..<100 where model.writing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!model.canApprove)
        let discussions = model.discussions
        model.approve(expected: reviewed)
        #expect(model.failed)
        #expect(model.discussions == discussions)
    }

    @Test func privateLineConversationsStayScopedAcrossRequestSwitches() async throws {
        let agent = RecordingAgent()
        let review = PrivateAgentReview(agent: agent)
        let first = HostedLineAnchor(path: "README.md", side: .new, line: 1)
        let second = HostedLineAnchor(path: "README.md", side: .new, line: 2)
        let context = try AgentReviewContext(revision: "head", files: [AgentReviewFile(path: "README.md", content: "selected line")])
        review.use("sample|request|head")
        review.run(context: context, purpose: .question, question: "First question", lineAnchor: first)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(review.lineConversations[first]?.count == 2)
        review.run(context: context, purpose: .question, question: "Second question", lineAnchor: second)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await agent.lastInput?.conversation.isEmpty == true)
        #expect(review.lineConversations[second]?.count == 2)
        review.use("sample|other|head")
        #expect(review.lineConversations.isEmpty)
        review.use("sample|request|head")
        #expect(review.lineConversations[first]?.count == 2)
        review.run(context: context, purpose: .question, question: "Follow up", lineAnchor: first)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await agent.lastInput?.conversation.first?.text == "First question")
        #expect(review.lineConversations[first]?.count == 4)
        #expect(review.lineConversations[second]?.count == 2)
    }

    @Test func sameAnchorWithNarrowerContextDoesNotResendBroaderHistoryOrFinding() async throws {
        let agent = RecordingAgent(finding: AgentReviewFinding(path: "README.md", side: "new", line: 1, severity: "low", message: "Broader context finding"))
        let review = PrivateAgentReview(agent: agent)
        let anchor = HostedLineAnchor(path: "README.md", side: .new, line: 1)
        let broad = try AgentReviewContext(revision: "head", files: [AgentReviewFile(path: "README.md", content: "first line\nsecond line")])
        let narrow = try AgentReviewContext(revision: "head", files: [AgentReviewFile(path: "README.md", content: "first line")])
        review.use("sample|request|head")
        review.run(context: broad, purpose: .review)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        review.run(context: broad, purpose: .question, question: "Broader question", lineAnchor: anchor)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await agent.lastInput?.conversation.contains(where: { $0.text == "Broader context finding" }) == true)
        review.use("sample|other|head")
        review.use("sample|request|head")
        review.run(context: narrow, purpose: .question, question: "Narrow question", lineAnchor: anchor)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await agent.lastInput?.conversation.isEmpty == true)
        #expect(review.lineConversations[anchor]?.map(\.text) == ["Narrow question", "Example response"])
        review.run(context: narrow, purpose: .question, question: "Follow up", lineAnchor: anchor)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await agent.lastInput?.conversation.first?.text == "Narrow question")
    }

    @Test func changingSupplementalFileContextDoesNotReuseEarlierConversation() async throws {
        let agent = RecordingAgent()
        let review = PrivateAgentReview(agent: agent)
        let patch = "@@ -1 +1 @@\n-old\n+new"
        let first = try AgentReviewContext(revision: "head", files: [
            AgentReviewFile(path: "README.md", content: patch, format: .unifiedDiff, headSource: "new\nfirst context")
        ])
        let second = try AgentReviewContext(revision: "head", files: [
            AgentReviewFile(path: "README.md", content: patch, format: .unifiedDiff, headSource: "new\nsecond context")
        ])
        review.use("sample|request|head")
        review.run(context: first, purpose: .question, question: "First question")
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        let next = try review.prepareInput(context: second, purpose: .question, question: "Next question")
        #expect(next.conversation.isEmpty)
        #expect(next.context.files.first?.headSource == "new\nsecond context")
    }

    @Test func confirmedTransferKeepsTheExactPreparedConversation() async throws {
        let agent = RecordingAgent()
        let review = PrivateAgentReview(agent: agent)
        let context = try AgentReviewContext(revision: "head", files: [AgentReviewFile(path: "README.md", content: "first line")])
        review.use("sample|request|head")
        review.run(context: context, purpose: .question, question: "Initial question")
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        let approved = try review.prepareInput(context: context, purpose: .question, question: "Approved question")
        #expect(approved.conversation.map(\.text) == ["Initial question", "Example response"])
        review.messages.append(AgentReviewMessage(role: "user", text: "Later local note"))
        review.run(input: approved)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await agent.lastInput == approved)
    }

    @Test func changedLineSelectionDoesNotReusePreviousConversation() async throws {
        let agent = RecordingAgent()
        let review = PrivateAgentReview(agent: agent)
        review.use("sample|request|head")
        let first = try AgentReviewContext(revision: "head", files: [AgentReviewFile(path: "README.md", content: "first line")])
        let second = try AgentReviewContext(revision: "head", files: [AgentReviewFile(path: "README.md", content: "second line")])
        review.run(context: first, purpose: .question, question: "First question")
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        review.run(context: second, purpose: .question, question: "Second question")
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        let last = await agent.lastInput
        #expect(last?.conversation.isEmpty == true)
        #expect(last?.context == second)
    }

    @Test func keepsFindingsPrivateAndScopedToTheReviewedRevision() async throws {
        let review = PrivateAgentReview(agent: FixtureReviewAgent())
        review.use("github:8|canopy|1|old-head")
        let context = try AgentReviewContext(revision: "old-head", files: [AgentReviewFile(path: "README.md", content: "+example")])
        review.run(context: context, purpose: .review)
        for _ in 0..<100 where review.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(review.findings.count == 1)
        #expect(review.findings.first?.selected == false)
        let id = try #require(review.findings.first?.id)
        review.findings[0].selected = true
        review.mark(id, publication: .published, expectedKey: "wrong-key")
        #expect(review.findings[0].publication == .privateDraft)
        review.use("github:8|canopy|1|new-head")
        #expect(review.findings.isEmpty)
        review.use("github:8|canopy|1|old-head")
        #expect(review.findings.first?.selected == true)
        review.mark(id, publication: .published, expectedKey: review.key)
        #expect(review.findings[0].publication == .published && !review.findings[0].selected)
        review.removeDrafts(for: "github:8")
        review.use("github:8|canopy|1|old-head")
        #expect(review.findings.isEmpty)
    }
}

private struct FixtureReviewAgent: ReviewAgent {
    func verifyConnection() async throws {}
    func listModels() async throws -> [AgentReviewModel] { [] }
    func respond(to input: AgentReviewInput, model: AgentReviewModel?) async throws -> AgentReviewOutput {
        AgentReviewOutput(summary: "Example review", findings: [AgentReviewFinding(path: "README.md", side: "new", line: 1, severity: "low", message: "Add an example")], title: nil, description: nil)
    }
}

private actor RecordingAgent: ReviewAgent {
    var lastInput: AgentReviewInput?
    let finding: AgentReviewFinding?
    init(finding: AgentReviewFinding? = nil) { self.finding = finding }
    func verifyConnection() async throws {}
    func listModels() async throws -> [AgentReviewModel] { [] }
    func respond(to input: AgentReviewInput, model: AgentReviewModel?) async throws -> AgentReviewOutput {
        lastInput = input
        return AgentReviewOutput(summary: "Example response", findings: finding.map { [$0] } ?? [], title: nil, description: nil)
    }
}
