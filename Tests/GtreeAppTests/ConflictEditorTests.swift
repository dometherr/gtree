import Foundation
import Testing
@testable import Gtree

struct ConflictEditorTests {
    @Test func highlightsExclusiveMatchingChangesWithoutMarkingEditsOrCommonLines() {
        let matches = ConflictLineMatches(base: "context\nold\n \n",
                                          current: "context\nfrom current\n \n",
                                          incoming: "context\nfrom incoming\n  \n")
        #expect(matches.current == [1])
        #expect(matches.incoming == [1, 2])
        #expect(matches.inResult("context\nfrom current\nmanual edit\n  \n") == [1: .current, 3: .incoming])
        let shared = ConflictLineMatches(base: "old\n", current: "shared\n", incoming: "shared\n")
        #expect(shared.inResult("shared\n").isEmpty)
    }

    @Test func highlightsOnlyWithinTheBoundedComparison() {
        let large = String(repeating: "line\n", count: 3_000)
        let matches = ConflictLineMatches(base: "old", current: large, incoming: "incoming")
        #expect(matches.isLimited)
        #expect(matches.inResult("incoming").isEmpty)
    }

    @Test func editorRowsKeepExactUTF16OffsetsAndTheTerminalEmptyLine() {
        let rows = ConflictResultEditor.Coordinator.rows(in: "🧪\r\n  text\n")
        #expect(rows.map(\.range) == [NSRange(location: 0, length: 4), NSRange(location: 4, length: 7),
                                     NSRange(location: 11, length: 0)])
        #expect(rows.map(\.line.newNumber) == [1, 2, 3])
        #expect(rows.first?.line.text == "🧪\r")
    }
}
