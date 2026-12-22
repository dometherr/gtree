import Foundation
import Testing
@testable import GtreeCore

struct RecentRepositoryTests {
    @Test func preservesMostRecentlyUsedPathsAcrossEncoding() {
        var history = RecentRepositoryHistory()
        let first = URL(fileURLWithPath: "/tmp/first", isDirectory: true)
        let second = URL(fileURLWithPath: "/tmp/second", isDirectory: true)
        history.record(path: first, name: "First")
        history.record(path: second, name: "Second")
        history.record(path: first.appendingPathComponent("."), name: "Renamed")
        #expect(history.entries.map(\.name) == ["Renamed", "Second"])

        let restored = RecentRepositoryHistory(data: history.encoded())
        #expect(restored == history)
        #expect(RecentRepositoryHistory(data: Data("broken".utf8)).entries.isEmpty)

        for index in 0..<25 {
            history.record(path: URL(fileURLWithPath: "/tmp/repository-\(index)"), name: "Repository \(index)")
        }
        #expect(history.entries.count == 20)
        #expect(history.entries.first?.name == "Repository 24")
        history.clear()
        #expect(history.entries.isEmpty)
    }
}
