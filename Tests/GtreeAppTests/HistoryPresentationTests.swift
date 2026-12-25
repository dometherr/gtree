import AppKit
import Testing
@testable import Gtree
@testable import GtreeCore

struct HistoryPresentationTests {
    @Test func rebaseInspectorSplitClampsWidthsAndKeepsThePreferredSize() {
        let regular = RebaseInspectorSplit(workspaceWidth: 1_420, preferredWidth: nil)
        #expect(regular.width == 675)
        #expect(RebaseInspectorSplit(workspaceWidth: 1_420, preferredWidth: 610).width == 610)
        #expect(RebaseInspectorSplit(workspaceWidth: 1_100, preferredWidth: 610).width == 610)
        #expect(RebaseInspectorSplit(workspaceWidth: 1_030, preferredWidth: 610).width == 548)
        #expect(RebaseInspectorSplit(workspaceWidth: 1_030, preferredWidth: 300).width == 390)
        #expect(RebaseInspectorSplit(workspaceWidth: 1_420, preferredWidth: nil).width == regular.defaultWidth)
    }

    @MainActor @Test func rebaseRowDragLeavesTheControlHitRegionsOpen() {
        let row = NSView(frame: NSRect(x: 0, y: 0, width: 490, height: 65))
        let drag = RebaseRowDragSource.Handle(frame: NSRect(x: 10, y: 8, width: 470, height: 46))
        row.addSubview(drag)
        drag.updateExclusions([
            CGRect(x: 315, y: 5, width: 30, height: 30),
            CGRect(x: 352, y: 8, width: 72, height: 30),
            CGRect(x: 430, y: 8, width: 30, height: 30)
        ])

        #expect(drag.hitTest(NSPoint(x: 80, y: 30)) === drag)
        #expect(drag.hitTest(NSPoint(x: 357, y: 30)) === drag)
        #expect(drag.hitTest(NSPoint(x: 475, y: 30)) === drag)
        #expect(drag.hitTest(NSPoint(x: 330, y: 30)) == nil)
        #expect(drag.hitTest(NSPoint(x: 385, y: 30)) == nil)
        #expect(drag.hitTest(NSPoint(x: 450, y: 30)) == nil)

        drag.updateTrackingAreas()
        let tracking = drag.trackingAreas
        #expect(tracking.allSatisfy { drag.bounds.contains($0.rect) })
        #expect(tracking.contains { $0.rect.contains(NSPoint(x: 70, y: 22)) && $0.options.contains(.mouseMoved) })
        #expect(tracking.contains { $0.rect.contains(NSPoint(x: 347, y: 22)) && $0.options.contains(.cursorUpdate) })
        #expect(!tracking.contains { $0.rect.contains(NSPoint(x: 375, y: 22)) })
    }

    @Test func filteredHistoryKeepsGraphAlignedAndInvalidatesChangedInputs() {
        func commit(_ id: String, parents: [String], subject: String) -> Commit {
            Commit(id: id, parents: parents, author: "Canopy", email: "", date: nil, subject: subject, refs: [])
        }
        let commits = [
            commit("merge", parents: ["main", "feature"], subject: "Merge feature"),
            commit("main", parents: ["root"], subject: "Main work"),
            commit("feature", parents: ["root"], subject: "Feature work"),
            commit("root", parents: [], subject: "Initial")
        ]

        let history = HistoryPresentation(commits: commits, referenceCommit: "feature", query: "")
        #expect(history.commits.map(\.id) == ["feature", "root"])
        #expect(history.rows.count == history.commits.count)
        #expect(history.matches(commits: commits, referenceCommit: "feature", query: ""))
        #expect(!history.matches(commits: commits, referenceCommit: "main", query: ""))
        #expect(!history.matches(commits: commits, referenceCommit: "feature", query: "Work"))
        #expect(!history.matches(commits: Array(commits.dropFirst()), referenceCommit: "feature", query: ""))

        let searched = HistoryPresentation(commits: commits, referenceCommit: "feature", query: "WORK")
        #expect(searched.commits.map(\.id) == ["feature"])
        #expect(searched.rows.count == 1)
    }
}
