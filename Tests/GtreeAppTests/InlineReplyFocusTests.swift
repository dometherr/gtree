import AppKit
import Testing
@testable import Gtree

@MainActor
struct InlineReplyFocusTests {
    @Test func mountedReplyEditorTakesFocusOnceForEachExplicitReply() async throws {
        let bounds = NSRect(x: 0, y: 0, width: 300, height: 120)
        let window = TestKeyWindow(contentRect: bounds, styleMask: [], backing: .buffered, defer: true)
        let content = NSView(frame: bounds)
        let filter = NSTextView(frame: NSRect(x: 0, y: 60, width: 300, height: 60))
        let reply = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
        content.addSubview(filter)
        window.contentView = content
        try #require(window.makeFirstResponder(filter))

        let drafts = InlineReviewReplyDrafts()
        let coordinator = InlineReplyEditor.Coordinator(
            parent: InlineReplyEditor(threadID: "thread", drafts: drafts, editable: true))
        reply.delegate = coordinator
        drafts.begin("thread")
        coordinator.requestFocus(for: reply)
        #expect(drafts.focusRequest(for: "thread") != nil)
        #expect(window.firstResponder === filter)

        content.addSubview(reply)
        coordinator.requestFocus(for: reply)
        await drainFocusQueue()
        #expect(window.firstResponder === reply)
        #expect(drafts.focusRequest(for: "thread") == nil)
        let activeEditor = try #require(window.firstResponder as? NSTextView)
        activeEditor.insertText("Typed reply", replacementRange: activeEditor.selectedRange())
        #expect(filter.string.isEmpty)
        #expect(drafts.bodies["thread"] == "Typed reply")

        try #require(window.makeFirstResponder(filter))
        drafts.binding(for: "thread").wrappedValue = "Saved draft"
        coordinator.requestFocus(for: reply)
        await drainFocusQueue()
        #expect(window.firstResponder === filter)
        #expect(drafts.bodies["thread"] == "Saved draft")

        drafts.cancel("thread")
        drafts.begin("thread")
        coordinator.requestFocus(for: reply)
        drafts.cancel("thread")
        await drainFocusQueue()
        #expect(window.firstResponder === filter)

        drafts.begin("thread")
        coordinator.requestFocus(for: reply)
        await drainFocusQueue()
        #expect(window.firstResponder === reply)
        #expect(!window.isVisible)
    }

    @Test func aStaleFocusRequestCannotConsumeAReopenedDraftRequest() throws {
        let drafts = InlineReviewReplyDrafts()
        drafts.begin("thread")
        let old = try #require(drafts.focusRequest(for: "thread"))
        drafts.cancel("thread")
        drafts.begin("thread")
        let current = try #require(drafts.focusRequest(for: "thread"))
        #expect(!drafts.consumeFocus(old))
        #expect(drafts.focusRequest(for: "other") == nil)
        drafts.discardFocus(forClosing: [.discussion("other")])
        #expect(drafts.focusRequest(for: "thread") == current)

        drafts.binding(for: "thread").wrappedValue = "Preserved reply"
        drafts.discardFocus(forClosing: [.discussion("thread")])
        #expect(!drafts.consumeFocus(current))
        #expect(drafts.bodies["thread"] == "Preserved reply")
    }

    private func drainFocusQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private final class TestKeyWindow: NSWindow {
        // Test the responder chain without ordering a window onscreen.
        override var isKeyWindow: Bool { true }
    }
}
