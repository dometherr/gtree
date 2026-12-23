import Testing
@testable import Gtree
@testable import GtreeCore

struct ChangedFileNavigationTests {
    @Test func filtersFullPathsAndPreservesRootAndFolderGrouping() {
        let files = [
            CommitFile(path: "README.md", status: "M", original: nil),
            CommitFile(path: "Sources/Navigation.swift", status: "M", original: nil),
            CommitFile(path: "Sources/Views/Navigation.swift", status: "A", original: nil),
            CommitFile(path: "Tests/NavigationTests.swift", status: "R", original: "Tests/OldTests.swift")
        ]

        let filtered = ChangedFileNavigation.filtered(files, path: \.path, query: " SOURCES ")
        #expect(filtered.map(\.path) == ["Sources/Navigation.swift", "Sources/Views/Navigation.swift"])
        let roots = ChangedFileNavigation.folders(files, path: \.path)
        #expect(roots["/"]?.map(\.path) == ["README.md"])
        #expect(roots["Sources"]?.map(\.path) == ["Sources/Navigation.swift"])
        #expect(roots["Sources/Views"]?.map(\.path) == ["Sources/Views/Navigation.swift"])
        #expect(roots["Tests"]?.first?.original == "Tests/OldTests.swift")
        #expect(ChangedFileNavigation.filtered(files, path: \.path, query: "missing").isEmpty)
        #expect(ChangedFileNavigation.filtered(files, path: \.path, query: " ") == files)
    }

    @Test func keepsHostedRemovalAndRenameStatusesDistinct() {
        #expect(ChangedFileNavigation.hostedStatus("removed") == "D")
        #expect(ChangedFileNavigation.hostedStatus("deleted") == "D")
        #expect(ChangedFileNavigation.hostedStatus("renamed") == "R")
        #expect(ChangedFileNavigation.hostedStatus("added") == "A")
    }
}
