import Testing
@testable import Gtree

@MainActor
struct BranchFileHistoryTests {
    @Test func revisitsEachFileWithItsOwnReadingPosition() {
        var history = BranchFileHistory()
        history.open("README.md", anchor: nil)
        history.current?.readingPosition.offset = 640
        history.open("docs/vision.md", anchor: "direction")
        history.current?.readingPosition.offset = 120

        history.goBack()
        #expect(history.current?.path == "README.md")
        #expect(history.current?.readingPosition.offset == 640)
        #expect(!history.canGoBack)
        #expect(history.canGoForward)

        history.goForward()
        #expect(history.current?.path == "docs/vision.md")
        #expect(history.current?.anchor == "direction")
        #expect(history.current?.readingPosition.offset == 120)
        #expect(!history.canGoForward)
    }

    @Test func sameFileKeepsForwardHistoryAndNewFileClearsIt() {
        var history = BranchFileHistory()
        history.open("README.md", anchor: nil)
        history.open("docs/vision.md", anchor: nil)
        history.goBack()
        history.open("README.md", anchor: "setup")
        #expect(!history.canGoBack)
        #expect(history.canGoForward)

        history.open("docs/notes.md", anchor: nil)
        #expect(!history.canGoForward)
        history.goBack()
        #expect(history.current?.anchor == "setup")
    }

    @Test func refreshSkipsRemovedLocationsAndHistoryIsBounded() {
        var history = BranchFileHistory()
        for index in 0...60 {
            history.open("file-\(index)", anchor: nil)
        }
        history.retainFiles(["file-0", "file-9", "file-10", "file-60"])
        history.goBack()
        #expect(history.current?.path == "file-10")
        #expect(!history.canGoBack)

        history.retainFiles(["file-60"])
        #expect(history.current == nil)
        history.goForward()
        #expect(history.current?.path == "file-60")
    }
}
