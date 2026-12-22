import Foundation
import Testing
@testable import GtreeCore

struct SourceSyntaxTests {
    @Test func recognizesSourceAndConfigurationFiles() {
        #expect(SourceSyntax(path: "Sources/Main.swift") == .swift)
        #expect(SourceSyntax(path: "src/view.TSX") == .typescript)
        #expect(SourceSyntax(path: "nix/haskell.nix") == .nix)
        #expect(SourceSyntax(path: ".gitignore") == .config)
        #expect(SourceSyntax(path: "README.md") == .markdown)
        #expect(SourceSyntax(path: "notes.txt") == nil)
    }

    @Test func preservesMultilineTokensAndUTF16Offsets() {
        let source = "let emoji = \"🦊 // text\"\n/* comment\nlet hidden = 2 */\nfunc run() { let number = 42 }"
        let tokens = SourceSyntax.swift.tokens(in: source)
        let pieces = tokens.map { (source as NSString).substring(with: $0.range) }
        #expect(pieces == ["let", "\"🦊 // text\"", "/* comment\nlet hidden = 2 */", "func", "run", "let", "42"])
        #expect(tokens.map(\.kind) == [.keyword, .string, .comment, .keyword, .function, .keyword, .number])
    }

    @Test func languageSpecificRulesCompileAndRecognizeTokens() {
        let fixtures: [(SourceSyntax, String, SourceSyntax.Kind)] = [
            (.swift, "import", .keyword), (.javascript, "const", .keyword), (.typescript, "interface", .keyword),
            (.python, "def", .keyword), (.rust, "fn", .keyword), (.go, "func", .keyword),
            (.c, "int", .keyword), (.cpp, "template", .keyword), (.csharp, "namespace", .keyword),
            (.java, "class", .keyword), (.kotlin, "fun", .keyword), (.haskell, "-- note", .comment),
            (.nix, "inherit", .keyword), (.shell, "$HOME", .property), (.ruby, "def", .keyword),
            (.sql, "SELECT", .keyword), (.json, "\"key\":", .property), (.yaml, "key: true", .property),
            (.toml, "[section]", .heading), (.markup, "<element>", .keyword), (.css, "@media", .keyword),
            (.markdown, "# Heading", .heading), (.config, "# note", .comment)
        ]
        for (syntax, source, expected) in fixtures {
            #expect(syntax.tokens(in: source).first?.kind == expected, "\(syntax)")
        }
        #expect(SourceSyntax.json.tokens(in: "{\"name\": \"value\"}").map(\.kind) == [.property, .string])
        #expect(SourceSyntax.python.tokens(in: "\"\"\"multi\n# string\"\"\"\n# comment").map(\.kind) == [.string, .comment])
        #expect(SourceSyntax.haskell.tokens(in: "foo' = 1 -- note").map(\.kind) == [.number, .comment])
    }
}
