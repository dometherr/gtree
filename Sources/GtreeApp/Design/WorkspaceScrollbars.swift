import AppKit
import SwiftUI

/// Match the compact native file-preview scrollbars throughout the workspace.
@MainActor
enum WorkspaceScrollbars {
    static let controlSize: NSControl.ControlSize = .mini

    @discardableResult
    static func configure(_ scroller: NSScroller) -> Bool {
        let sizeChanged = scroller.controlSize != controlSize
        if sizeChanged { scroller.controlSize = controlSize }
        if scroller.knobStyle != .light { scroller.knobStyle = .light }
        return sizeChanged
    }

    static func configure(_ scroll: NSScrollView) {
        let verticalChanged = scroll.verticalScroller.map { configure($0) } ?? false
        let horizontalChanged = scroll.horizontalScroller.map { configure($0) } ?? false
        if verticalChanged || horizontalChanged { scroll.tile() }
    }
}

extension View {
    /// Apply to the content of an existing SwiftUI ScrollView. Its AppKit
    /// scroller style (overlay or always visible) follows the system preference.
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
            }
        }
    }
}
