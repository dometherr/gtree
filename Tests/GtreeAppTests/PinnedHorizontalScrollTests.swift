import AppKit
import Testing
@testable import Gtree

@MainActor
struct PinnedHorizontalScrollTests {
    @Test func pinnedBarsFollowAndControlIndependentDocuments() {
        let before = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let after = NSScrollView(frame: before.frame)
        before.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 200))
        after.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 1_200, height: 200))
        let beforeController = PinnedHorizontalScroll()
        let afterController = PinnedHorizontalScroll()
        let beforeBar = NSScroller(frame: NSRect(x: 0, y: 0, width: 300, height: 12))
        let afterBar = NSScroller(frame: beforeBar.frame)
        beforeController.attach(to: before)
        afterController.attach(to: after)
        beforeController.attach(bar: beforeBar)
        afterController.attach(bar: afterBar)

        #expect(beforeBar.isEnabled)
        #expect(abs(beforeBar.knobProportion - 1.0 / 3.0) < 0.01)
        #expect(abs(afterBar.knobProportion - 0.25) < 0.01)
        beforeBar.doubleValue = 0.5
        // Exercise the same action as a native drag without requiring an
        // application event dispatcher in the headless test process.
        beforeController.scrollFromBar(beforeBar)
        #expect(abs(before.contentView.bounds.minX - 300) < 1)
        #expect(after.contentView.bounds.minX == 0)

        after.contentView.scroll(to: NSPoint(x: 450, y: 0))
        #expect(abs(afterBar.doubleValue - 0.5) < 0.01)
        #expect(abs(beforeBar.doubleValue - 0.5) < 0.01)

        after.documentView?.frame.size.width = 300
        #expect(!afterBar.isEnabled)
        #expect(afterBar.knobProportion == 1)
    }
}
