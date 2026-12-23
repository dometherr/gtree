import Testing
@testable import Gtree

struct TerminalPanelSizingTests {
    @Test func terminalHeightAdaptsToWindowSize() {
        #expect(TerminalPanelSizing.height(238, in: 1_000) == 238)
        #expect(TerminalPanelSizing.height(20, in: 1_000) == 126)
        #expect(TerminalPanelSizing.height(900, in: 1_000) == 650)
        #expect(TerminalPanelSizing.height(650, in: 560) == 235)
        #expect(TerminalPanelSizing.height(650, in: 1_000) == 650)
    }
}
