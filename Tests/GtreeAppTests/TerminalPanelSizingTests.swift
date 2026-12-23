import Testing
@testable import Gtree

struct TerminalPanelSizingTests {
    @Test func terminalHeightAdaptsToWindowSize() {
        #expect(TerminalPanelSizing.height(238, in: 1_000, overviewVisible: true) == 238)
        #expect(TerminalPanelSizing.height(20, in: 1_000, overviewVisible: true) == 126)
        #expect(TerminalPanelSizing.height(900, in: 1_000, overviewVisible: true) == 580)
        #expect(TerminalPanelSizing.height(650, in: 560, overviewVisible: true) == 140)
        #expect(TerminalPanelSizing.height(650, in: 1_000, overviewVisible: true) == 580)
        #expect(TerminalPanelSizing.height(650, in: 560, overviewVisible: false) == 235)
        #expect(TerminalPanelSizing.height(650, in: 1_000, overviewVisible: false) == 650)
    }
}
