import AppKit
import SwiftUI

extension View {
    func iconAction(_ action: String, unavailableReason: String? = nil, accessibilityLabel: String? = nil,
                    managesCursor: Bool = true) -> some View {
        modifier(IconActionModifier(action: action, unavailableReason: unavailableReason,
                                    label: accessibilityLabel ?? action, managesCursor: managesCursor))
    }
}

private struct IconActionModifier: ViewModifier {
    let action: String
    let unavailableReason: String?
    let label: String
    let managesCursor: Bool
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool
    @State private var pointerInside = false

    func body(content: Content) -> some View {
        let detail = enabled ? nil : unavailableReason
        content
            .focused($focused)
            .accessibilityLabel(Text(verbatim: label))
            .onHover { pointerInside = $0 }
            .overlay {
                GeometryReader { control in
                    TooltipTracking(text: detail.map { action + " · " + $0 } ?? action,
                                    enabled: enabled, focused: focused, pointerInside: pointerInside, managesCursor: managesCursor)
                        .frame(width: control.size.width, height: control.size.height)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

private struct TooltipTracking: NSViewRepresentable {
    let text: String
    let enabled: Bool
    let focused: Bool
    let pointerInside: Bool
    let managesCursor: Bool

    func makeNSView(context: Context) -> TooltipAnchor {
        let anchor = TooltipAnchor()
        anchor.managesCursor = managesCursor
        return anchor
    }

    func updateNSView(_ view: TooltipAnchor, context: Context) {
        view.update(text: text, enabled: enabled, focused: focused, pointerInside: pointerInside)
    }

    static func dismantleNSView(_ view: TooltipAnchor, coordinator: ()) {
        view.hideAndRestoreCursor()
    }
}

@MainActor
final class TooltipAnchor: NSView {
    var managesCursor = true
    var placementRect: NSRect?
    private static weak var active: TooltipAnchor?
    private var tracker: NSTrackingArea?
    private var hovering = false
    private var swiftUIHover = false
    private var focused = false
    private var enabled = true
    private var text = ""
    private var pending: Task<Void, Never>?
    private var panel: NSPanel?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker) }
        let newTracker = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
                                        owner: self)
        tracker = newTracker
        addTrackingArea(newTracker)
        if visibleRect.isEmpty { hideAndRestoreCursor() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window { NotificationCenter.default.removeObserver(self, name: nil, object: window) }
        hideAndRestoreCursor()
        if let newWindow {
            for event in [NSWindow.didResignKeyNotification, NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(windowChanged),
                                                       name: event, object: newWindow)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseEntered(with event: NSEvent) { trackPointer(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { trackPointer(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { hideAndRestoreCursor() }

    func trackPointer(at location: NSPoint) {
        if bounds.intersection(visibleRect).contains(convert(location, from: nil)) {
            guard !hovering else { return }
            hovering = true
            updateCursor()
            schedule()
        } else if hovering {
            hideAndRestoreCursor()
        }
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    private func updateCursor() {
        if managesCursor { (enabled ? NSCursor.pointingHand : NSCursor.arrow).set() }
    }

    func update(text: String, enabled: Bool, focused: Bool, pointerInside: Bool) {
        let changedText = text != self.text
        let changedEnabled = enabled != self.enabled
        let gainedFocus = focused && !self.focused
        let lostFocus = !focused && self.focused
        self.text = text
        self.enabled = enabled
        self.focused = focused
        if hovering && changedEnabled { updateCursor() }
        if lostFocus { dismiss() }
        if pointerInside != swiftUIHover {
            swiftUIHover = pointerInside
            if pointerInside, let window { trackPointer(at: window.mouseLocationOutsideOfEventStream) }
            else if hovering { hideAndRestoreCursor() }
        }
        if gainedFocus || ((changedText || changedEnabled) && (hovering || focused)) { schedule() }
    }

    private func schedule() {
        Self.active?.dismiss()
        Self.active = self
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            self?.dismiss()
            return event
        }
        pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            self?.show()
        }
    }

    private func show() {
        guard let parent = window, parent.isKeyWindow, !visibleRect.isEmpty, hovering || focused,
              let screen = parent.screen else { dismiss(); return }
        let host = NSHostingView(rootView:
            Text(verbatim: text).font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border, lineWidth: 1))
                .frame(maxWidth: 280)
        )
        let control = bounds.intersection(visibleRect)
        guard focused || control.contains(convert(parent.mouseLocationOutsideOfEventStream, from: nil)) else {
            hideAndRestoreCursor()
            return
        }
        let anchor = parent.convertToScreen(convert(placementRect ?? control, to: nil))
        let available = parent.frame.intersection(screen.visibleFrame).insetBy(dx: 4, dy: 4)
        let size = host.fittingSize
        guard let origin = IconTooltipPlacement.origin(near: anchor, in: available, size: size) else {
            dismiss()
            return
        }
        let tooltip = NSPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        tooltip.isReleasedWhenClosed = false
        tooltip.isOpaque = false
        tooltip.backgroundColor = .clear
        tooltip.hasShadow = true
        tooltip.ignoresMouseEvents = true
        tooltip.setAccessibilityHidden(true)
        tooltip.contentView = host
        parent.addChildWindow(tooltip, ordered: .above)
        tooltip.orderFront(nil)
        panel = tooltip
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            self.panel = nil
        }
        if Self.active === self { Self.active = nil }
    }

    @objc private func windowChanged() { hideAndRestoreCursor() }

    func hideAndRestoreCursor() {
        if managesCursor && hovering && NSCursor.current == .pointingHand { NSCursor.arrow.set() }
        hovering = false
        dismiss()
    }
}

enum IconTooltipPlacement {
    static func origin(near anchor: NSRect, in available: NSRect, size: NSSize) -> NSPoint? {
        guard !anchor.isEmpty, size.width > 0, size.height > 0,
              available.width >= size.width, available.height >= size.height else { return nil }
        let gap: CGFloat = 3
        let below = anchor.minY - size.height - gap
        let y = below >= available.minY ? below : anchor.maxY + gap
        return NSPoint(x: min(max(anchor.midX - size.width / 2, available.minX), available.maxX - size.width),
                       y: min(max(y, available.minY), available.maxY - size.height))
    }
}
