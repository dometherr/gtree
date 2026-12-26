import AppKit
import SwiftUI

/// Hands focus to the actual text responder after the reply editor mounts.
struct InlineReplyEditor: NSViewRepresentable {
    let threadID: String
    let drafts: InlineReviewReplyDrafts
    let editable: Bool

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        WorkspaceScrollbars.configure(scroll)

        let editor = ReplyTextView(frame: scroll.contentView.bounds)
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude)
        editor.font = .systemFont(ofSize: 12)
        editor.textColor = NSColor(Theme.text)
        editor.insertionPointColor = NSColor(Theme.accent)
        editor.setAccessibilityLabel("Inline review reply")
        editor.delegate = context.coordinator
        editor.didAttach = { [weak coordinator = context.coordinator] editor in
            coordinator?.requestFocus(for: editor)
        }
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? ReplyTextView else { return }
        context.coordinator.parent = self
        editor.isEditable = editable
        let draft = drafts.bodies[threadID] ?? ""
        if !editor.string.utf8.elementsEqual(draft.utf8) { editor.string = draft }
        context.coordinator.requestFocus(for: editor)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineReplyEditor
        private var scheduledFocus: InlineReviewReplyDrafts.FocusRequest?

        init(parent: InlineReplyEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.drafts.binding(for: parent.threadID).wrappedValue = editor.string
        }

        func requestFocus(for editor: NSTextView) {
            let drafts = parent.drafts
            guard let window = editor.window, let request = drafts.focusRequest(for: parent.threadID),
                  scheduledFocus != request else { return }
            scheduledFocus = request
            // SwiftUI may still be finishing the button-to-editor transition.
            DispatchQueue.main.async { [weak self, weak editor, weak window] in
                guard let self, scheduledFocus == request else { return }
                scheduledFocus = nil
                guard parent.drafts === drafts, parent.threadID == request.threadID,
                      let editor, let window, editor.window === window,
                      drafts.consumeFocus(request), editor.isEditable, window.isKeyWindow,
                      !editor.isHiddenOrHasHiddenAncestor else { return }
                window.makeFirstResponder(editor)
            }
        }
    }

    private final class ReplyTextView: NSTextView {
        var didAttach: ((NSTextView) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { didAttach?(self) }
        }
    }
}
