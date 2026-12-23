import Foundation
import Testing
@testable import Gtree
@testable import GtreeCore

@MainActor
struct PrivateAgentReviewTests {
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
    func respond(to input: AgentReviewInput) async throws -> AgentReviewOutput {
        AgentReviewOutput(summary: "Example review", findings: [AgentReviewFinding(path: "README.md", side: "new", line: 1, severity: "low", message: "Add an example")], title: nil, description: nil)
    }
}
