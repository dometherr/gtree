import AppKit
import SwiftUI

/// Connect a native scrollbar at the viewport edge to a horizontally
/// scrolling document. The bar follows trackpad scrolling and resizing.
@MainActor
final class PinnedHorizontalScroll: NSObject {
    static var height: CGFloat { NSScroller.scrollerWidth(for: WorkspaceScrollbars.controlSize, scrollerStyle: .legacy) }

    private weak var scrollView: NSScrollView?
    private weak var documentView: NSView?
    private weak var scroller: NSScroller?

    func attach(to scroll: NSScrollView) {
        if scrollView !== scroll || documentView !== scroll.documentView {
            NotificationCenter.default.removeObserver(self)
            scrollView = scroll
            documentView = scroll.documentView
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            documentView?.postsFrameChangedNotifications = true
            let notifications = NotificationCenter.default
            notifications.addObserver(self, selector: #selector(geometryChanged),
                                      name: NSView.boundsDidChangeNotification, object: clip)
            notifications.addObserver(self, selector: #selector(geometryChanged),
                                      name: NSView.frameDidChangeNotification, object: clip)
            if let documentView {
                notifications.addObserver(self, selector: #selector(geometryChanged),
                                          name: NSView.frameDidChangeNotification, object: documentView)
            }
        }
        synchronize()
    }

    func attach(bar: NSScroller) {
        scroller = bar
        bar.target = self
        bar.action = #selector(scrollFromBar(_:))
        synchronize()
    }

    func detach(from scroll: NSScrollView) {
        guard scrollView === scroll else { return }
        NotificationCenter.default.removeObserver(self)
        scrollView = nil
        documentView = nil
        synchronize()
    }

    func detach(bar: NSScroller) {
        guard scroller === bar else { return }
        bar.target = nil
        bar.action = nil
        scroller = nil
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func geometryChanged(_ notification: Notification) { synchronize() }

    private func synchronize() {
        guard let scroller else { return }
        guard let clip = scrollView?.contentView, clip.bounds.width > 0 else {
            scroller.isEnabled = false
            scroller.knobProportion = 1
            scroller.doubleValue = 0
            return
        }
        let document = clip.documentRect
        let visible = clip.bounds
        let travel = max(0, document.width - visible.width)
        scroller.isEnabled = travel > 0
        scroller.knobProportion = min(1, visible.width / max(visible.width, document.width))
        scroller.doubleValue = travel > 0 ? min(1, max(0, (visible.minX - document.minX) / travel)) : 0
    }

    @objc private func scrollFromBar(_ bar: NSScroller) {
        guard let scroll = scrollView else { return }
        let clip = scroll.contentView
        let document = clip.documentRect
        let visible = clip.bounds
        let travel = max(0, document.width - visible.width)
        let lineIncrement: CGFloat = 40
        let pageIncrement = max(lineIncrement, visible.width - lineIncrement)
        let x: CGFloat
        switch bar.hitPart {
        case .decrementLine: x = visible.minX - lineIncrement
        case .incrementLine: x = visible.minX + lineIncrement
        case .decrementPage: x = visible.minX - pageIncrement
        case .incrementPage: x = visible.minX + pageIncrement
        default: x = document.minX + bar.doubleValue * travel
        }
        let clamped = min(document.minX + travel, max(document.minX, x))
        clip.scroll(to: NSPoint(x: clamped, y: visible.minY))
        scroll.reflectScrolledClipView(clip)
        synchronize()
    }
}

struct PinnedHorizontalScroller: NSViewRepresentable {
    let controller: PinnedHorizontalScroll
    let label: String

    func makeCoordinator() -> PinnedHorizontalScroll { controller }

    func makeNSView(context: Context) -> NSScroller {
        let bar = NSScroller(frame: NSRect(x: 0, y: 0, width: 100, height: PinnedHorizontalScroll.height))
        bar.scrollerStyle = .legacy
        WorkspaceScrollbars.configure(bar)
        bar.setAccessibilityLabel(label)
        controller.attach(bar: bar)
        return bar
    }

    func updateNSView(_ bar: NSScroller, context: Context) {
        controller.attach(bar: bar)
    }

    static func dismantleNSView(_ bar: NSScroller, coordinator: PinnedHorizontalScroll) {
        coordinator.detach(bar: bar)
    }
}

struct PinnedScrollAttachment: NSViewRepresentable {
    let controller: PinnedHorizontalScroll

    func makeNSView(context: Context) -> AttachmentView {
        AttachmentView(controller: controller)
    }

    func updateNSView(_ view: AttachmentView, context: Context) { view.connect() }

    static func dismantleNSView(_ view: AttachmentView, coordinator: ()) { view.disconnect() }

    final class AttachmentView: NSView {
        private let controller: PinnedHorizontalScroll
        private weak var attachedScroll: NSScrollView?

        init(controller: PinnedHorizontalScroll) {
            self.controller = controller
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { disconnect() } else { connect() }
        }

        func connect() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let scroll = enclosingScrollView, window != nil else { return }
                attachedScroll = scroll
                controller.attach(to: scroll)
            }
        }

        func disconnect() {
            if let attachedScroll { controller.detach(from: attachedScroll) }
            attachedScroll = nil
        }
    }
}
