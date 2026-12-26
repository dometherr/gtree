import SwiftUI
import AppKit
import GtreeCore

@MainActor
final class DiffScrollCache {
    var positions: [String: NSPoint] = [:]
}

struct DiffRevealRequest: Equatable {
    let lineID: Int
    let id = UUID()
}

/// AppKit text editing infrastructure provides native drag selection, keyboard
/// navigation, contextual copy and accessibility for multi-line code.
struct NativeDiffEditor: NSViewRepresentable {
    let lines: [DiffLine]
    let source: Bool
    let wrap: Bool
    let scrollKey: String
    let scrollCache: DiffScrollCache
    var syntax: SourceSyntax? = nil
    var reveal: DiffRevealRequest? = nil
    var reviewMarkers: [Int: Int] = [:]
    var markerStyles: [Int: ReviewLineMarker] = [:]
    var reviewThreads: [Int: [InlineReviewItem]] = [:]
    var onReviewMarker: ((Int) -> Void)? = nil
    var accessibilityName: String? = nil
    var sourceLineMatches: [Int: ConflictLineMatch] = [:]
    @Binding var selection: Set<Int>
    @Environment(\.translucentWorkspace) private var translucent

    func makeNSView(context: Context) -> DiffEditorContainer {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        WorkspaceScrollbars.configure(scroll)
        let editor = DiffTextView()
        editor.isEditable = false
        editor.isSelectable = true
        editor.isRichText = true
        editor.drawsBackground = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainerInset = NSSize(width: 12, height: 10)
        editor.layoutManager?.allowsNonContiguousLayout = true
        editor.selectedTextAttributes = [
            .backgroundColor: NSColor(srgbRed: 0.13, green: 0.64, blue: 0.48, alpha: 0.45),
            .foregroundColor: NSColor.white
        ]
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel(accessibilityName ?? (source ? "File contents" : "Diff text"))
        scroll.documentView = editor
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.didScroll(_:)), name: NSScrollView.didLiveScrollNotification, object: scroll)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.didScroll(_:)), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        return DiffEditorContainer(scroll: scroll, editor: editor)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func updateNSView(_ view: DiffEditorContainer, context: Context) {
        let scroll = view.scroll
        guard let editor = scroll.documentView as? DiffTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        editor.onReviewMarker = onReviewMarker
        let markersChanged = editor.reviewMarkers != reviewMarkers || editor.hasReviewGutter != (onReviewMarker != nil)
        editor.reviewMarkers = reviewMarkers
        if editor.markerStyles != markerStyles { editor.markerStyles = markerStyles; editor.needsDisplay = true }
        let threadsChanged = coordinator.previousThreads != reviewThreads
        coordinator.previousThreads = reviewThreads
        editor.hasReviewGutter = onReviewMarker != nil
        view.deferReviewReflow = editor.hasReviewGutter
        view.reviewWrap = wrap
        view.gutter.translucent = translucent
        if editor.translucentDiscussions != translucent {
            editor.translucentDiscussions = translucent
            editor.needsDisplay = true
        }
        let sourceChanged = coordinator.previousSource != source
        if coordinator.previousLines != lines || coordinator.previousSource != source || coordinator.previousKey != scrollKey || coordinator.previousSyntax != syntax ||
            coordinator.previousSourceMatches != sourceLineMatches || markersChanged || threadsChanged {
            let offset = coordinator.previousKey == scrollKey
                ? scroll.contentView.bounds.origin
                : scrollCache.positions[scrollKey] ?? .zero
            coordinator.previousKey = scrollKey
            coordinator.previousLines = lines
            coordinator.previousSource = source
            coordinator.previousSyntax = syntax
            coordinator.previousSourceMatches = sourceLineMatches
            coordinator.isUpdating = true
            let rendered = Self.render(lines, source: source, syntax: syntax, reviewMarkers: reviewMarkers,
                                       showReviewGutter: editor.hasReviewGutter, reviewThreads: reviewThreads,
                                       sourceLineMatches: sourceLineMatches)
            editor.lineRanges = rendered.ranges
            editor.discussionRanges = rendered.discussionRanges
            editor.gutterWidth = rendered.gutterWidth
            editor.source = source
            view.setGutterWidth(source ? rendered.gutterWidth : 0)
            editor.setAccessibilityLabel(accessibilityName ?? (source ? "File contents" : "Diff text"))
            editor.resetSelectionState()
            editor.textStorage?.setAttributedString(rendered.text)
            editor.updateDiscussionWidth(viewportWidth: scroll.contentSize.width)
            view.gutter.needsDisplay = true
            editor.needsDisplay = true
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            if let container = editor.textContainer { editor.layoutManager?.ensureLayout(for: container) }
            scroll.contentView.scroll(to: offset)
            scroll.reflectScrolledClipView(scroll.contentView)
            DispatchQueue.main.async { [weak scroll] in
                guard let scroll, coordinator.previousKey == scrollKey, coordinator.previousLines == lines else { return }
                scroll.contentView.scroll(to: offset)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            coordinator.isUpdating = false
        }
        if coordinator.previousWrap != wrap || sourceChanged {
            coordinator.previousWrap = wrap
            editor.fixedGutter = !wrap && !source
            editor.needsDisplay = true
            scroll.hasHorizontalScroller = !wrap
            WorkspaceScrollbars.configure(scroll)
            editor.isHorizontallyResizable = !wrap
            editor.autoresizingMask = wrap && !view.deferReviewReflow ? [.width] : []
            editor.textContainer?.widthTracksTextView = wrap && !view.deferReviewReflow
            editor.textContainer?.containerSize = NSSize(width: wrap ? max(80, scroll.contentSize.width - 2 * editor.textContainerInset.width) : CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            editor.frame.size.width = max(200, scroll.contentSize.width)
            view.applyReviewWidth()
            view.gutter.needsDisplay = true
        }
        let selected = editor.selectedLineIDs()
        if selected != selection {
            coordinator.isUpdating = true
            editor.selectLines(selection)
            coordinator.isUpdating = false
        }
        if let reveal, coordinator.previousReveal != reveal {
            coordinator.previousReveal = reveal
            DispatchQueue.main.async { [weak editor] in
                guard let editor, coordinator.parent.reveal == reveal, coordinator.previousKey == scrollKey,
                      let row = editor.lineRanges.first(where: { $0.line.id == reveal.lineID }) else { return }
                editor.scrollRangeToVisible(row.range)
            }
        }
    }

    static func dismantleNSView(_ view: DiffEditorContainer, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator, name: nil, object: view.scroll)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeDiffEditor
        var previousLines: [DiffLine]?
        var previousSource: Bool?
        var previousWrap: Bool?
        var previousKey: String?
        var previousSyntax: SourceSyntax?
        var previousSourceMatches: [Int: ConflictLineMatch] = [:]
        var previousReveal: DiffRevealRequest?
        var previousThreads: [Int: [InlineReviewItem]] = [:]
        var isUpdating = false
        init(_ parent: NativeDiffEditor) { self.parent = parent }

        @objc func didScroll(_ notification: Notification) {
            guard let scroll = notification.object as? NSScrollView, let key = previousKey else { return }
            parent.scrollCache.positions[key] = scroll.contentView.bounds.origin
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdating, let editor = notification.object as? DiffTextView else { return }
            let ids = editor.selectedLineIDs()
            if parent.selection != ids { parent.selection = ids }
        }
    }

    struct RenderedLine: Sendable {
        let line: DiffLine
        let range: NSRange
    }

    static func render(_ lines: [DiffLine], source: Bool, syntax: SourceSyntax?, reviewMarkers: [Int: Int] = [:],
                       showReviewGutter: Bool = false, reviewThreads: [Int: [InlineReviewItem]] = [:],
                       sourceLineMatches: [Int: ConflictLineMatch] = [:]) -> (text: NSAttributedString, ranges: [RenderedLine], gutterWidth: CGFloat, discussionRanges: [NSRange]) {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = showReviewGutter ? 8 : 5
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: 28)]
        paragraph.defaultTabInterval = 28
        let base: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor(srgbRed: 0.88, green: 0.90, blue: 0.93, alpha: 1)]
        let result = NSMutableAttributedString(string: "")
        var ranges: [RenderedLine] = []
        var discussionRanges: [NSRange] = []
        let digits = max(3, String(lines.reduce(0) { max($0, max($1.oldNumber ?? 0, $1.newNumber ?? 0)) }).count)
        let markerWidth = showReviewGutter ? 5 : 0
        let diffParagraph = NSMutableParagraphStyle()
        diffParagraph.setParagraphStyle(paragraph)
        diffParagraph.headIndent = CGFloat(2 * digits + 5 + markerWidth) * ("0" as NSString).size(withAttributes: [.font: font]).width
        let discussionParagraph = NSMutableParagraphStyle()
        discussionParagraph.headIndent = diffParagraph.headIndent + 14
        discussionParagraph.firstLineHeadIndent = discussionParagraph.headIndent
        discussionParagraph.tailIndent = discussionParagraph.headIndent + InlineReviewDiscussion.maximumWidth - 22
        discussionParagraph.lineBreakMode = .byWordWrapping
        discussionParagraph.paragraphSpacing = 4
        let discussionHeading = NSMutableParagraphStyle()
        discussionHeading.setParagraphStyle(discussionParagraph)
        discussionHeading.paragraphSpacingBefore = 9
        let discussionFooter = NSMutableParagraphStyle()
        discussionFooter.setParagraphStyle(discussionParagraph)
        discussionFooter.paragraphSpacing = 12
        var diffAttributes = base
        diffAttributes[.paragraphStyle] = diffParagraph
        func number(_ value: Int?) -> String {
            let s = value.map(String.init) ?? ""
            return String(repeating: " ", count: max(0, digits - s.count)) + s
        }
        let green = NSColor(Theme.accent)
        let red = NSColor(Theme.red)
        let addedBackground = NSColor(Theme.diffAdded).withAlphaComponent(Theme.diffBackgroundOpacity)
        let removedBackground = NSColor(Theme.diffRemoved).withAlphaComponent(Theme.diffBackgroundOpacity)
        let muted = NSColor(srgbRed: 0.46, green: 0.49, blue: 0.55, alpha: 1)
        let tokens = source ? syntax?.tokens(in: lines.map(\.text).joined(separator: "\n")) ?? [] : []
        var tokenIndex = 0
        var sourceOffset = 0
        for (index, line) in lines.enumerated() {
            let start = result.length
            let metadata = line.kind == .hunk || line.kind == .note
            let mark = line.kind == .addition ? "+" : line.kind == .deletion ? "−" : " "
            let badge = String(repeating: " ", count: markerWidth)
            let prefix = metadata || source ? "" : badge + number(line.oldNumber) + " " + number(line.newNumber) + "  " + mark + " "
            let newline = !source || index < lines.count - 1 ? "\n" : ""
            let row = NSMutableAttributedString(string: prefix + line.text + newline,
                                                attributes: prefix.isEmpty ? base : diffAttributes)
            if source, let match = sourceLineMatches[line.id], row.length > 0 {
                row.addAttribute(.backgroundColor, value: match.background, range: NSRange(location: 0, length: row.length))
            }
            if !prefix.isEmpty {
                row.addAttribute(.foregroundColor, value: muted, range: NSRange(location: 0, length: prefix.utf16.count))
            }
            if line.isChange && !source {
                let tint = line.kind == .addition ? green : red
                let background = line.kind == .addition ? addedBackground : removedBackground
                row.addAttribute(.backgroundColor, value: background, range: NSRange(location: 0, length: row.length))
                let marker = NSRange(location: max(0, prefix.utf16.count - 2), length: 1)
                row.addAttribute(.foregroundColor, value: tint, range: marker)
            } else if metadata {
                row.addAttribute(.foregroundColor, value: NSColor(srgbRed: 0.68, green: 0.60, blue: 0.95, alpha: 1), range: NSRange(location: 0, length: row.length))
            }
            // Tokens refer to the original file, before line-number prefixes.
            let contentRange = NSRange(location: sourceOffset, length: line.text.utf16.count)
            while tokenIndex < tokens.count {
                let token = tokens[tokenIndex]
                guard token.range.location < NSMaxRange(contentRange) else { break }
                let overlap = NSIntersectionRange(contentRange, token.range)
                if overlap.length > 0 {
                    let rowRange = NSRange(location: prefix.utf16.count + overlap.location - sourceOffset, length: overlap.length)
                    row.addAttribute(.foregroundColor, value: SyntaxPalette.color(token.kind), range: rowRange)
                }
                // A multiline comment or string may extend into the next row.
                guard NSMaxRange(token.range) <= NSMaxRange(contentRange) + 1 else { break }
                tokenIndex += 1
            }
            sourceOffset = NSMaxRange(contentRange) + 1
            result.append(row)
            ranges.append(RenderedLine(line: line, range: NSRange(location: start, length: row.length)))
            if !source, let threads = reviewThreads[line.id] {
                for thread in threads {
                    let discussionStart = result.length
                    let heading: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                        .foregroundColor: green, .paragraphStyle: discussionHeading
                    ]
                    let body: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 12),
                        .foregroundColor: NSColor(Theme.text), .paragraphStyle: discussionParagraph
                    ]
                    result.append(NSAttributedString(string: (thread.isResolved ? "✓ " : "") + (thread.isPrivate ? "" : "Discussion · ") + thread.title + "\n", attributes: heading))
                    for (index, comment) in thread.comments.enumerated() {
                        var row = body
                        if !thread.isPrivate && !index.isMultiple(of: 2) {
                            row[.backgroundColor] = NSColor(Theme.soft).withAlphaComponent(0.46)
                        }
                        var author = row
                        author[.font] = NSFont.systemFont(ofSize: 11, weight: .semibold)
                        author[.foregroundColor] = NSColor(Theme.secondary)
                        result.append(NSAttributedString(string: comment.author + "\n", attributes: author))
                        result.append(NSAttributedString(string: comment.body + "\n", attributes: row))
                    }
                    let footer: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 11),
                        .foregroundColor: muted, .paragraphStyle: discussionFooter
                    ]
                    result.append(NSAttributedString(string: thread.footer + "\n", attributes: footer))
                    discussionRanges.append(NSRange(location: discussionStart, length: result.length - discussionStart))
                }
            }
        }
        let gutterCharacters = source ? digits + 2 : 2 * digits + 5 + markerWidth
        let gutterWidth = CGFloat(gutterCharacters) * font.maximumAdvancement.width + 12
        return (result, ranges, gutterWidth, discussionRanges)
    }
}

final class DiffTextView: NSTextView {
    var lineRanges: [NativeDiffEditor.RenderedLine] = []
    var discussionRanges: [NSRange] = [] { didSet { discussionViewportWidth = nil } }
    private var discussionViewportWidth: CGFloat?
    var translucentDiscussions = true
    var gutterWidth: CGFloat = 80
    var source = false
    private var anchor: Int?
    private var gutterSelection = false
    var fixedGutter = false
    var reviewMarkers: [Int: Int] = [:] {
        didSet {
            if reviewMarkers != oldValue { reviewTooltip.removeFromSuperview() }
        }
    }
    var markerStyles: [Int: ReviewLineMarker] = [:]
    var hasReviewGutter = false
    var onReviewMarker: ((Int) -> Void)? {
        didSet {
            if (onReviewMarker == nil) != (oldValue == nil) { updateTrackingAreas() }
        }
    }
    private let reviewTooltip = TooltipAnchor()
    private var reviewTracking: NSTrackingArea?

    /// Discussion paragraphs wrap to the visible panel even when code lines use
    /// an unbounded text container for horizontal scrolling.
    func updateDiscussionWidth(viewportWidth: CGFloat) {
        guard viewportWidth > 0, !discussionRanges.isEmpty, let storage = textStorage,
              discussionViewportWidth != viewportWidth else { return }
        discussionViewportWidth = viewportWidth
        let available = viewportWidth - 2 * textContainerInset.width - 22
        storage.beginEditing()
        for range in discussionRanges where NSMaxRange(range) <= storage.length {
            var updates: [(NSRange, NSParagraphStyle)] = []
            storage.enumerateAttribute(.paragraphStyle, in: range) { value, range, _ in
                guard let style = value as? NSParagraphStyle,
                      let paragraph = style.mutableCopy() as? NSMutableParagraphStyle else { return }
                paragraph.tailIndent = max(style.headIndent + 32, min(available, style.headIndent + InlineReviewDiscussion.maximumWidth - 22))
                updates.append((range, paragraph))
            }
            for (range, style) in updates { storage.addAttribute(.paragraphStyle, value: style, range: range) }
        }
        storage.endEditing()
        needsDisplay = true
    }

    func resetSelectionState() {
        anchor = nil
        gutterSelection = false
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        if let clip = superview as? NSClipView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipBoundsChanged), name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    @objc private func clipBoundsChanged(_ notification: Notification) {
        if fixedGutter { needsDisplay = true }
        if reviewTooltip.superview != nil { reviewTooltip.removeFromSuperview() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let reviewTracking { removeTrackingArea(reviewTracking); self.reviewTracking = nil }
        guard onReviewMarker != nil else {
            reviewTooltip.removeFromSuperview()
            return
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .inVisibleRect,
                                                        .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        reviewTracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard let row = reviewRow(at: point), let count = reviewMarkers[row.line.id],
              let layout = layoutManager, let container = textContainer else {
            if reviewTooltip.superview != nil { reviewTooltip.removeFromSuperview() }
            return
        }
        let glyph = layout.glyphIndexForCharacter(at: row.range.location)
        let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let x = (fixedGutter ? visibleRect.minX : 0) + textContainerOrigin.x + container.lineFragmentPadding
        let marker = markerStyles[row.line.id] ?? ReviewLineMarker(count: count)
        let badge = markerRect(marker, x: x, y: fragment.minY + textContainerOrigin.y, height: fragment.height)
        // Keep tracking across the entire clickable portion of the gutter row.
        let hit = NSRect(x: visibleRect.minX, y: fragment.minY + textContainerOrigin.y,
                         width: max(0, (fixedGutter ? visibleRect.minX : 0) + textContainerOrigin.x + 43 - visibleRect.minX),
                         height: fragment.height)
        if reviewTooltip.frame != hit || reviewTooltip.superview == nil {
            reviewTooltip.removeFromSuperview()
            reviewTooltip.frame = hit
            addSubview(reviewTooltip)
        }
        reviewTooltip.placementRect = convert(badge, to: reviewTooltip)
        reviewTooltip.update(text: "Show line discussions · \(marker.label)", enabled: true, focused: false, pointerInside: false)
        reviewTooltip.trackPointer(at: event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        reviewTooltip.removeFromSuperview()
        super.mouseExited(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawDiscussionBubbles(in: dirtyRect)
        super.draw(dirtyRect)
        if source { return }
        let visible = visibleRect
        let drawFixedGutter = fixedGutter && visible.minX > 0
        guard drawFixedGutter || !reviewMarkers.isEmpty, let layout = layoutManager, let container = textContainer, let storage = textStorage else { return }
        let gutter = NSRect(x: visible.minX, y: visible.minY, width: gutterWidth, height: visible.height)
        if drawFixedGutter {
            NSColor(srgbRed: 0.055, green: 0.065, blue: 0.08, alpha: 1).setFill()
            gutter.fill()
        }
        let textRect = NSRect(x: 0, y: max(0, visible.minY - textContainerOrigin.y), width: max(visible.maxX, 1), height: visible.height)
        let glyphs = layout.glyphRange(forBoundingRect: textRect, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let selected = drawFixedGutter ? selectedLineIDs() : []
        for row in rows(intersecting: characters) {
            let glyph = layout.glyphIndexForCharacter(at: row.range.location)
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let y = fragment.minY + textContainerOrigin.y
            let rowRect = NSRect(x: visible.minX, y: y, width: gutterWidth, height: fragment.height)
            if drawFixedGutter && row.line.isChange {
                let tint = row.line.kind == .addition ? Theme.diffAdded : Theme.diffRemoved
                NSColor(tint).withAlphaComponent(Theme.diffBackgroundOpacity).setFill()
                rowRect.fill()
            }
            if drawFixedGutter && selected.contains(row.line.id) {
                NSColor(row.line.isChange ? .white : Theme.accent).withAlphaComponent(0.17).setFill()
                rowRect.fill()
            }
            let x = (drawFixedGutter ? visible.minX : 0) + textContainerOrigin.x + container.lineFragmentPadding
            if drawFixedGutter {
                let prefixLength = max(0, row.range.length - (row.line.text as NSString).length - 1)
                if prefixLength > 0 {
                    let prefix = NSMutableAttributedString(attributedString:
                        storage.attributedSubstring(from: NSRange(location: row.range.location, length: prefixLength)))
                    prefix.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: prefix.length))
                    prefix.draw(at: NSPoint(x: x, y: y))
                }
            }
            if let count = reviewMarkers[row.line.id] {
                let marker = markerStyles[row.line.id] ?? ReviewLineMarker(count: count)
                drawMarker(marker, x: x, y: y, height: fragment.height)
            }
        }
    }

    private func drawMarker(_ marker: ReviewLineMarker, x: CGFloat, y: CGFloat, height: CGFloat) {
        let color = NSColor(marker.color)
        let badge = markerRect(marker, x: x, y: y, height: height)
        color.withAlphaComponent(0.20).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
        if let image = NSImage(systemSymbolName: marker.symbol, accessibilityDescription: marker.label)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold).applying(.init(paletteColors: [color]))) {
            image.draw(in: NSRect(x: badge.minX + 5, y: badge.midY - 6, width: 12, height: 12),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if marker.count > 1 {
            ((marker.count > 9 ? "9+" : String(marker.count)) as NSString)
                .draw(at: NSPoint(x: badge.minX + 19, y: badge.midY - 5),
                      withAttributes: [.font: NSFont.systemFont(ofSize: 8, weight: .semibold), .foregroundColor: color])
        }
    }

    private func drawDiscussionBubbles(in dirtyRect: NSRect) {
        guard !discussionRanges.isEmpty, let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let visible = dirtyRect.insetBy(dx: -15, dy: -15).offsetBy(dx: -origin.x, dy: -origin.y)
        let visibleGlyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let visibleCharacters = layout.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        for range in discussionRanges where NSIntersectionRange(range, visibleCharacters).length > 0 {
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var bounds = NSRect.null
            layout.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
                bounds = bounds.union(used)
            }
            guard !bounds.isNull, !bounds.isEmpty else { continue }
            var bubble = bounds.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -11, dy: -3)
            bubble.size.width = min(InlineReviewDiscussion.maximumWidth, max(125, bubble.width))
            guard dirtyRect.intersects(bubble.insetBy(dx: -8, dy: -8)) else { continue }
            let shape = NSBezierPath(roundedRect: bubble, xRadius: 13, yRadius: 13)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
            shadow.shadowBlurRadius = 5
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.set()
            NSColor(Theme.canvas).withAlphaComponent(translucentDiscussions ? 0.68 : 1).setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor(Theme.accent).withAlphaComponent(0.22).setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }
    }

    func selectedLineIDs() -> Set<Int> {
        let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        return Set(ranges.flatMap { rows(intersecting: $0).map(\.line.id) })
    }

    /// Line ranges are sorted by their position in the text storage. Look up
    /// only the rows intersecting a selection or visible viewport.
    func rows(intersecting range: NSRange) -> ArraySlice<NativeDiffEditor.RenderedLine> {
        var lower = 0, upper = lineRanges.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if NSMaxRange(lineRanges[middle].range) <= range.location { lower = middle + 1 }
            else { upper = middle }
        }
        let start = lower
        upper = lineRanges.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if lineRanges[middle].range.location < NSMaxRange(range) { lower = middle + 1 }
            else { upper = middle }
        }
        return lineRanges[start..<lower]
    }

    func selectLines(_ ids: Set<Int>) {
        let ranges = lineRanges.filter { ids.contains($0.line.id) }.map { NSValue(range: $0.range) }
        gutterSelection = !ranges.isEmpty
        if ranges.isEmpty { setSelectedRange(NSRange(location: selectedRange().location, length: 0)) }
        else { setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false) }
    }

    private func markerRect(_ marker: ReviewLineMarker, x: CGFloat, y: CGFloat, height: CGFloat) -> NSRect {
        NSRect(x: x - 2, y: y + (height - 20) / 2, width: marker.count > 1 ? 34 : 22, height: 20)
    }

    private func reviewRow(at point: NSPoint) -> NativeDiffEditor.RenderedLine? {
        let markerEdge = (fixedGutter ? visibleRect.minX : 0) + textContainerOrigin.x + 43
        guard !source, onReviewMarker != nil, !reviewMarkers.isEmpty, point.x <= markerEdge,
              visibleRect.contains(point) else { return nil }
        let character = characterIndexForInsertion(at: NSPoint(x: textContainerOrigin.x + 5, y: point.y))
        guard character >= 0, let row = rows(intersecting: NSRange(location: character, length: 1)).first,
              reviewMarkers[row.line.id] != nil else { return nil }
        return row
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !source, point.x <= (fixedGutter ? visibleRect.minX : 0) + gutterWidth && !lineRanges.isEmpty {
            if let row = reviewRow(at: point), let onReviewMarker {
                onReviewMarker(row.line.id)
                return
            }
            let character = characterIndexForInsertion(at: point)
            guard selectLine(containing: character, event: event) else {
                super.mouseDown(with: event); return
            }
            return
        }
        gutterSelection = false
        super.mouseDown(with: event)
    }

    @discardableResult
    func selectLine(containing character: Int, event: NSEvent) -> Bool {
        guard character >= 0, character < (textStorage?.length ?? 0) else { return false }
        guard let clicked = rows(intersecting: NSRange(location: character, length: 1)).first else { return false }
        window?.makeFirstResponder(self)
        gutterSelection = true
        var ids = selectedLineIDs()
        if event.modifierFlags.contains(.shift), let anchor {
            let lower = min(anchor, clicked.line.id), upper = max(anchor, clicked.line.id)
            ids = Set(lineRanges.filter { lower...upper ~= $0.line.id }.map { $0.line.id })
        } else if event.modifierFlags.contains(.command) {
            if ids.contains(clicked.line.id) { ids.remove(clicked.line.id) } else { ids.insert(clicked.line.id) }
            anchor = clicked.line.id
        } else {
            ids = [clicked.line.id]; anchor = clicked.line.id
        }
        selectLines(ids)
        return true
    }

    override func copy(_ sender: Any?) {
        if source {
            let display = string as NSString
            let copied = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
                .map { display.substring(with: $0) }.joined(separator: "\n")
            guard !copied.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(copied, forType: .string)
            return
        }
        if gutterSelection {
            let ids = selectedLineIDs()
            if !ids.isEmpty {
                let text = lineRanges.filter { ids.contains($0.line.id) }.map { source ? $0.line.text : $0.line.clipboardText }.joined(separator: "\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                return
            }
        }
        // Keep displayed line numbers and markers out of native text copies.
        // Preserve the selected portions of the actual content, including newlines.
        let display = string as NSString
        let copied = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }.map { selection in
            lineRanges.compactMap { row -> String? in
                let contentLength = row.line.text.utf16.count + 1
                let contentRange = NSRange(location: NSMaxRange(row.range) - contentLength, length: contentLength)
                let overlap = NSIntersectionRange(selection, contentRange)
                return overlap.length > 0 ? display.substring(with: overlap) : nil
            }.joined()
        }.joined(separator: "\n")
        if copied.isEmpty {
            // A selection confined to an inline discussion contains no source rows.
            let selected = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
            if !reviewMarkers.isEmpty, !selected.isEmpty, selected.allSatisfy({ rows(intersecting: $0).isEmpty }) {
                super.copy(sender)
            }
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copied, forType: .string)
    }
}
