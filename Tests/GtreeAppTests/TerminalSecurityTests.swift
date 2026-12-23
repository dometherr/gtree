import AppKit
import Foundation
import Testing
@preconcurrency import SwiftTerm
@testable import Gtree

@MainActor
struct TerminalSecurityTests {
    @Test func deniesClipboardRequestsFromTerminalOutput() {
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 640, height: 240))
        let delegate = TerminalOutputDelegate(view: view)
        view.terminalDelegate = delegate

        #expect(view.terminalDelegate?.clipboardRead(source: view) == nil)

        // Feed an OSC 52 write containing a harmless marker. The system
        // pasteboard must remain untouched by terminal output.
        let changeCount = NSPasteboard.general.changeCount
        let encoded = Data("Gtree security test".utf8).base64EncodedString()
        view.feed(text: "\u{1B}]52;c;\(encoded)\u{07}")
        #expect(NSPasteboard.general.changeCount == changeCount)
    }
}
