import Foundation
import GtreeCore

struct LocalReviewFile: Hashable {
    enum Layer: String, CaseIterable { case staged = "Staged", unstaged = "Unstaged", untracked = "Untracked" }

    let layer: Layer
    let path: String

    init(_ change: Change, staged: Bool) {
        layer = staged ? .staged : change.index == "?" ? .untracked : .unstaged
        path = change.path
    }

    init?(reviewPath: String) {
        guard let layer = Layer.allCases.first(where: { reviewPath.utf8.starts(with: ($0.rawValue + "/").utf8) }) else { return nil }
        let path = String(decoding: reviewPath.utf8.dropFirst(layer.rawValue.utf8.count + 1), as: UTF8.self)
        guard !path.isEmpty else { return nil }
        self.layer = layer
        self.path = path
    }
}

struct LocalReviewResult: Identifiable {
    struct Finding: Identifiable, Equatable {
        let id = UUID()
        let file: LocalReviewFile
        let finding: AgentReviewFinding

        var anchor: HostedLineAnchor {
            HostedLineAnchor(path: file.path, side: finding.side == "old" ? .old : .new, line: finding.line)
        }

        var item: InlineReviewItem {
            .finding(.init(id: id, severity: finding.severity, message: finding.message), anchor)
        }
    }

    struct Navigation: Equatable {
        let id = UUID()
        let finding: Finding
    }

    let id = UUID()
    let repository: URL
    let context: AgentReviewContext
    let summary: String
    let findings: [Finding]
    private let findingsByFile: [LocalReviewFile: [Finding]]
    private let approvedChanges: [LocalReviewFile: [Location]]
    private let approvedContext: [LocalReviewFile: [Coordinate: String]]
    var stale = false

    init(repository: URL, context: AgentReviewContext, output: AgentReviewOutput) {
        self.repository = repository
        self.context = context
        summary = output.summary
        var approved: [LocalReviewFile: [Location]] = [:]
        var surrounding: [LocalReviewFile: [Coordinate: String]] = [:]
        for entry in context.files {
            guard let file = LocalReviewFile(reviewPath: entry.path) else { continue }
            switch entry.format {
            case .unifiedDiff:
                let lines = UnifiedDiff(entry.content).lines
                approved[file] = Self.locations(lines)
                surrounding[file] = Self.surroundingLines(lines)
            case .source:
                var lines = entry.content.components(separatedBy: "\n")
                let endsWithNewline = entry.content.utf8.last == 10
                if endsWithNewline { lines.removeLast() }
                approved[file] = lines.enumerated().map { index, text in
                    Location(side: .new, number: index + 1, text: text,
                             hasNewline: endsWithNewline || index < lines.count - 1)
                }
            case .selectedLines:
                continue
            }
        }
        approvedChanges = approved
        approvedContext = surrounding
        let coordinates = approved.mapValues { Set($0.map(\.coordinate)) }
        var reported: Set<ReportedFinding> = []
        findings = output.findings.compactMap { finding in
            guard let file = LocalReviewFile(reviewPath: finding.path),
                  let coordinate = Coordinate(finding),
                  coordinates[file]?.contains(coordinate) == true,
                  reported.insert(ReportedFinding(file: file, coordinate: coordinate, message: finding.message)).inserted else {
                return nil
            }
            return Finding(file: file, finding: finding)
        }
        findingsByFile = Dictionary(grouping: findings, by: \.file)
    }

    func count(for file: LocalReviewFile) -> Int {
        stale ? 0 : findingsByFile[file]?.count ?? 0
    }

    func matchesPreview(_ lines: [DiffLine], file: LocalReviewFile) -> Bool {
        guard let approved = approvedChanges[file], !lines.isEmpty, approved == Self.locations(lines) else { return false }
        guard let surrounding = approvedContext[file], !surrounding.isEmpty else { return true }
        // Git can display a different number of context lines. Compare the
        // lines that appear in both patches without requiring the same context width.
        return Self.surroundingLines(lines).allSatisfy { coordinate, text in
            surrounding[coordinate]?.utf8.elementsEqual(text.utf8) ?? true
        }
    }

    func items(for file: LocalReviewFile, lines: [DiffLine]) -> LocalReviewMarkers {
        guard !stale, let findings = findingsByFile[file], matchesPreview(lines, file: file) else { return .init() }
        var old: [Int: Int] = [:], new: [Int: Int] = [:]
        for line in lines where line.isChange {
            if let number = line.oldNumber { old[number] = line.id }
            if let number = line.newNumber { new[number] = line.id }
        }
        var markers = LocalReviewMarkers()
        for finding in findings {
            if finding.anchor.side == .old, let id = old[finding.anchor.line] {
                markers.old[id, default: []].append(finding.item)
            } else if finding.anchor.side == .new, let id = new[finding.anchor.line] {
                markers.new[id, default: []].append(finding.item)
            }
        }
        return markers
    }

    private static func locations(_ lines: [DiffLine]) -> [Location] {
        lines.enumerated().compactMap { index, line in
            let hasNewline = !lines.indices.contains(index + 1) || lines[index + 1].kind != .note
            switch line.kind {
            case .addition:
                return line.newNumber.map { Location(side: .new, number: $0, text: line.text, hasNewline: hasNewline) }
            case .deletion:
                return line.oldNumber.map { Location(side: .old, number: $0, text: line.text, hasNewline: hasNewline) }
            default: return nil
            }
        }
    }

    private static func surroundingLines(_ lines: [DiffLine]) -> [Coordinate: String] {
        var result: [Coordinate: String] = [:]
        for line in lines where line.kind == .context {
            if let number = line.oldNumber { result[Coordinate(side: .old, number: number)] = line.text }
            if let number = line.newNumber { result[Coordinate(side: .new, number: number)] = line.text }
        }
        return result
    }

    private struct ReportedFinding: Hashable {
        let file: LocalReviewFile
        let coordinate: Coordinate
        let message: String
    }

    private struct Coordinate: Hashable {
        let side: HostedLineAnchor.Side
        let number: Int

        init(side: HostedLineAnchor.Side, number: Int) {
            self.side = side
            self.number = number
        }

        init?(_ finding: AgentReviewFinding) {
            guard let side = HostedLineAnchor.Side(rawValue: finding.side), finding.line > 0 else { return nil }
            self.init(side: side, number: finding.line)
        }
    }

    private struct Location: Equatable {
        let coordinate: Coordinate
        let text: String
        let hasNewline: Bool

        init(side: HostedLineAnchor.Side, number: Int, text: String, hasNewline: Bool) {
            coordinate = Coordinate(side: side, number: number)
            self.text = text
            self.hasNewline = hasNewline
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.coordinate == rhs.coordinate && lhs.hasNewline == rhs.hasNewline &&
                lhs.text.utf8.elementsEqual(rhs.text.utf8)
        }
    }
}

struct LocalReviewMarkers {
    var old: [Int: [InlineReviewItem]] = [:]
    var new: [Int: [InlineReviewItem]] = [:]

    var unified: [Int: [InlineReviewItem]] { old.merging(new, uniquingKeysWith: +) }
    var isEmpty: Bool { old.isEmpty && new.isEmpty }
}

extension AgentReviewFinding.Category {
    var title: String {
        self == .dataIntegrity ? "Data integrity" : rawValue.capitalized
    }
}
