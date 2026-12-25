import SwiftUI
import AppKit
import GtreeCore

struct DragGripDots: View {
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<3) { _ in
                HStack(spacing: 3) {
                    Circle().frame(width: 3, height: 3)
                    Circle().frame(width: 3, height: 3)
                }
            }
        }
    }
}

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
    var axis: Axis = .horizontal
    var accessibilityName = "Resize panel"
    var onCommit: (Double) -> Void = { _ in }

    private func change(_ requested: CGFloat, persist: Bool = false) {
        let next = Double(max(minimum, min(maximum, requested)))
        width = next
        if persist { onCommit(next) }
    }

    var body: some View {
        NativePaneHandle(renderedSize: renderedWidth, resize: { change($0) },
            finishResize: { change($0, persist: true) }, direction: direction,
            reset: { width = defaultWidth; onCommit(defaultWidth) }, axis: axis)
            .frame(width: axis == .horizontal ? 10 : nil, height: axis == .vertical ? 10 : nil)
            .help("Drag to resize · double-click to reset")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityName)
            .accessibilityValue("\(Int(renderedWidth)) points")
            .accessibilityAdjustableAction { adjustment in
                change(CGFloat(width) + (adjustment == .increment ? 20 : -20), persist: true)
            }
    }
}

enum TerminalPanelSizing {
    static let defaultHeight = 238.0
    static let minimumHeight: CGFloat = 126

    static func maximumHeight(in workspaceHeight: CGFloat, overviewVisible: Bool) -> CGFloat {
        let workspaceReserve: CGFloat = overviewVisible ? 420 : 325
        return max(minimumHeight, min(workspaceHeight * 0.65, workspaceHeight - workspaceReserve))
    }

    static func height(_ requested: Double, in workspaceHeight: CGFloat, overviewVisible: Bool) -> CGFloat {
        min(max(minimumHeight, CGFloat(requested)), maximumHeight(in: workspaceHeight, overviewVisible: overviewVisible))
    }
}

struct TerminalDivider: View {
    @Binding var height: Double
    let renderedHeight: CGFloat
    let availableHeight: CGFloat
    let overviewVisible: Bool
    var onCommit: (Double) -> Void = { _ in }

    private func change(_ requested: CGFloat, persist: Bool = false) {
        let next = Double(TerminalPanelSizing.height(Double(requested), in: availableHeight, overviewVisible: overviewVisible))
        height = next
        if persist { onCommit(next) }
    }

    var body: some View {
        NativePaneHandle(renderedSize: renderedHeight, resize: { change($0) },
            finishResize: { change($0, persist: true) }, direction: 1,
            reset: { height = TerminalPanelSizing.defaultHeight; onCommit(TerminalPanelSizing.defaultHeight) }, axis: .vertical)
            .frame(height: 10)
            .help("Drag to resize terminal · double-click to reset")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Resize terminal")
            .accessibilityValue("\(Int(renderedHeight)) points")
            .accessibilityAdjustableAction { adjustment in
                change(renderedHeight + (adjustment == .increment ? 20 : -20), persist: true)
            }
    }
}

private struct NativePaneHandle: NSViewRepresentable {
    let renderedSize: CGFloat
    let resize: (CGFloat) -> Void
    let finishResize: (CGFloat) -> Void
    let direction: CGFloat
    let reset: () -> Void
    var axis: Axis = .horizontal

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.renderedSize = renderedSize
        view.axis = axis
        view.resize = resize
        view.finishResize = finishResize
        view.direction = direction
        view.reset = reset
    }

    final class Handle: NSView {
        var renderedSize: CGFloat = 0
        var axis: Axis = .horizontal
        var resize: ((CGFloat) -> Void)?
        var finishResize: ((CGFloat) -> Void)?
        var direction: CGFloat = 1
        var reset: (() -> Void)?
        private var startSize: CGFloat?
        private var startCoordinate: CGFloat = 0
        private var lastResizeTime: TimeInterval = 0
        private var lastRequestedSize: CGFloat?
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

        private var resizeCursor: NSCursor { axis == .horizontal ? .resizeLeftRight : .resizeUpDown }

        private func coordinate(of event: NSEvent) -> CGFloat {
            axis == .horizontal ? event.locationInWindow.x : event.locationInWindow.y
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: resizeCursor)
        }

        override func cursorUpdate(with event: NSEvent) { resizeCursor.set() }

        override func mouseEntered(with event: NSEvent) {
            hovered = true; needsDisplay = true; resizeCursor.set()
        }

        override func mouseExited(with event: NSEvent) {
            hovered = false; needsDisplay = true
            if startSize == nil { NSCursor.arrow.set() }
        }

        override func draw(_ dirtyRect: NSRect) {
            let gripRect = axis == .horizontal
                ? NSRect(x: bounds.midX - 1, y: bounds.midY - 20, width: 2, height: 40)
                : NSRect(x: bounds.midX - 20, y: bounds.midY - 1, width: 40, height: 2)
            let grip = NSBezierPath(roundedRect: gripRect, xRadius: 1, yRadius: 1)
            if hovered || startSize != nil {
                NSColor(srgbRed: 0.13, green: 0.90, blue: 0.63, alpha: 1).setFill()
            } else { NSColor(srgbRed: 0.16, green: 0.18, blue: 0.21, alpha: 1).setFill() }
            grip.fill()
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { reset?(); return }
            startSize = renderedSize
            startCoordinate = coordinate(of: event)
            lastResizeTime = 0
            lastRequestedSize = nil
            resizeCursor.set()
            needsDisplay = true
        }

        override func mouseDragged(with event: NSEvent) {
            guard let startSize else { return }
            let requested = startSize + (coordinate(of: event) - startCoordinate) * direction
            lastRequestedSize = requested
            // Pointer events can arrive much faster than frames are displayed.
            // Re-layout at most 60 times per second and commit the final value on mouse-up.
            guard event.timestamp - lastResizeTime >= 1.0 / 60.0 else { return }
            lastResizeTime = event.timestamp
            resize?(requested)
        }

        override func mouseUp(with event: NSEvent) {
            if let lastRequestedSize { finishResize?(lastRequestedSize) }
            lastRequestedSize = nil
            startSize = nil; needsDisplay = true
            if !hovered { NSCursor.arrow.set() }
        }
    }
}
