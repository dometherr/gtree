import AppKit
@testable import GtreeCore
import Testing
@testable import Gtree

@MainActor
struct SourcePreviewTests {
    @Test func sourceStorageContainsOnlyTheExactFileText() {
        let contents = "let emoji = \"🌿\"\n\n\tprint(emoji)\n"
        let lines = contents.components(separatedBy: "\n").enumerated().map {
            DiffLine(id: $0.offset, text: $0.element, oldNumber: nil, newNumber: $0.offset + 1, kind: .context)
        }
        let rendered = NativeDiffEditor.render(lines, source: true, syntax: .swift)
        #expect(rendered.text.string == contents)
        #expect(rendered.ranges.last?.range.length == 0)

        let editor = DiffTextView()
        editor.source = true
        editor.lineRanges = rendered.ranges
        editor.string = rendered.text.string
        editor.setSelectedRange(NSRange(location: 0, length: rendered.text.length))
        #expect(editor.selectedLineIDs() == [0, 1, 2])
        let noTrailingNewline = Array(lines.dropLast())
        #expect(NativeDiffEditor.render(noTrailingNewline, source: true, syntax: .swift).text.string == String(contents.dropLast()))
    }
    @Test func inlineDiscussionFollowsAnchorWithoutBecomingCode() {
        let lines = [
            DiffLine(id: 1, text: "before", oldNumber: 3, newNumber: 3, kind: .context),
            DiffLine(id: 2, text: "after", oldNumber: nil, newNumber: 4, kind: .addition)
        ]
        let thread = HostedDiscussion(
            id: "thread", anchor: HostedLineAnchor(path: "sample.swift", side: .new, line: 3),
            outdated: false, resolved: false, canReply: true,
            comments: [HostedReviewComment(id: "comment", author: "canopy", body: "Check this line.", kind: nil)]
        )
        let rendered = NativeDiffEditor.render(lines, source: false, syntax: nil,
                                               reviewMarkers: [1: 1], showReviewGutter: true,
                                               reviewThreads: [1: [.discussion(thread)]])
        let text = rendered.text.string as NSString
        let comment = text.range(of: "Check this line.")
        #expect(comment.location > NSMaxRange(rendered.ranges[0].range))
        #expect(NSMaxRange(comment) < rendered.ranges[1].range.location)
        #expect(rendered.discussionRanges.count == 1)
        #expect(NSIntersectionRange(rendered.discussionRanges[0], comment) == comment)
        let editor = DiffTextView()
        editor.string = rendered.text.string
        editor.lineRanges = rendered.ranges
        #expect(editor.rows(intersecting: comment).isEmpty)
        #expect(editor.rows(intersecting: NSRange(location: 0, length: text.length)).map(\.line.id) == [1, 2])
    }

    @Test func privateAIAnnotationsAreRenderedBelowCodeAndIdentifiedAsPrivate() {
        let anchor = HostedLineAnchor(path: "sample.swift", side: .new, line: 3)
        let finding = PrivateFinding(finding: AgentReviewFinding(path: anchor.path, side: "new", line: 3, severity: "high", message: "Example finding"), message: "Example finding")
        let lines = [DiffLine(id: 1, text: "before", oldNumber: 3, newNumber: 3, kind: .context),
                     DiffLine(id: 2, text: "after", oldNumber: nil, newNumber: 4, kind: .addition)]
        let items: [InlineReviewItem] = [.finding(finding, anchor), .conversation(anchor, [AgentReviewMessage(role: "assistant", text: "Example response")])]
        let rendered = NativeDiffEditor.render(lines, source: false, syntax: nil, reviewThreads: [1: items])
        #expect(rendered.text.string.contains("Private AI finding"))
        #expect(rendered.text.string.contains("Private AI conversation"))
        #expect(rendered.discussionRanges.count == 2)
        #expect(rendered.discussionRanges.allSatisfy { $0.location >= NSMaxRange(rendered.ranges[0].range) && NSMaxRange($0) <= rendered.ranges[1].range.location })
    }

}
