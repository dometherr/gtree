import AppKit
import Testing
@testable import Gtree

@MainActor
struct WorkspaceScrollbarTests {
    @Test func compactStylePreservesNativeScrollBehavior() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        scroll.scrollerStyle = .legacy
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        WorkspaceScrollbars.configure(scroll)

        #expect(scroll.verticalScroller?.controlSize == .mini)
        #expect(scroll.horizontalScroller?.controlSize == .mini)
        #expect(scroll.scrollerStyle == .legacy)
        #expect(scroll.hasVerticalScroller && scroll.hasHorizontalScroller)
    }
}
