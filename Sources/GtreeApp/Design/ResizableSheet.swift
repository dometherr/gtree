import AppKit
import SwiftUI

struct ResizableSheet: NSViewRepresentable {
    let minimum: NSSize
    var initial: NSSize? = nil
    var initialParentWidthFraction: CGFloat? = nil

    func makeNSView(context: Context) -> Anchor {
        Anchor(minimum: minimum, initial: initial, initialParentWidthFraction: initialParentWidthFraction)
    }

    func updateNSView(_ view: Anchor, context: Context) {}

    final class Anchor: NSView {
        private let minimum: NSSize
        private let initial: NSSize?
        private let initialParentWidthFraction: CGFloat?
        private weak var configuredWindow: NSWindow?
        private var correctingSize = false

        init(minimum: NSSize, initial: NSSize?, initialParentWidthFraction: CGFloat?) {
            self.minimum = minimum
            self.initial = initial
            self.initialParentWidthFraction = initialParentWidthFraction
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let configuredWindow {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification,
                                                          object: configuredWindow)
            }
            configuredWindow = nil
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, window.isSheet, configuredWindow !== window else { return }
                configuredWindow = window
                window.styleMask.insert(.resizable)
                let available = (window.sheetParent?.screen ?? window.screen)?.visibleFrame.insetBy(dx: 20, dy: 28).size
                let minimum = clamped(minimum, to: available)
                window.contentMinSize = minimum
                window.contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
                if var initial {
                    if let fraction = initialParentWidthFraction, let parentWidth = window.sheetParent?.contentView?.bounds.width {
                        initial.width = max(initial.width, parentWidth * fraction)
                    }
                    window.setContentSize(clamped(initial, to: available))
                    NotificationCenter.default.addObserver(self, selector: #selector(keepContentVisible),
                                                           name: NSWindow.didResizeNotification, object: window)
                }
            }
        }

        @objc private func keepContentVisible() {
            guard !correctingSize, let window = configuredWindow else { return }
            let available = window.screen?.visibleFrame.insetBy(dx: 20, dy: 28).size
            let lowerBound = clamped(minimum, to: available)
            let size = window.contentRect(forFrameRect: window.frame).size
            guard size.width < lowerBound.width || size.height < lowerBound.height else { return }
            correctingSize = true
            defer { correctingSize = false }
            window.contentMinSize = lowerBound
            window.setContentSize(NSSize(width: max(size.width, lowerBound.width),
                                         height: max(size.height, lowerBound.height)))
        }

        private func clamped(_ size: NSSize, to available: NSSize?) -> NSSize {
            guard let available else { return size }
            return NSSize(width: min(size.width, available.width), height: min(size.height, available.height))
        }
    }
}
