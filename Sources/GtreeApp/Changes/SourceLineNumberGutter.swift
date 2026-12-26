import AppKit
import SwiftUI

/// The gutter has its own view outside the scrolling text storage. It stays
/// fixed horizontally and follows the visible source lines vertically.
final class DiffEditorContainer: NSView {
    let scroll: NSScrollView
    let gutter: SourceLineNumberGutter
    let discussionViewport: DiscussionViewport
    private var gutterWidth: CGFloat = 0
    private var pendingReflow: DispatchWorkItem?
    private var lastViewportWidth: CGFloat = 0
    var deferReviewReflow = false
    var reviewWrap = false

    init(scroll: NSScrollView, editor: DiffTextView) {
        self.scroll = scroll
        discussionViewport = DiscussionViewport(scroll: scroll)
        gutter = SourceLineNumberGutter(editor: editor, clip: scroll.contentView)
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(scroll)
        addSubview(gutter)
        addSubview(discussionViewport)
        editor.discussionViewport = discussionViewport
        gutter.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func setGutterWidth(_ width: CGFloat) {
        guard gutterWidth != width else { return }
        gutterWidth = width
        gutter.isHidden = width == 0
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        gutter.frame = NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        scroll.frame = NSRect(x: gutterWidth, y: 0, width: max(0, bounds.width - gutterWidth), height: bounds.height)
        discussionViewport.frame = scroll.contentView.convert(scroll.contentView.bounds, to: self)
        (scroll.documentView as? DiffTextView)?.positionDiscussionSections()
        let width = scroll.contentSize.width
        if deferReviewReflow {
            if lastViewportWidth == 0 {
                applyReviewWidth()
            } else if width != lastViewportWidth {
                lastViewportWidth = width
                pendingReflow?.cancel()
                let work = DispatchWorkItem { [weak self] in self?.applyReviewWidth() }
                pendingReflow = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(65), execute: work)
            }
        } else {
            (scroll.documentView as? DiffTextView)?.updateDiscussionWidth(viewportWidth: width)
        }
        gutter.needsDisplay = true
    }

    /// Keep the viewport responsive while dividers move; wrap the text once
    /// at the settled width instead of reshaping every line for every event.
    func applyReviewWidth() {
        pendingReflow?.cancel()
        pendingReflow = nil
        guard deferReviewReflow, let editor = scroll.documentView as? DiffTextView else { return }
        let width = scroll.contentSize.width
        guard width > 0 else { return }
        lastViewportWidth = width
        if reviewWrap {
            editor.frame.size.width = max(80, width)
            editor.textContainer?.containerSize.width = max(80, width - 2 * editor.textContainerInset.width)
        }
        editor.updateDiscussionWidth(viewportWidth: width)
    }

}

/// The actual discussion controls are peers of the scroll view so the text
/// view's accessibility element cannot hide them from the native tree.
final class DiscussionViewport: NSView {
    private weak var scroll: NSScrollView?
    override var isFlipped: Bool { true }

    init(scroll: NSScrollView) {
        self.scroll = scroll
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("Inline discussions")
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override func isAccessibilityElement() -> Bool { !isHidden }

    override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: subviews.filter { !$0.isHidden && bounds.intersects($0.frame) }
            .sorted { $0.frame.minY < $1.frame.minY })
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    override func scrollWheel(with event: NSEvent) {
        if let scroll { scroll.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }
}

final class SourceLineNumberGutter: NSView {
    private weak var editor: DiffTextView?
    var translucent = false {
        didSet { if translucent != oldValue { needsDisplay = true } }
    }
    override var isFlipped: Bool { true }

    init(editor: DiffTextView, clip: NSClipView) {
        self.editor = editor
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(false)
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func scrolled() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let clipped = dirtyRect.intersection(bounds)
        guard !clipped.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: clipped).addClip()
        NSColor(Theme.documentGutter).withAlphaComponent(translucent ? 0.46 : 1).setFill()
        clipped.fill()
        NSColor(Theme.border).withAlphaComponent(translucent ? 0.52 : 1).setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
        guard let editor, let layout = editor.layoutManager, let container = editor.textContainer else { return }
        let origin = editor.textContainerOrigin
        let visible = editor.visibleRect
        let textRect = NSRect(x: 0, y: max(0, visible.minY - origin.y),
                              width: max(1, editor.bounds.width), height: visible.height)
        let glyphs = layout.glyphRange(forBoundingRect: textRect, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor(Theme.muted)
        ]

        func drawNumber(_ number: Int, at textY: CGFloat) {
            let label = String(number) as NSString
            let size = label.size(withAttributes: attributes)
            let point = convert(NSPoint(x: 0, y: textY + origin.y), from: editor)
            label.draw(at: NSPoint(x: bounds.maxX - size.width - 9, y: point.y), withAttributes: attributes)
        }

        let length = editor.textStorage?.length ?? 0
        for row in editor.rows(intersecting: characters) {
            guard let number = row.line.newNumber, row.range.location < length else { continue }
            let glyph = layout.glyphIndexForCharacter(at: row.range.location)
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            drawNumber(number, at: fragment.minY)
        }
        if let last = editor.lineRanges.last, last.range.length == 0, let number = last.line.newNumber,
           layout.extraLineFragmentTextContainer === container {
            drawNumber(number, at: layout.extraLineFragmentRect.minY)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor else { return }
        let point = editor.convert(event.locationInWindow, from: nil)
        let character = editor.characterIndexForInsertion(at: NSPoint(x: editor.visibleRect.minX + editor.textContainerOrigin.x, y: point.y))
        editor.selectLine(containing: character, event: event)
    }
}
