import Testing
@testable import GtreeCore

struct SampleReviewTests {
    @Test func sampleReviewSupportsReversibleDiscussionAndMergeDecisions() async throws {
        let sample = SampleReviewProvider()
        let request = try await sample.detail(1)
        let files = try await sample.files(request)
        #expect(files.count == 2 && files.allSatisfy { $0.patch.map { UnifiedDiff($0).hasCompleteHunks } == true })
        let discussion = try #require(await sample.discussions(request).first)
        try await sample.resolve(request, discussion: discussion, resolved: true)
        #expect(await sample.discussions(request).first?.resolved == true)
        try await sample.resolve(request, discussion: discussion, resolved: false)
        await sample.review(request, decision: .requestChanges, body: "Please add a test")
        #expect(try await sample.detail(1).mergeable == false)
        await #expect(throws: HostedReviewFailure.blockedMerge) { try await sample.merge(request, method: .squash) }
        await sample.review(request, decision: .approve, body: "Looks good")
        try await sample.merge(request, method: .squash)
        #expect(await sample.list(state: .merged, page: 1).requests.count == 1)
    }
}
