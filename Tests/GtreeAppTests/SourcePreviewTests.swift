import AppKit
import GtreeCore
import Testing
@testable import Gtree

@MainActor
struct SourcePreviewTests {
    @Test func sourceStorageContainsOnlyTheExactFileText() {
        let contents = "let emoji = \"🌿\"\n\n\tprint(emoji)\n"
        let lines = contents.components(separatedBy: "\n").enumerated().map {
            DiffLine(id: $0.offset, text: $0.element, oldNumber: nil, newNumber: $0.offset + 1, kind: .context)
        }
        let rendered = NativeDiffEditor.render(lines, source: true, syntax: .swift)
        #expect(rendered.text.string == contents)
        #expect(rendered.ranges.last?.range.length == 0)

        let editor = DiffTextView()
        editor.source = true
        editor.lineRanges = rendered.ranges
        editor.string = rendered.text.string
        editor.setSelectedRange(NSRange(location: 0, length: rendered.text.length))
        #expect(editor.selectedLineIDs() == [0, 1, 2])
        let noTrailingNewline = Array(lines.dropLast())
        #expect(NativeDiffEditor.render(noTrailingNewline, source: true, syntax: .swift).text.string == String(contents.dropLast()))
    }
}
