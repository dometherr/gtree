import AppKit
import SwiftUI
import WebKit

/// A native scroller with the workspace's subdued visual thumb and unchanged hit target.
@MainActor
final class WorkspaceScroller: NSScroller {
    static let thumbThickness: CGFloat = 5
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    static func thumbRect(_ rect: NSRect, horizontal: Bool) -> NSRect {
        if horizontal {
            let thickness = min(thumbThickness, rect.height)
            return NSRect(x: rect.minX, y: rect.midY - thickness / 2, width: rect.width, height: thickness)
        }
        let thickness = min(thumbThickness, rect.width)
        return NSRect(x: rect.midX - thickness / 2, y: rect.minY, width: thickness, height: rect.height)
    }

    override func drawKnob() {
        let rect = rect(for: .knob)
        guard isEnabled, !rect.isEmpty else { return }
        let thumb = Self.thumbRect(rect, horizontal: bounds.width > bounds.height)
        NSColor(srgbRed: 0.28, green: 0.30, blue: 0.34, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: thumb, xRadius: 2.5, yRadius: 2.5).fill()
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight: Bool) {
        guard scrollerStyle == .legacy else { return }
        NSColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 0.12).setFill()
        slotRect.fill()
    }
}

/// Apply a consistent compact scrollbar appearance without changing scroll semantics.
@MainActor
enum WorkspaceScrollbars {
    static let controlSize: NSControl.ControlSize = .mini
    private static var pendingWindows = Set<ObjectIdentifier>()

    static func configureWindow(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        guard pendingWindows.insert(id).inserted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) { [weak window] in
            pendingWindows.remove(id)
            if let root = window?.contentView { configureTree(root) }
        }
    }

    @discardableResult
    static func configure(_ scroller: NSScroller) -> Bool {
        let sizeChanged = scroller.controlSize != controlSize
        if sizeChanged { scroller.controlSize = controlSize }
        if scroller.knobStyle != .dark { scroller.knobStyle = .dark }
        return sizeChanged
    }

    static func configure(_ scroll: NSScrollView) {
        var changed = false
        if let old = scroll.verticalScroller, scroll.hasVerticalScroller {
            if !(old is WorkspaceScroller) {
                scroll.verticalScroller = replacement(for: old)
                changed = true
            }
            if let scroller = scroll.verticalScroller, configure(scroller) { changed = true }
        }
        if let old = scroll.horizontalScroller, scroll.hasHorizontalScroller {
            if !(old is WorkspaceScroller) {
                scroll.horizontalScroller = replacement(for: old)
                changed = true
            }
            if let scroller = scroll.horizontalScroller, configure(scroller) { changed = true }
        }
        if changed { scroll.tile() }
    }

    private static func replacement(for old: NSScroller) -> WorkspaceScroller {
        let scroller = WorkspaceScroller(frame: old.frame)
        scroller.scrollerStyle = old.scrollerStyle
        scroller.controlSize = controlSize
        scroller.knobStyle = .dark
        scroller.isEnabled = old.isEnabled
        scroller.doubleValue = old.doubleValue
        scroller.knobProportion = old.knobProportion
        scroller.target = old.target
        scroller.action = old.action
        return scroller
    }

    static func configureTree(_ view: NSView) {
        // WebKit owns its document scrollbars; preview.css styles them directly.
        if view is WKWebView { return }
        if let scroll = view as? NSScrollView { configure(scroll) }
        if let scroller = view as? NSScroller { configure(scroller) }
        for subview in view.subviews { configureTree(subview) }
    }
}

extension View {
    /// The anchor handles both scroll content and controls whose native scroll
    /// view is a sibling, such as TextEditor and SwiftUI popovers.
    func compactScrollbars() -> some View {
        background(WorkspaceScrollbarAnchor().frame(width: 0, height: 0))
    }
}

private struct WorkspaceScrollbarAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func updateNSView(_ view: AnchorView, context: Context) { view.scheduleConfiguration() }

    final class AnchorView: NSView {
        private var configurationScheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleConfiguration()
        }

        func scheduleConfiguration() {
            guard !configurationScheduled else { return }
            configurationScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                configurationScheduled = false
                if let scroll = enclosingScrollView { WorkspaceScrollbars.configure(scroll) }
                else if let window { WorkspaceScrollbars.configureWindow(window) }
            }
        }
    }
}
