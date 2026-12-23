import AppKit
import Testing
@testable import Gtree

@MainActor
struct WorkspaceScrollbarTests {
    @Test func thinThumbKeepsItsNativeTrackLength() {
        let vertical = WorkspaceScroller.thumbRect(NSRect(x: 0, y: 10, width: 12, height: 80), horizontal: false)
        let horizontal = WorkspaceScroller.thumbRect(NSRect(x: 10, y: 0, width: 80, height: 12), horizontal: true)
        #expect(vertical.width == 5 && vertical.height == 80 && vertical.midX == 6)
        #expect(horizontal.height == 5 && horizontal.width == 80 && horizontal.midY == 6)
    }

    @Test func compactStylePreservesNativeScrollBehavior() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        scroll.scrollerStyle = .legacy
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        WorkspaceScrollbars.configure(scroll)

        #expect(scroll.verticalScroller?.controlSize == .mini)
        #expect(scroll.horizontalScroller?.controlSize == .mini)
        #expect(scroll.verticalScroller is WorkspaceScroller && scroll.horizontalScroller is WorkspaceScroller)
        #expect(scroll.verticalScroller?.knobStyle == .dark && scroll.horizontalScroller?.knobStyle == .dark)
        #expect(scroll.scrollerStyle == .legacy)
        #expect(scroll.hasVerticalScroller && scroll.hasHorizontalScroller)
    }
}
