import AppKit
import SwiftUI

extension View {
    func iconAction(_ action: String, unavailableReason: String? = nil, accessibilityLabel: String? = nil) -> some View {
        modifier(IconActionModifier(action: action, unavailableReason: unavailableReason,
                                    label: accessibilityLabel ?? action))
    }
}

private struct IconActionModifier: ViewModifier {
    let action: String
    let unavailableReason: String?
    let label: String
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        let detail = enabled ? nil : unavailableReason
        content
            .focused($focused)
            .accessibilityLabel(Text(verbatim: label))
            .background {
                TooltipTracking(text: detail.map { action + " · " + $0 } ?? action,
                                enabled: enabled, focused: focused)
                    .accessibilityHidden(true)
            }
    }
}

private struct TooltipTracking: NSViewRepresentable {
    let text: String
    let enabled: Bool
    let focused: Bool

    func makeNSView(context: Context) -> TooltipAnchor {
        TooltipAnchor()
    }

    func updateNSView(_ view: TooltipAnchor, context: Context) {
        view.update(text: text, enabled: enabled, focused: focused)
    }

    static func dismantleNSView(_ view: TooltipAnchor, coordinator: ()) {
        view.hideAndRestoreCursor()
    }
}

@MainActor
private final class TooltipAnchor: NSView {
    private static weak var active: TooltipAnchor?
    private var tracker: NSTrackingArea?
    private var hovering = false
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
        let newTracker = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .cursorUpdate],
                                        owner: self)
        tracker = newTracker
        addTrackingArea(newTracker)
        if visibleRect.isEmpty { hideAndRestoreCursor() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window { NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window) }
        hideAndRestoreCursor()
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(parentResigned),
                                                   name: NSWindow.didResignKeyNotification, object: newWindow)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        (enabled ? NSCursor.pointingHand : NSCursor.arrow).set()
        schedule()
    }

    override func mouseExited(with event: NSEvent) { hideAndRestoreCursor() }

    override func cursorUpdate(with event: NSEvent) {
        (enabled ? NSCursor.pointingHand : NSCursor.arrow).set()
    }

    func update(text: String, enabled: Bool, focused: Bool) {
        let changedText = text != self.text
        let changedEnabled = enabled != self.enabled
        let gainedFocus = focused && !self.focused
        let lostFocus = !focused && self.focused
        self.text = text
        self.enabled = enabled
        self.focused = focused
        if hovering && changedEnabled { (enabled ? NSCursor.pointingHand : NSCursor.arrow).set() }
        if lostFocus { dismiss() }
        if gainedFocus || ((changedText || changedEnabled) && hovering) { schedule() }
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
        let anchor = parent.convertToScreen(convert(bounds, to: nil))
        let available = parent.frame.intersection(screen.visibleFrame).insetBy(dx: 5, dy: 5)
        let size = host.fittingSize
        guard size.width > 0, size.height > 0, available.width >= size.width, available.height >= size.height else { dismiss(); return }
        let below = anchor.minY - size.height - 5
        let y = below >= available.minY ? below : anchor.maxY + 5
        let origin = NSPoint(x: min(max(anchor.midX - size.width / 2, available.minX), available.maxX - size.width),
                             y: min(max(y, available.minY), available.maxY - size.height))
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

    @objc private func parentResigned() { hideAndRestoreCursor() }

    func hideAndRestoreCursor() {
        if hovering && NSCursor.current == .pointingHand { NSCursor.arrow.set() }
        hovering = false
        dismiss()
    }
}
