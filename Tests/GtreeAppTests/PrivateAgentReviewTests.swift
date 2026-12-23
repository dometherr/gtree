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
        await #expect(throws: AgentReviewFailure.noReviewableContent) {
            try await model.reviewContext(scope: .selectedLines, selectedLineIDs: [])
        }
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
    func verifyConnection() async throws {}
    func listModels() async throws -> [AgentReviewModel] { [] }
    func respond(to input: AgentReviewInput, model: AgentReviewModel?) async throws -> AgentReviewOutput {
        lastInput = input
        return AgentReviewOutput(summary: "Example response", findings: [], title: nil, description: nil)
    }
}
