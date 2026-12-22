import Testing
@testable import GtreeCore

struct RepositoryDocumentLinkTests {
    @Test func resolvesRelativeLinksWithinSnapshot() throws {
        let target = try #require(RepositoryDocumentLink(href: "../domain/Some%20doc.md#section", relativeTo: "specs/docs/architecture/overview.md"))
        #expect(target.path == "specs/docs/domain/Some doc.md")
        #expect(target.fragment == "section")
        #expect(RepositoryDocumentLink(href: "/README.md", relativeTo: "docs/intro.md")?.path == "README.md")
        #expect(RepositoryDocumentLink(href: "#section", relativeTo: "README.md")?.path == "README.md")
        #expect(RepositoryDocumentLink(href: "../../outside", relativeTo: "docs/intro.md") == nil)
        #expect(RepositoryDocumentLink(href: "file:///etc/passwd", relativeTo: "README.md") == nil)
        #expect(RepositoryDocumentLink(href: "https://example.com/file", relativeTo: "README.md") == nil)
    }
}
