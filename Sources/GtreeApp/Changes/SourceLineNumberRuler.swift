import AppKit
import SwiftUI

/// Draws document line numbers in a separate, nonselectable scroll-view ruler.
/// Only visible logical lines are drawn, including the first row of wrapped lines.
final class SourceLineNumberRuler: NSRulerView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(Theme.documentGutter).setFill()
        dirtyRect.fill()
        NSColor(Theme.border).setFill()
        NSRect(x: bounds.maxX - 1, y: dirtyRect.minY, width: 1, height: dirtyRect.height).fill()

        guard let editor = clientView as? DiffTextView, let layout = editor.layoutManager,
              let container = editor.textContainer else { return }
        let origin = editor.textContainerOrigin
        let visible = editor.visibleRect
        let textRect = NSRect(x: 0, y: visible.minY - origin.y,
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
            let y = convert(NSPoint(x: 0, y: textY + origin.y), from: editor).y
            guard y + size.height >= dirtyRect.minY, y <= dirtyRect.maxY else { return }
            label.draw(at: NSPoint(x: bounds.maxX - size.width - 9, y: y), withAttributes: attributes)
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
        guard let editor = clientView as? DiffTextView else { return }
        var point = editor.convert(event.locationInWindow, from: nil)
        point.x = editor.textContainerOrigin.x + (editor.textContainer?.lineFragmentPadding ?? 0)
        editor.selectLine(containing: editor.characterIndexForInsertion(at: point), event: event)
    }
}
