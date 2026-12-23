import Testing
@testable import Gtree
@testable import GtreeCore

struct HistoryPresentationTests {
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
