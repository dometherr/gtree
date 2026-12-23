import Foundation

public enum LineAction: String, Sendable {
    case stage, unstage, discard

    var reversesDiff: Bool { self != .stage }
    var appliesToIndex: Bool { self != .discard }
}

public struct DiffLine: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case context, addition, deletion, hunk, note }

    public let id: Int
    public let text: String
    public let oldNumber: Int?
    public let newNumber: Int?
    public let kind: Kind

    public init(id: Int, text: String, oldNumber: Int?, newNumber: Int?, kind: Kind) {
        self.id = id
        self.text = text
        self.oldNumber = oldNumber
        self.newNumber = newNumber
        self.kind = kind
    }

    public var isChange: Bool { kind == .addition || kind == .deletion }
    public var clipboardText: String {
        switch kind {
        case .addition: "+" + text
        case .deletion: "-" + text
        case .context: " " + text
        default: text
        }
    }
}

public struct UnifiedDiff: Sendable {
    private struct Hunk: Sendable {
        let oldStart: Int
        let oldCount: Int
        let newStart: Int
        let newCount: Int
        var entries: [Entry] = []
    }

    private struct Entry: Sendable {
        let line: DiffLine
        var noNewline = false
    }

    private struct TextLine: Equatable {
        let body: String
        let newline: Bool
    }

    public let raw: String
    public let lines: [DiffLine]
    public let supportsLineActions: Bool
    public let hasCompleteHunks: Bool
    let fileHeader: String?
    let oldHeader: String?
    let newHeader: String?
    let mode: String?
    private let hunks: [Hunk]

    public init(_ raw: String) {
        self.raw = raw
        var parsed: [DiffLine] = []
        var hunks: [Hunk] = []
        var fileHeader: String?, oldHeader: String?, newHeader: String?, mode: String?
        var old = 0, new = 0, fileCount = 0
        var unsupported = false
        var inHunk = false

        for (id, line) in raw.components(separatedBy: "\n").enumerated() {
            if line.hasPrefix("diff --git ") {
                fileCount += 1
                fileHeader = line
                inHunk = false
                continue
            }
            if line.hasPrefix("@@ ") {
                guard let range = Self.parseHunk(line) else { unsupported = true; continue }
                old = range.oldStart
                new = range.newStart
                hunks.append(range)
                inHunk = true
                parsed.append(DiffLine(id: id, text: line, oldNumber: nil, newNumber: nil, kind: .hunk))
                continue
            }
            if inHunk, !hunks.isEmpty, hunks[hunks.count - 1].entries.count > 0, line == "\\ No newline at end of file" {
                let hunk = hunks.count - 1
                hunks[hunk].entries[hunks[hunk].entries.count - 1].noNewline = true
                parsed.append(DiffLine(id: id, text: line, oldNumber: nil, newNumber: nil, kind: .note))
                continue
            }
            if inHunk, !hunks.isEmpty, let first = line.first, [" ", "+", "-"].contains(first) {
                let kind: DiffLine.Kind = first == "+" ? .addition : first == "-" ? .deletion : .context
                let entry = DiffLine(id: id, text: String(line.dropFirst()), oldNumber: kind == .addition ? nil : old, newNumber: kind == .deletion ? nil : new, kind: kind)
                if kind != .addition { old += 1 }
                if kind != .deletion { new += 1 }
                parsed.append(entry)
                hunks[hunks.count - 1].entries.append(Entry(line: entry))
                continue
            }
            if line.hasPrefix("--- ") { oldHeader = String(line.dropFirst(4)); continue }
            if line.hasPrefix("+++ ") { newHeader = String(line.dropFirst(4)); continue }
            if line.hasPrefix("index ") {
                if let modeField = line.split(separator: " ").last, modeField == "120000" || modeField == "160000" { unsupported = true }
                continue
            }
            if line.hasPrefix("new file mode ") || line.hasPrefix("deleted file mode ") {
                mode = String(line.suffix(6))
                if mode != "100644" && mode != "100755" { unsupported = true }
                parsed.append(DiffLine(id: id, text: line, oldNumber: nil, newNumber: nil, kind: .note))
            } else if line.hasPrefix("rename ") || line.hasPrefix("copy ") || line.hasPrefix("Binary files") || line.hasPrefix("GIT binary patch") || line.hasPrefix("old mode ") || line.hasPrefix("new mode ") || line.hasPrefix("@@@") || line.hasPrefix("Submodule ") {
                unsupported = true
                parsed.append(DiffLine(id: id, text: line, oldNumber: nil, newNumber: nil, kind: .note))
            } else if line.hasPrefix("similarity ") {
                parsed.append(DiffLine(id: id, text: line, oldNumber: nil, newNumber: nil, kind: .note))
            }
        }

        let validCounts = hunks.allSatisfy { hunk in
            hunk.entries.filter { $0.line.kind != .addition }.count == hunk.oldCount &&
            hunk.entries.filter { $0.line.kind != .deletion }.count == hunk.newCount
        }
        self.lines = parsed
        self.hunks = hunks
        self.fileHeader = fileHeader
        self.oldHeader = oldHeader
        self.newHeader = newHeader
        self.mode = mode
        hasCompleteHunks = !unsupported && !hunks.isEmpty && validCounts
        supportsLineActions = !unsupported && fileCount == 1 && validCounts && oldHeader != nil && newHeader != nil && parsed.contains(where: \.isChange)
    }

    private static func parseHunk(_ line: String) -> Hunk? {
        let parts = line.split(separator: " ")
        guard parts.count >= 4, parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func range(_ raw: Substring) -> (Int, Int)? {
            let fields = raw.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
            guard let first = fields.first, let start = Int(first) else { return nil }
            let count = fields.count > 1 ? Int(fields[1]) : 1
            guard let count, start >= 0, start <= Int(Int32.max), count >= 0, count <= Int(Int32.max) else { return nil }
            return (start, count)
        }
        guard let old = range(parts[1]), let new = range(parts[2]) else { return nil }
        return Hunk(oldStart: old.0, oldCount: old.1, newStart: new.0, newCount: new.1)
    }

    private static func textLines(_ text: String) -> [TextLine] {
        guard !text.isEmpty else { return [] }
        var pieces = text.components(separatedBy: "\n")
        let endsInNewline = pieces.last == ""
        if endsInNewline { pieces.removeLast() }
        return pieces.enumerated().map { index, line in
            TextLine(body: line, newline: index < pieces.count - 1 || endsInNewline)
        }
    }

    public func selectedText(_ selection: Set<Int>) -> String {
        lines.filter { selection.contains($0.id) }.map(\.clipboardText).joined(separator: "\n")
    }

    /// Builds the selected result by replaying validated hunks against one side of the diff.
    /// A selected deletion is removed, and a selected addition is inserted. Reverse operations
    /// swap the source and destination roles without modifying the original line identities.
    func applying(selection: Set<Int>, to source: String, reverse: Bool = false) throws -> String {
        guard supportsLineActions else { throw GitFailure(message: "Line actions are unavailable for this diff. Use a file-level action.") }
        let valid = Set(lines.filter(\.isChange).map(\.id))
        guard !selection.isEmpty, selection.isSubset(of: valid) else { throw GitFailure(message: "Select changed lines first.") }

        let sourceLines = Self.textLines(source)
        var output: [TextLine] = []
        var cursor = 0
        for hunk in hunks {
            let count = reverse ? hunk.newCount : hunk.oldCount
            let start = reverse ? hunk.newStart : hunk.oldStart
            let offset = count == 0 ? start : start - 1
            guard offset >= cursor, offset <= sourceLines.count else { throw GitFailure(message: "The file changed since its diff was loaded. Refresh and try again.") }
            output.append(contentsOf: sourceLines[cursor..<offset])
            cursor = offset
            for entry in hunk.entries {
                let kind = entry.line.kind
                let consumes = reverse ? kind != .deletion : kind != .addition
                let inserts = reverse ? kind == .deletion : kind == .addition
                let selected = selection.contains(entry.line.id)
                let expected = TextLine(body: entry.line.text, newline: !entry.noNewline)
                if consumes {
                    guard cursor < sourceLines.count, sourceLines[cursor] == expected else {
                        throw GitFailure(message: "The file changed or uses an incompatible text format. Refresh and try again.")
                    }
                    if kind == .context || !selected { output.append(sourceLines[cursor]) }
                    cursor += 1
                } else if inserts && selected {
                    output.append(expected)
                }
            }
        }
        output.append(contentsOf: sourceLines[cursor...])
        return output.enumerated().map { index, line in
            line.body + ((line.newline || index < output.count - 1) ? "\n" : "")
        }.joined()
    }
}
