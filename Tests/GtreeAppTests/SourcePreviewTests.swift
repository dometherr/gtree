import AppKit
import SwiftUI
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

    @Test func noticeFitsShortTextAndWrapsLongTextWithinTheProposedWidth() {
        let short = NSHostingController(rootView: WorkspaceNoticeContent(
            message: "Reply added", failed: false, dismissLabel: "Dismiss", dismiss: {}))
        let long = NSHostingController(rootView: WorkspaceNoticeContent(
            message: String(repeating: "A longer notice needs room to wrap. ", count: 6),
            failed: false, dismissLabel: "Dismiss", dismiss: {}))
        let shortSize = short.sizeThatFits(in: NSSize(width: 420, height: 300))
        let wideSize = long.sizeThatFits(in: NSSize(width: 420, height: 300))
        let narrowSize = long.sizeThatFits(in: NSSize(width: 180, height: 300))
        #expect(shortSize.width > 0 && shortSize.width < 210)
        #expect(wideSize.width <= 420 && wideSize.width > shortSize.width)
        #expect(narrowSize.width <= 180 && narrowSize.height > shortSize.height)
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

    @Test func unifiedDiscussionMarkerUsesItsVisibleBoundsAndOffersAnAccessibilityAction() throws {
        let lines = [
            DiffLine(id: 1, text: "marked code", oldNumber: nil, newNumber: 3, kind: .addition),
            DiffLine(id: 2, text: "ordinary code", oldNumber: 3, newNumber: 4, kind: .context)
        ]
        let rendered = NativeDiffEditor.render(lines, source: false, syntax: nil,
                                               reviewMarkers: [1: 1], showReviewGutter: true)
        let editor = DiffTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 200))
        editor.textContainerInset = NSSize(width: 12, height: 10)
        editor.lineRanges = rendered.ranges
        editor.gutterWidth = rendered.gutterWidth
        editor.reviewMarkers = [1: 1]
        editor.textStorage?.setAttributedString(rendered.text)
        var activated: [Int] = []
        editor.onReviewMarker = { activated.append($0) }

        let badge = try #require(editor.reviewMarkerFrame(for: rendered.ranges[0]))
        #expect(editor.reviewRow(at: NSPoint(x: badge.midX, y: badge.midY))?.line.id == 1)
        #expect(editor.reviewRow(at: NSPoint(x: badge.minX - 1, y: badge.midY)) == nil)
        #expect(editor.reviewRow(at: NSPoint(x: badge.maxX + 1, y: badge.midY)) == nil)
        let next = try #require(editor.reviewMarkerFrame(for: rendered.ranges[1]))
        #expect(editor.reviewRow(at: NSPoint(x: next.midX, y: next.midY)) == nil)

        editor.selectLines([1])
        let action = try #require(editor.accessibilityCustomActions()?.last)
        #expect(action.name.contains("Show line discussions · Line 3"))
        #expect(action.handler?() == true)
        #expect(activated == [1])
        editor.selectLines([2])
        #expect(action.handler?() == false)
        #expect(editor.accessibilityCustomActions()?.isEmpty != false)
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
        #expect(text.range(of: "Check this line.").location == NSNotFound)
        let gap = rendered.discussionGaps[1]
        #expect(gap?.location == NSMaxRange(rendered.ranges[0].range))
        #expect(gap.map(NSMaxRange) == rendered.ranges[1].range.location)
        let editor = DiffTextView()
        editor.string = rendered.text.string
        editor.lineRanges = rendered.ranges
        if let gap { #expect(editor.rows(intersecting: gap).isEmpty) }
        #expect(editor.rows(intersecting: NSRange(location: 0, length: text.length)).map(\.line.id) == [1, 2])
    }

    @Test func discussionGapFitsWrappedRepliesAndStaysBetweenNativeCodeRows() throws {
        let lines = [
            DiffLine(id: 1, text: String(repeating: "longCode ", count: 150), oldNumber: nil, newNumber: 3, kind: .addition),
            DiffLine(id: 2, text: "next code line", oldNumber: 3, newNumber: 4, kind: .context)
        ]
        let thread = HostedDiscussion(
            id: "thread", anchor: HostedLineAnchor(path: "sample.swift", side: .new, line: 3),
            outdated: false, resolved: false, canReply: true,
            comments: [HostedReviewComment(id: "first", author: "one", body: "First line", kind: nil),
                       HostedReviewComment(id: "reply", author: "two",
                           body: "A second paragraph follows.\n" + String(repeating: "More discussion details. ", count: 30), kind: nil)])
        let items: [InlineReviewItem] = [.discussion(thread)]
        let rendered = NativeDiffEditor.render(lines, source: false, syntax: nil, reviewThreads: [1: items])
        let editor = DiffTextView(frame: NSRect(x: 0, y: 0, width: 1200, height: 600))
        editor.setAccessibilityLabel("Diff text")
        let scroll = NSScrollView()
        scroll.documentView = editor
        let diff = DiffEditorContainer(scroll: scroll, editor: editor)
        diff.frame = editor.frame
        diff.layout()
        let container = try #require(editor.textContainer)
        let manager = try #require(editor.layoutManager)
        let storage = try #require(editor.textStorage)
        container.widthTracksTextView = false
        container.containerSize = NSSize(width: 10000, height: 10000)
        editor.textContainerInset = NSSize(width: 12, height: 10)
        editor.lineRanges = rendered.ranges
        editor.discussionGaps = rendered.discussionGaps
        editor.reviewThreads = [1: items]
        let drafts = InlineReviewReplyDrafts()
        func actions() -> InlineReviewActions {
            InlineReviewActions(presentation: .init(scope: "fixture", acceptsReplies: true, enabled: true, sample: true,
                                                     composing: Set(drafts.bodies.keys)),
                                drafts: drafts, collapse: { _ in }, submit: { _ in }, resolve: { _ in })
        }
        editor.discussionActions = actions()
        storage.setAttributedString(rendered.text)
        func checkGap(width: CGFloat) throws -> NSRect {
            editor.updateDiscussionWidth(viewportWidth: width)
            manager.ensureLayout(for: container)
            let frame = try #require(editor.discussionFrame(for: 1))
            let next = manager.glyphIndexForCharacter(at: rendered.ranges[1].range.location)
            let after = manager.lineFragmentRect(forGlyphAt: next, effectiveRange: nil)
            let first = manager.glyphIndexForCharacter(at: rendered.ranges[0].range.location)
            let before = manager.lineFragmentRect(forGlyphAt: first, effectiveRange: nil)
            #expect(frame.width == width)
            #expect(frame.minY >= before.maxY + editor.textContainerOrigin.y)
            #expect(frame.maxY <= after.minY + editor.textContainerOrigin.y + 1)
            return frame
        }
        let wide = try checkGap(width: 1000)
        let narrow = try checkGap(width: 340)
        #expect(narrow.height > wide.height)
        let hosted = try #require(diff.discussionViewport.subviews.first as? NSHostingView<InlineReviewDiscussion>)
        #expect(diff.discussionViewport.isAccessibilityElement())
        #expect(hosted.superview === diff.discussionViewport)
        #expect(!hosted.isDescendant(of: editor))
        #expect(editor.accessibilityLabel() == "Diff text")
        #expect(diff.discussionViewport.accessibilityRole() == .group)
        let codePoint = diff.discussionViewport.convert(NSPoint(x: 5, y: 1), to: diff)
        #expect(diff.discussionViewport.hitTest(codePoint) == nil)
        var resolvePresentation = actions().presentation
        #expect(!resolvePresentation.canResolve(thread))
        resolvePresentation.supportsResolution = true
        #expect(resolvePresentation.canResolve(thread))
        let resolved = HostedDiscussion(id: thread.id, anchor: thread.anchor, outdated: false,
                                        resolved: true, canReply: true, comments: thread.comments)
        #expect(!resolvePresentation.canResolve(resolved))
        #expect(InlineReviewDiscussion.height(for: items, width: 340, presentation: resolvePresentation) == narrow.height)
        let readOnlyHeight = InlineReviewDiscussion.height(for: items, width: 340, presentation: nil)
        #expect(narrow.height - readOnlyHeight == 37)
        editor.translucentDiscussions = true
        let translucent = try checkGap(width: 340)
        #expect(translucent == narrow)
        #expect(diff.discussionViewport.subviews.first === hosted)
        drafts.begin(thread.id)
        drafts.binding(for: thread.id).wrappedValue = "Pending response"
        editor.discussionActions = actions()
        let composing = try checkGap(width: 340)
        #expect(composing.height > narrow.height)

        let collapsed = NativeDiffEditor.render(lines, source: false, syntax: nil)
        editor.discussionGaps = collapsed.discussionGaps
        storage.setAttributedString(collapsed.text)
        editor.updateDiscussionWidth(viewportWidth: 340)
        #expect(editor.discussionFrame(for: 1) == nil)
        #expect(diff.discussionViewport.subviews.isEmpty)
        #expect(!diff.discussionViewport.isAccessibilityElement())
        #expect(drafts.bodies[thread.id] == "Pending response")
        #expect(drafts.bodies["other"] == nil)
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
        #expect(item.title.contains("Resolved"))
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
        #expect(items[0].title.contains("Private AI finding"))
        #expect(items[1].title.contains("Private AI conversation"))
        #expect(rendered.discussionGaps.count == 1)
        #expect(rendered.discussionGaps[1]?.location == NSMaxRange(rendered.ranges[0].range))
        #expect(rendered.discussionGaps[1].map(NSMaxRange) == rendered.ranges[1].range.location)
        let presentation = InlineReviewActions.Presentation(scope: "fixture", acceptsReplies: true,
                                                            enabled: true, sample: true, composing: [])
        #expect(InlineReviewDiscussion.height(for: items, width: 400, presentation: presentation)
                == InlineReviewDiscussion.height(for: items, width: 400, presentation: nil))
    }

}
