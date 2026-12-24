import Foundation
import Testing
@testable import Gtree

struct RepositoryFolderPickerTests {
    @Test func browsesDirectoriesWithoutReadingFilesOrDescending() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let nested = root.appendingPathComponent("Repo 10/nested", isDirectory: true)
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("Repo 2"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("README.md"))
        try manager.createSymbolicLink(at: root.appendingPathComponent("Alias"), withDestinationURL: nested)
        let folders = try RepositoryFolderBrowser.folders(in: root)
        #expect(folders.map(\.lastPathComponent) == ["Alias", "Repo 2", "Repo 10"])
        #expect(try RepositoryFolderBrowser.folders(in: nested).isEmpty)
        #expect(throws: (any Error).self) { try RepositoryFolderBrowser.folders(in: root.appendingPathComponent("missing")) }
    }

    @Test func resolvesAbsoluteAndHomePathsAndRejectsRelativeInput() {
        #expect(RepositoryFolderBrowser.directory(at: "/tmp/../tmp")?.path == "/tmp")
        #expect(RepositoryFolderBrowser.directory(at: "~")?.path == FileManager.default.homeDirectoryForCurrentUser.path)
        #expect(RepositoryFolderBrowser.directory(at: "relative/repo") == nil)
        #expect(RepositoryFolderBrowser.directory(at: "") == nil)
        #expect(RepositoryFolderBrowser.directory(at: "/tmp/\0invalid") == nil)
    }
}
