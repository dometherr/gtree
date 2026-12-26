import Testing
@testable import Gtree

struct ReviewPaneSelectionTests {
    @Test func startsEachNewRequestInDescription() {
        var selection = ReviewPaneSelection()
        #expect(selection.pane(for: 1) == .description)
        selection.open(1)
        selection.select(.diff, for: 1)
        #expect(selection.pane(for: 1) == .diff)
        #expect(selection.pane(for: 2) == .description)
        selection.open(2)
        selection.open(1)
        #expect(selection.pane(for: 1) == .description)
    }

    @Test(arguments: [ReviewPaneSelection.Pane.diff, .inspector])
    func preservesTheSelectedPaneOnRefresh(_ pane: ReviewPaneSelection.Pane) {
        var selection = ReviewPaneSelection()
        selection.open(1)
        selection.select(pane, for: 1)
        selection.open(nil)
        selection.open(1)
        #expect(selection.pane(for: 1) == pane)
    }
}
