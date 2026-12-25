import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The subject lane starts a native drag of the rendered row. Row controls keep their own hit regions.
struct RebaseRowDragSource: NSViewRepresentable {
    static let type = UTType(exportedAs: "dev.gtree.workspace.rebase-row", conformingTo: .data)
    let width: CGFloat
    let didStart: () -> Void
    let didEnd: () -> Void

    func makeNSView(context: Context) -> Handle { Handle() }

    func updateNSView(_ view: Handle, context: Context) {
        view.rowWidth = width
        view.didStart = didStart
        view.didEnd = didEnd
    }

    final class Handle: NSView, NSDraggingSource {
        var rowWidth: CGFloat = 0
        var didStart: (() -> Void)?
        var didEnd: (() -> Void)?
        private var mouseDownLocation: NSPoint?
        private var dragging = false

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: dragging ? .closedHand : .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            mouseDownLocation = event.locationInWindow
        }

        override func mouseUp(with event: NSEvent) {
            mouseDownLocation = nil
        }

        override func mouseDragged(with event: NSEvent) {
            guard !dragging, let start = mouseDownLocation, let window, let content = window.contentView else { return }
            let pointer = event.locationInWindow
            guard hypot(pointer.x - start.x, pointer.y - start.y) >= 4 else { return }
            let row = NSRect(x: bounds.minX, y: bounds.minY, width: rowWidth, height: bounds.height)
            let source = convert(row, to: content)
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: source) else { return }
            content.cacheDisplay(in: source, to: bitmap)
            let image = NSImage(size: row.size)
            image.addRepresentation(bitmap)
            let pasteboard = NSPasteboardItem()
            pasteboard.setData(Data([1]), forType: NSPasteboard.PasteboardType(RebaseRowDragSource.type.identifier))
            let item = NSDraggingItem(pasteboardWriter: pasteboard)
            let frame = row.offsetBy(dx: pointer.x - start.x, dy: pointer.y - start.y)
            item.setDraggingFrame(frame, contents: image)
            mouseDownLocation = nil
            dragging = true
            window.invalidateCursorRects(for: self)
            NSCursor.closedHand.set()
            didStart?()
            let session = beginDraggingSession(with: [item], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
        }

        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false
            window?.invalidateCursorRects(for: self)
            if let window, bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
            didEnd?()
        }
    }
}
