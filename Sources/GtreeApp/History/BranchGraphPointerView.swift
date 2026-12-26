import AppKit
import SwiftUI

/// Receives pointer events only in the canvas viewport. The inspector remains a native sibling.
struct BranchGraphPointerView: NSViewRepresentable {
    enum Input {
        case pan(CGSize)
        case scroll(BranchGraphScroll, CGPoint)
        case magnify(CGFloat, CGPoint)
        case hover(CGPoint?)
        case select(CGPoint)
        case step(Int)
    }

    let outline: CGPath
    let controlsFrames: [CGRect]
    let input: (Input) -> Void
    let isCommit: (CGPoint) -> Bool

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.outline = outline
        view.controlsFrames = controlsFrames
        view.input = input
        view.isCommit = isCommit
    }

    final class Surface: NSView {
        var outline: CGPath?
        var controlsFrames: [CGRect] = []
        var input: ((Input) -> Void)?
        var isCommit: ((CGPoint) -> Bool)?
        private var tracking: NSTrackingArea?
        private var start: CGPoint?
        private var lastDragPoint: CGPoint?
        private var scrollZooming = false
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard containsViewport(convert(point, from: superview)) else { return nil }
            return super.hitTest(point)
        }

        private func containsViewport(_ point: CGPoint) -> Bool {
            outline?.contains(point) == true && !coversControl(point)
        }

        private func coversControl(_ point: CGPoint) -> Bool {
            controlsFrames.contains { $0.contains(point) }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved,
                                                            .mouseEnteredAndExited, .cursorUpdate], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) { updatePointer(at: point(of: event)) }
        override func mouseMoved(with event: NSEvent) { updatePointer(at: point(of: event)) }
        override func cursorUpdate(with event: NSEvent) { setCursor(at: point(of: event)) }
        override func mouseExited(with event: NSEvent) {
            input?(.hover(nil))
            if lastDragPoint == nil && !coversControl(point(of: event)) { NSCursor.arrow.set() }
        }

        override func mouseDown(with event: NSEvent) {
            let location = point(of: event)
            window?.makeFirstResponder(self)
            input?(.hover(nil))
            start = location
            lastDragPoint = nil
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let location = point(of: event)
            guard lastDragPoint != nil || movedBetween(start, location) else { return }
            let previous = lastDragPoint ?? start
            lastDragPoint = location
            NSCursor.closedHand.set()
            input?(.hover(nil))
            input?(.pan(CGSize(width: location.x - previous.x, height: location.y - previous.y)))
        }

        override func mouseUp(with event: NSEvent) {
            guard let start else { return }
            let location = point(of: event)
            if let previous = lastDragPoint, previous != location {
                input?(.pan(CGSize(width: location.x - previous.x, height: location.y - previous.y)))
            } else if lastDragPoint == nil, !movedBetween(start, location), containsViewport(location) {
                input?(.select(location))
            }
            self.start = nil
            lastDragPoint = nil
            setCursor(at: location)
            if !containsViewport(location) && !coversControl(location) { NSCursor.arrow.set() }
        }

        override func scrollWheel(with event: NSEvent) {
            let location = point(of: event)
            guard containsViewport(location), let input else { super.scrollWheel(with: event); return }
            let momentum = !event.momentumPhase.isEmpty
            let scroll = BranchGraphScroll(delta: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY),
                                           precise: event.hasPreciseScrollingDeltas,
                                           gesture: !event.phase.isEmpty || momentum,
                                           command: event.modifierFlags.contains(.command))
            if !momentum { scrollZooming = scroll.zooms }
            guard !(momentum && (scrollZooming || scroll.zooms)), scroll.delta != .zero else { return }
            input(.scroll(scroll, location))
        }

        override func magnify(with event: NSEvent) {
            let location = point(of: event)
            guard containsViewport(location), let input else { super.magnify(with: event); return }
            input(.magnify(max(0.1, 1 + event.magnification), location))
        }

        override func keyDown(with event: NSEvent) {
            guard event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else {
                super.keyDown(with: event)
                return
            }
            switch event.specialKey {
            case .leftArrow: input?(.step(-1))
            case .rightArrow: input?(.step(1))
            default: super.keyDown(with: event)
            }
        }

        private func point(of event: NSEvent) -> CGPoint {
            convert(event.locationInWindow, from: nil)
        }

        private func movedBetween(_ a: CGPoint, _ b: CGPoint) -> Bool {
            hypot(b.x - a.x, b.y - a.y) >= BranchGraphCamera.dragThreshold
        }

        private func updatePointer(at location: CGPoint) {
            input?(.hover(containsViewport(location) ? location : nil))
            setCursor(at: location)
        }

        private func setCursor(at location: CGPoint) {
            guard containsViewport(location) else { return }
            if lastDragPoint != nil { NSCursor.closedHand.set() }
            else if isCommit?(location) == true { NSCursor.pointingHand.set() }
            else { NSCursor.openHand.set() }
        }
    }
}
