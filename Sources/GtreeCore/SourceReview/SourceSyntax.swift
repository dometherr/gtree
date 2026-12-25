import Foundation

/// Lightweight lexical highlighting for source editors and previews. Ranges use
/// UTF-16 offsets so they can be applied directly to AppKit text storage.
public enum SourceSyntax: String, CaseIterable, Sendable {
    case swift, javascript, typescript, python, rust, go, c, cpp, csharp, java, kotlin
    case haskell, nix, shell, ruby, sql, json, yaml, toml, markup, css, markdown, config

    public enum Kind: Equatable, Sendable {
        case comment, string, keyword, number, type, function, property, heading
    }

    public struct Token: Equatable, Sendable {
        public let range: NSRange
        public let kind: Kind
    }

    public init?(path: String) {
        let filename = (path as NSString).lastPathComponent.lowercased()
        switch filename {
        case "dockerfile", "containerfile", "makefile", "gnumakefile", ".env", ".envrc", ".bashrc", ".zshrc", ".profile": self = .shell
        case ".gitignore", ".gitattributes", ".editorconfig", "config", "cabal.project": self = .config
        default:
            switch (filename as NSString).pathExtension {
            case "swift": self = .swift
            case "js", "jsx", "mjs", "cjs": self = .javascript
            case "ts", "tsx", "mts", "cts": self = .typescript
            case "py", "pyw", "pyi": self = .python
            case "rs": self = .rust
            case "go": self = .go
            case "c", "h", "m": self = .c
            case "cc", "cpp", "cxx", "hh", "hpp", "hxx", "mm": self = .cpp
            case "cs": self = .csharp
            case "java": self = .java
            case "kt", "kts": self = .kotlin
            case "hs", "lhs": self = .haskell
            case "nix": self = .nix
            case "sh", "bash", "zsh", "fish": self = .shell
            case "rb", "rake", "gemspec": self = .ruby
            case "sql": self = .sql
            case "json", "jsonc": self = .json
            case "yaml", "yml": self = .yaml
            case "toml": self = .toml
            case "html", "htm", "xml", "svg", "plist", "xhtml": self = .markup
            case "css", "scss", "less": self = .css
            case "md", "markdown": self = .markdown
            case "ini", "cfg", "conf", "properties", "cabal": self = .config
            default: return nil
            }
        }
    }

    public func tokens(in source: String) -> [Token] {
        let rules = rules
        let pattern = rules.map { "(\($0.pattern))" }.joined(separator: "|")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return [] }
        var tokens: [Token] = []
        regex.enumerateMatches(in: source, range: NSRange(location: 0, length: source.utf16.count)) { match, _, _ in
            guard let match else { return }
            for (index, rule) in rules.enumerated() {
                let range = match.range(at: index + 1)
                if range.location != NSNotFound {
                    tokens.append(Token(range: range, kind: rule.kind))
                    break
                }
            }
        }
        return tokens
    }

    private typealias Rule = (kind: Kind, pattern: String)

    private static let doubleQuote = #""(?:\\[^\r\n]|[^"\\\r\n])*"?"#
    private static let singleQuote = #"'(?:\\[^\r\n]|[^'\\\r\n])*'?"#
    private static let character = #"'(?:\\[^\r\n]|[^'\\\r\n])'"#
    private static let tripleQuote = #""""[\s\S]*?(?:"""|\z)"#
    private static let tripleSingle = #"'''[\s\S]*?(?:'''|\z)"#
    private static let backtick = #"`(?:\\[\s\S]|[^`\\])*`?"#
    private static let cComment = #"//[^\r\n]*|/\*[\s\S]*?(?:\*/|\z)"#
    private static let hashComment = #"#[^\r\n]*"#
    private static let number = #"(?<![\w.])(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|[0-9][0-9_]*(?:\.[0-9][0-9_]*)?(?:[eE][+-]?[0-9_]+)?)(?!\w)"#

    private var rules: [Rule] {
        let double = Self.doubleQuote
        let single = Self.singleQuote
        let triple = Self.tripleQuote
        let cComment = Self.cComment
        let hash = Self.hashComment
        let number = Self.number
        switch self {
        case .markdown:
            return [(.string, #"^[ \t]*```[\s\S]*?(?:^[ \t]*```[^\r\n]*|\z)|`[^`\r\n]+`"#),
                    (.heading, #"^[ \t]{0,3}#{1,6}[ \t]+[^\r\n]+"#),
                    (.property, #"!?\[[^\]\r\n]+\]\([^\r\n)]*\)"#),
                    (.keyword, #"\*\*[^*\r\n]+\*\*|__[^_\r\n]+__"#)]
        case .markup:
            return [(.comment, #"<!--[\s\S]*?(?:-->|\z)"#), (.string, double + "|" + single),
                    (.keyword, #"</?[\w:.-]+|/?>|<\?[\w:.-]+|\?>|<![A-Z]+"#),
                    (.property, #"[\w:.-]+(?=\s*=)"#), (.number, #"&(?:#\w+|\w+);"#)]
        case .json:
            return [(.comment, cComment), (.property, double + #"(?=\s*:)"#), (.string, double),
                    (.keyword, words("true false null")), (.number, number)]
        case .yaml:
            return [(.comment, #"(?<!\S)#[^\r\n]*"#), (.string, double + "|" + single),
                    (.property, #"[\w.-]+(?=[ \t]*:(?:[ \t]|$))"#),
                    (.keyword, words("true false null yes no on off")), (.number, number)]
        case .toml, .config:
            return [(.comment, hash + #"|^[ \t]*;[^\r\n]*"#),
                    (.string, triple + "|" + Self.tripleSingle + "|" + double + "|" + single),
                    (.heading, #"^[ \t]*\[[^\]\r\n]+\]+"#), (.property, #"[\w.-]+(?=[ \t]*[=:])"#),
                    (.keyword, words("true false null")), (.number, number)]
        case .css:
            return [(.comment, #"/\*[\s\S]*?(?:\*/|\z)"#), (.string, double + "|" + single),
                    (.keyword, #"@[\w-]+|![ \t]*important\b"#),
                    (.property, #"[\w-]+(?=[ \t]*:)"#), (.number, #"#[a-fA-F0-9]{3,8}\b"# + "|" + number),
                    (.function, #"[\w-]+(?=\()"#)]
        default:
            let comment: String
            let strings: String
            switch self {
            case .python: comment = hash; strings = [triple, Self.tripleSingle, double, single].joined(separator: "|")
            case .nix: comment = hash + #"|/\*[\s\S]*?(?:\*/|\z)"#; strings = #"''[\s\S]*?(?:''|\z)"# + "|" + double
            case .haskell: comment = #"--[^\r\n]*|\{-[\s\S]*?(?:-\}|\z)"#; strings = double + "|" + Self.character
            case .shell, .ruby: comment = hash; strings = [double, single, Self.backtick].joined(separator: "|")
            case .sql: comment = #"--[^\r\n]*|/\*[\s\S]*?(?:\*/|\z)"#; strings = double + #"|'(?:''|[^'])*'?"#
            case .swift: comment = cComment; strings = triple + "|" + double
            case .javascript, .typescript, .go: comment = cComment; strings = [Self.backtick, double, single].joined(separator: "|")
            default: comment = cComment; strings = double + "|" + single
            }
            var result: [Rule] = [(.comment, comment), (.string, strings)]
            if self == .shell { result.append((.property, #"\$\{[^}\r\n]+\}|\$[\w]+"#)) }
            result.append((.keyword, words(keywords, caseInsensitive: self == .sql)))
            result.append((.number, number))
            result.append((.type, #"\b[A-Z][\w]*(?=\b)"#))
            result.append((.function, #"\b[\p{L}_][\w]*(?=[ \t]*\()"#))
            return result
        }
    }

    private func words(_ list: String, caseInsensitive: Bool = false) -> String {
        let alternatives = list.split(separator: " ").map(String.init).joined(separator: "|")
        return "\\b(?\(caseInsensitive ? "i" : ""):\(alternatives))\\b"
    }

    private var keywords: String {
        switch self {
        case .swift: return "actor any as associatedtype async await break case catch class continue convenience default defer deinit didSet do else enum extension false fileprivate final for func guard if import in init inout internal is isolated let macro mutating nil nonisolated open operator override package private protocol public repeat required rethrows return self Self some static struct subscript super switch throw throws true try typealias var weak where while willSet"
        case .javascript, .typescript: return "abstract any as async await break case catch class const constructor continue debugger declare default delete do else enum export extends false finally for from function get if implements import in infer instanceof interface keyof let new never null of private protected public readonly return satisfies set static super switch this throw true try type typeof undefined unknown var void while with yield"
        case .python: return "and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return True try while with yield"
        case .rust: return "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"
        case .go: return "break case chan const continue default defer else fallthrough false for func go goto if import interface map nil package range return select struct switch true type var"
        case .c, .cpp, .csharp, .java, .kotlin: return "abstract alignas alignof as asm async auto await bool boolean break byte case catch char class const constexpr continue data default delegate delete do double dynamic else enum explicit export extends extern false final finally float for friend fun goto if implements import in inline int interface internal is let long namespace new noexcept null object operator out override package private protected public readonly record ref return sealed short signed sizeof static string struct super switch synchronized template this throw throws true try typedef typename union unsigned using val var virtual void volatile when where while yield"
        case .haskell: return "as case class data default deriving do else family forall foreign hiding if import in infix infixl infixr instance let mdo module newtype of pattern qualified Rec then type where"
        case .nix: return "assert else false if in inherit let null or rec then true with builtins import"
        case .shell: return "case do done elif else esac export fi for function if in local readonly return select set then unset until while FROM RUN COPY ADD ENV ARG WORKDIR CMD ENTRYPOINT EXPOSE LABEL USER VOLUME SHELL"
        case .ruby: return "alias and begin break case class def defined do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield"
        case .sql: return "select from where and or not null true false join left right inner outer on as group by having order asc desc limit offset insert into values update set delete create alter drop table index primary key foreign references distinct union all case when then else end with recursive returning constraint default exists in is like between over partition"
        default: return ""
        }
    }
}
