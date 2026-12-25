import AppKit
import GtreeCore
import SwiftUI

/// Edits plain text in the same TextKit container as the source viewer. Syntax
/// and comparison colors are temporary layout attributes, outside undo and copy.
struct ConflictResultEditor: NSViewRepresentable {
    @Binding var text: String
    let path: String
    let matches: ConflictLineMatches
    let editable: Bool
    let markerSize: Int
    let jump: ConflictRegionJump?
    let regionUpdate: ([NSRange]) -> Void
    let caretUpdate: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> DiffEditorContainer {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        WorkspaceScrollbars.configure(scroll)
        let editor = DiffTextView()
        editor.source = true
        editor.drawsBackground = false
        editor.isRichText = false
        editor.isEditable = editable
        editor.isSelectable = true
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainerInset = NSSize(width: 12, height: 10)
        editor.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        editor.textColor = NSColor(Theme.text)
        editor.insertionPointColor = NSColor(Theme.accent)
        editor.selectedTextAttributes = [.backgroundColor: NSColor(Theme.accent).withAlphaComponent(0.35),
                                         .foregroundColor: NSColor(Theme.text)]
        editor.defaultParagraphStyle = sourceParagraphStyle
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.string = text
        editor.setAccessibilityLabel("Resolved file text")
        scroll.documentView = editor
        let view = DiffEditorContainer(scroll: scroll, editor: editor)
        context.coordinator.container = view
        editor.delegate = context.coordinator
        context.coordinator.refresh(editor)
        return view
    }

    func updateNSView(_ view: DiffEditorContainer, context: Context) {
        guard let editor = view.scroll.documentView as? DiffTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        if !editor.string.utf8.elementsEqual(text.utf8) {
            coordinator.replacing = true
            if editor.isEditable {
                editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            } else {
                editor.string = text
            }
            coordinator.replacing = false
            coordinator.refresh(editor)
        }
        editor.isEditable = editable
        if let jump, jump.id != coordinator.appliedJump, jump.location <= editor.string.utf16.count {
            coordinator.appliedJump = jump.id
            let selection = NSRange(location: jump.location, length: 0)
            editor.setSelectedRange(selection)
            editor.scrollRangeToVisible(selection)
        }
    }

    static func dismantleNSView(_ view: DiffEditorContainer, coordinator: Coordinator) {
        coordinator.paint?.cancel()
    }

    private var sourceParagraphStyle: NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: 28)]
        paragraph.defaultTabInterval = 28
        return paragraph
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ConflictResultEditor
        weak var container: DiffEditorContainer?
        var replacing = false
        var paint: Task<Void, Never>?
        var appliedJump: UUID?

        init(parent: ConflictResultEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !replacing, let editor = notification.object as? DiffTextView else { return }
            parent.text = editor.string
            refresh(editor)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let editor = notification.object as? DiffTextView else { return }
            Task { @MainActor [weak self, weak editor] in
                guard let self, let editor else { return }
                parent.caretUpdate(editor.selectedRange().location)
            }
        }

        func refresh(_ editor: DiffTextView) {
            paint?.cancel()
            let text = editor.string
            let length = text.utf16.count
            let whole = NSRange(location: 0, length: length)
            editor.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
            editor.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
            let path = parent.path
            let matches = parent.matches
            let markerSize = parent.markerSize
            paint = Task { @MainActor [weak self, weak editor] in
                do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
                let style = await Task.detached(priority: .userInitiated) {
                    let rows = Self.rows(in: text)
                    let tokens = text.utf8.count <= 2_000_000 ? SourceSyntax(path: path)?.tokens(in: text) ?? [] : []
                    return (rows, tokens, matches.inResult(text), ConflictRegions.ranges(in: text, markerSize: markerSize))
                }.value
                guard !Task.isCancelled, let self, let editor, editor.string.utf8.elementsEqual(text.utf8) else { return }
                editor.lineRanges = style.0
                parent.regionUpdate(style.3)
                let digits = max(3, String(style.0.count).count)
                let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                container?.setGutterWidth(CGFloat(digits + 2) * font.maximumAdvancement.width + 12)
                container?.gutter.needsDisplay = true
                for token in style.1 {
                    editor.layoutManager?.addTemporaryAttribute(.foregroundColor, value: SyntaxPalette.color(token.kind),
                                                                forCharacterRange: token.range)
                }
                for (line, match) in style.2 {
                    guard style.0.indices.contains(line), style.0[line].range.length > 0 else { continue }
                    editor.layoutManager?.addTemporaryAttribute(.backgroundColor, value: match.background,
                                                                forCharacterRange: style.0[line].range)
                }
            }
        }

        nonisolated static func rows(in text: String) -> [NativeDiffEditor.RenderedLine] {
            let lines = text.components(separatedBy: "\n")
            var offset = 0
            return lines.enumerated().map { index, line in
                let length = line.utf16.count + (index + 1 < lines.count ? 1 : 0)
                let range = NSRange(location: offset, length: length)
                offset += length
                return NativeDiffEditor.RenderedLine(
                    line: DiffLine(id: index, text: line, oldNumber: nil, newNumber: index + 1, kind: .context),
                    range: range
                )
            }
        }
    }
}
