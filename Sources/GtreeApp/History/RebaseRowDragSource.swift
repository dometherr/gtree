import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The row can be dragged anywhere outside the exact bounds of its controls.
struct RebaseRowDragSource: NSViewRepresentable {
    static let type = UTType(exportedAs: "dev.gtree.workspace.rebase-row", conformingTo: .data)
    let excluded: [CGRect]
    let didStart: () -> Void
    let didEnd: () -> Void

    func makeNSView(context: Context) -> Handle { Handle() }

    func updateNSView(_ view: Handle, context: Context) {
        view.updateExclusions(excluded)
        view.didStart = didStart
        view.didEnd = didEnd
    }

    final class Handle: NSView, NSDraggingSource {
        private var excluded: [CGRect] = []
        var didStart: (() -> Void)?
        var didEnd: (() -> Void)?
        private var mouseDownLocation: NSPoint?
        private var dragging = false

        func updateExclusions(_ controls: [CGRect]) {
            guard excluded != controls else { return }
            excluded = controls
            window?.invalidateCursorRects(for: self)
        }

        private var controlRects: [CGRect] {
            excluded.map { CGRect(x: $0.minX, y: bounds.height - $0.maxY, width: $0.width, height: $0.height) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !controlRects.contains(where: { $0.contains(convert(point, from: superview)) }) else { return nil }
            return super.hitTest(point)
        }

        override func resetCursorRects() {
            let rectangles = controlRects.reduce([bounds]) { regions, control in
                regions.flatMap { region in
                    let overlap = region.intersection(control)
                    guard !overlap.isNull, !overlap.isEmpty else { return [region] }
                    return [
                        CGRect(x: region.minX, y: region.minY, width: overlap.minX - region.minX, height: region.height),
                        CGRect(x: overlap.maxX, y: region.minY, width: region.maxX - overlap.maxX, height: region.height),
                        CGRect(x: overlap.minX, y: region.minY, width: overlap.width, height: overlap.minY - region.minY),
                        CGRect(x: overlap.minX, y: overlap.maxY, width: overlap.width, height: region.maxY - overlap.maxY)
                    ].filter { !$0.isEmpty }
                }
            }
            for rect in rectangles { addCursorRect(rect, cursor: dragging ? .closedHand : .openHand) }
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
            let row = bounds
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
            if let window {
                let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if bounds.contains(point), !controlRects.contains(where: { $0.contains(point) }) {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            didEnd?()
        }
    }
}
