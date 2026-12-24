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
    @Test func reviewViewportDefersWrappedTextReflowUntilWidthSettles() async throws {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let editor = DiffTextView(frame: scroll.bounds)
        scroll.documentView = editor
        let container = DiffEditorContainer(scroll: scroll, editor: editor)
        let textContainer = try #require(editor.textContainer)
        textContainer.widthTracksTextView = false
        editor.autoresizingMask = []
        container.deferReviewReflow = true
        container.reviewWrap = true
        container.frame.size = NSSize(width: 500, height: 400)
        container.layout()
        let original = textContainer.containerSize.width
        container.frame.size.width = 380
        container.layout()
        #expect(textContainer.containerSize.width == original)
        try await Task.sleep(for: .milliseconds(120))
        #expect(textContainer.containerSize.width < original)
        #expect(textContainer.containerSize.width == max(80, scroll.contentSize.width - 2 * editor.textContainerInset.width))
    }

    @Test func lineMarkerDistinguishesOpenResolvedAndPrivateNotes() {
        let anchor = HostedLineAnchor(path: "sample.swift", side: .new, line: 3)
        func thread(_ resolved: Bool) -> InlineReviewItem {
            .discussion(HostedDiscussion(id: "thread", anchor: anchor, outdated: false,
                                        resolved: resolved, canReply: true, comments: []))
        }
        let note = InlineReviewItem.conversation(anchor, [])
        #expect(ReviewLineMarker(items: [thread(false)]).symbol == "bubble.left.fill")
        #expect(ReviewLineMarker(items: [thread(true)]).symbol == "checkmark.circle.fill")
        #expect(ReviewLineMarker(items: [note]).symbol == "sparkles")
        let mixed = ReviewLineMarker(items: [thread(false), note])
        #expect(mixed.count == 2)
        #expect(mixed.status == .open)
        #expect(ReviewLineMarker(items: [thread(true), note]).status == .privateNote)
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

    @Test func expandedDiscussionShowsEveryCommentAndWrapsIndependentlyOfCode() throws {
        let lines = [DiffLine(id: 1, text: String(repeating: "longCode ", count: 150), oldNumber: nil, newNumber: 3, kind: .addition)]
        let body = String(repeating: "A long discussion with all its details. ", count: 30) + "Final sentence."
        let thread = HostedDiscussion(
            id: "thread", anchor: HostedLineAnchor(path: "sample.swift", side: .new, line: 3),
            outdated: false, resolved: false, canReply: true,
            comments: [HostedReviewComment(id: "first", author: "one", body: body, kind: nil),
                       HostedReviewComment(id: "middle", author: "two", body: "Middle reply", kind: nil),
                       HostedReviewComment(id: "last", author: "three", body: "Last reply", kind: nil)])
        let item = InlineReviewItem.discussion(thread)
        let rendered = NativeDiffEditor.render(lines, source: false, syntax: nil, reviewThreads: [1: [item]])
        #expect(rendered.text.string.contains("Final sentence."))
        #expect(rendered.text.string.contains("Middle reply"))
        #expect(rendered.text.string.contains("Last reply"))
        #expect(!NativeDiffEditor.render(lines, source: false, syntax: nil).text.string.contains("Middle reply"))
        let editor = DiffTextView(frame: NSRect(x: 0, y: 0, width: 1200, height: 600))
        let container = try #require(editor.textContainer)
        let manager = try #require(editor.layoutManager)
        let storage = try #require(editor.textStorage)
        container.widthTracksTextView = false
        container.containerSize = NSSize(width: 10000, height: 10000)
        editor.textContainerInset = NSSize(width: 12, height: 10)
        editor.discussionRanges = rendered.discussionRanges
        storage.setAttributedString(rendered.text)
        let range = try #require(rendered.discussionRanges.first)
        editor.updateDiscussionWidth(viewportWidth: 1000)
        manager.ensureLayout(for: container)
        let glyphRange = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        func usedBounds() -> NSRect {
            var bounds = NSRect.null
            manager.enumerateLineFragments(forGlyphRange: glyphRange) { _, used, _, _, _ in
                bounds = bounds.union(used)
            }
            return bounds
        }
        let wide = usedBounds()
        #expect(wide.width <= InlineReviewDiscussion.maximumWidth)
        editor.updateDiscussionWidth(viewportWidth: 340)
        manager.ensureLayout(for: container)
        let narrow = usedBounds()
        #expect(narrow.maxX < 340)
        #expect(narrow.height > wide.height)
        #expect(InlineReviewDiscussion.height(for: [item], availableWidth: 280) > InlineReviewDiscussion.height(for: [item], availableWidth: 900))
    }

    @Test func discussionPresentationHidesOnlyEmptyCommentedActivityAndMarksResolvedThreads() throws {
        let anchor = HostedLineAnchor(path: "sample.swift", side: .new, line: 3)
        func discussion(_ kind: String?, body: String, anchor: HostedLineAnchor? = nil,
                        resolved: Bool? = nil, canReply: Bool = false) -> HostedDiscussion {
            HostedDiscussion(id: "thread", anchor: anchor, outdated: false, resolved: resolved, canReply: canReply,
                             comments: [HostedReviewComment(id: "comment", author: "canopy", body: body, kind: kind)])
        }
        #expect(discussion("COMMENTED", body: " \n").isEmptyCommentActivity)
        #expect(!discussion("COMMENTED", body: "Actual review summary").isEmptyCommentActivity)
        #expect(!discussion("APPROVED", body: "").isEmptyCommentActivity)
        #expect(!discussion("CHANGES_REQUESTED", body: "").isEmptyCommentActivity)
        #expect(!discussion("COMMENTED", body: "", canReply: true).isEmptyCommentActivity)
        let resolved = discussion(nil, body: "Fixed", anchor: anchor, resolved: true, canReply: true)
        #expect(!resolved.isEmptyCommentActivity)
        let item = InlineReviewItem.discussion(resolved)
        #expect(item.isResolved)
        let lines = [DiffLine(id: 1, text: "before", oldNumber: 3, newNumber: 3, kind: .context)]
        let rendered = NativeDiffEditor.render(lines, source: false, syntax: nil, reviewThreads: [1: [item]])
        #expect(rendered.text.string.contains("✓ Discussion"))
        #expect(rendered.text.string.contains("Resolved"))
    }

    @Test func privateInlineFindingIgnoresPublicationSelectionChanges() {
        let finding = AgentReviewFinding(path: "Sample.swift", side: "new", line: 1, severity: "low", message: "Example")
        var item = PrivateFinding(finding: finding, message: finding.message)
        let before = InlineReviewItem.Finding(item)
        item.selected = true
        #expect(InlineReviewItem.Finding(item) == before)
        item.message = "Edited example"
        #expect(InlineReviewItem.Finding(item) != before)
    }

    @Test func privateAIAnnotationsAreRenderedBelowCodeAndIdentifiedAsPrivate() {
        let anchor = HostedLineAnchor(path: "sample.swift", side: .new, line: 3)
        let finding = PrivateFinding(finding: AgentReviewFinding(path: anchor.path, side: "new", line: 3, severity: "high", message: "Example finding"), message: "Example finding")
        let lines = [DiffLine(id: 1, text: "before", oldNumber: 3, newNumber: 3, kind: .context),
                     DiffLine(id: 2, text: "after", oldNumber: nil, newNumber: 4, kind: .addition)]
        let items: [InlineReviewItem] = [.finding(InlineReviewItem.Finding(finding), anchor), .conversation(anchor, [AgentReviewMessage(role: "assistant", text: "Example response")])]
        let rendered = NativeDiffEditor.render(lines, source: false, syntax: nil, reviewThreads: [1: items])
        #expect(rendered.text.string.contains("Private AI finding"))
        #expect(rendered.text.string.contains("Private AI conversation"))
        #expect(rendered.discussionRanges.count == 2)
        #expect(rendered.discussionRanges.allSatisfy { $0.location >= NSMaxRange(rendered.ranges[0].range) && NSMaxRange($0) <= rendered.ranges[1].range.location })
    }

}
