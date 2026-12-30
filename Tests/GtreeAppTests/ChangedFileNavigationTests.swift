import Testing
@testable import Gtree
@testable import GtreeCore

struct ChangedFileNavigationTests {
    @Test func commitInspectorGivesFilesMoreSpaceAsItWidens() throws {
        #expect(ReadOnlyCommitInspector.fileListWidth(in: 549) == nil)
        let split = try #require(ReadOnlyCommitInspector.fileListWidth(in: 550))
        #expect(split > 220)
        #expect(550 - split - 9 >= 310)
        let wider = try #require(ReadOnlyCommitInspector.fileListWidth(in: 700))
        #expect(wider > split)
        #expect(ReadOnlyCommitInspector.fileListWidth(in: 1000) == 320)
    }

    @Test func filtersFullPathsAndKeepsTheirAncestorFolders() {
        let files = [
            CommitFile(path: "README.md", status: "M", original: nil),
            CommitFile(path: "Sources/Navigation.swift", status: "M", original: nil),
            CommitFile(path: "Sources/Views/Detail/Navigation.swift", status: "A", original: nil),
            CommitFile(path: "Tests/NavigationTests.swift", status: "R", original: "Tests/OldTests.swift")
        ]

        let filtered = ChangedFileNavigation.filtered(files, path: \.path, query: " SOURCES ")
        #expect(filtered.map(\.path) == ["Sources/Navigation.swift", "Sources/Views/Detail/Navigation.swift"])
        let rows = ChangedFileTreeRow.visibleRows(files, path: \.path, collapsedFolders: [])
        #expect(rows.map(\.id) == [
            .folder("Sources"), .folder("Sources/Views"), .folder("Sources/Views/Detail"),
            .file(files[2].id), .file(files[1].id), .folder("Tests"), .file(files[3].id), .file(files[0].id)
        ])
        #expect(rows.map(depth) == [0, 1, 2, 3, 1, 0, 1, 0])
        #expect(ChangedFileTreeRow.visibleRows(filtered, path: \.path, collapsedFolders: []).map(\.id) ==
                Array(rows.prefix(5)).map(\.id))
        let collapsed = ChangedFileTreeRow.visibleRows(files, path: \.path, collapsedFolders: ["Sources/Views"])
        #expect(collapsed.map(\.id) == [
            .folder("Sources"), .folder("Sources/Views"), .file(files[1].id),
            .folder("Tests"), .file(files[3].id), .file(files[0].id)
        ])
        if case .file(let renamed, _) = collapsed[4] {
            #expect(renamed.original == "Tests/OldTests.swift")
        }
        #expect(ChangedFileNavigation.filtered(files, path: \.path, query: "missing").isEmpty)
        #expect(ChangedFileNavigation.filtered(files, path: \.path, query: " ") == files)
    }

    private func depth(_ row: ChangedFileTreeRow<CommitFile>) -> Int {
        switch row {
        case .folder(_, let depth), .file(_, let depth): depth
        }
    }

    @Test func distinguishesAReplacedFileFromTheFolderAtTheSamePath() {
        let removed = CommitFile(path: "Docs", status: "D", original: nil)
        let added = CommitFile(path: "Docs/\u{301}notes.md", status: "A", original: nil)
        let rows = ChangedFileTreeRow.visibleRows([removed, added], path: \.path, collapsedFolders: [])
        #expect(rows.map(\.id) == [.folder("Docs"), .file(added.id), .file(removed.id)])
        #expect(rows.map(depth) == [0, 1, 0])
    }

    @Test func keepsHostedRemovalAndRenameStatusesDistinct() {
        #expect(ChangedFileNavigation.hostedStatus("removed") == "D")
        #expect(ChangedFileNavigation.hostedStatus("deleted") == "D")
        #expect(ChangedFileNavigation.hostedStatus("renamed") == "R")
        #expect(ChangedFileNavigation.hostedStatus("added") == "A")
    }
}
