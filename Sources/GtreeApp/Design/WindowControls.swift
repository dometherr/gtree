import SwiftUI
import AppKit
import GtreeCore

// The native title bar follows the system double-click preference; this empty
// toolbar area additionally supports moving and zooming the workspace window.
struct WindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { WindowZoom.toggle(window) }
            else { window?.performDrag(with: event) }
        }
    }
}

@MainActor
enum WindowZoom {
    private static var restoreFrames: [Int: NSRect] = [:]

    static func toggle(_ window: NSWindow?) {
        guard let window, let screen = window.screen, !window.styleMask.contains(.fullScreen) else { return }
        let target = screen.visibleFrame
        let current = window.frame
        let isFilled = abs(target.width - current.width) < 5 && abs(target.height - current.height) < 5
        if isFilled, let previous = restoreFrames.removeValue(forKey: window.windowNumber) {
            window.setFrame(previous, display: true, animate: true)
        } else if isFilled {
            window.zoom(nil)
        } else {
            restoreFrames[window.windowNumber] = current
            window.setFrame(target, display: true, animate: true)
        }
    }
}

struct PaneDivider: View {
    @Binding var width: Double
    let renderedWidth: CGFloat
    let direction: CGFloat
    let minimum: CGFloat
    let maximum: CGFloat
    let defaultWidth: Double

    var body: some View {
        NativePaneHandle(renderedWidth: renderedWidth, resize: { requested in
            width = Double(max(minimum, min(maximum, requested)))
        }, direction: direction, reset: { width = defaultWidth })
            .frame(width: 10)
            .help("Drag to resize · double-click to reset")
            .accessibilityLabel("Resize panel")
            .accessibilityValue("\(Int(renderedWidth)) points")
            .accessibilityAdjustableAction { adjustment in
                width = max(Double(minimum), min(Double(maximum), width + (adjustment == .increment ? 20 : -20)))
            }
    }
}

private struct NativePaneHandle: NSViewRepresentable {
    let renderedWidth: CGFloat
    let resize: (CGFloat) -> Void
    let direction: CGFloat
    let reset: () -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.renderedWidth = renderedWidth
        view.resize = resize
        view.direction = direction
        view.reset = reset
    }

    final class Handle: NSView {
        var renderedWidth: CGFloat = 0
        var resize: ((CGFloat) -> Void)?
        var direction: CGFloat = 1
        var reset: (() -> Void)?
        private var startWidth: CGFloat?
        private var startX: CGFloat = 0
        private var hovered = false
        private var tracking: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }

        override func mouseEntered(with event: NSEvent) {
            hovered = true; needsDisplay = true; NSCursor.resizeLeftRight.set()
        }

        override func mouseExited(with event: NSEvent) {
            hovered = false; needsDisplay = true
            if startWidth == nil { NSCursor.arrow.set() }
        }

        override func draw(_ dirtyRect: NSRect) {
            let grip = NSBezierPath(roundedRect: NSRect(x: bounds.midX - 1, y: bounds.midY - 20, width: 2, height: 40), xRadius: 1, yRadius: 1)
            if hovered || startWidth != nil {
                NSColor(srgbRed: 0.13, green: 0.90, blue: 0.63, alpha: 1).setFill()
            } else { NSColor(srgbRed: 0.16, green: 0.18, blue: 0.21, alpha: 1).setFill() }
            grip.fill()
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { reset?(); return }
            startWidth = renderedWidth
            startX = event.locationInWindow.x
            NSCursor.resizeLeftRight.set()
            needsDisplay = true
        }

        override func mouseDragged(with event: NSEvent) {
            guard let startWidth else { return }
            resize?(startWidth + (event.locationInWindow.x - startX) * direction)
        }

        override func mouseUp(with event: NSEvent) {
            startWidth = nil; needsDisplay = true
            if !hovered { NSCursor.arrow.set() }
        }
    }
}
