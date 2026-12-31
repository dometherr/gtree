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
    var stale = false

    init(repository: URL, context: AgentReviewContext, output: AgentReviewOutput) {
        self.repository = repository
        self.context = context
        summary = output.summary
        var approved: [LocalReviewFile: [Location]] = [:]
        for entry in context.files {
            guard let file = LocalReviewFile(reviewPath: entry.path) else { continue }
            switch entry.format {
            case .unifiedDiff:
                approved[file] = Self.locations(UnifiedDiff(entry.content).lines)
            case .source:
                var lines = entry.content.components(separatedBy: "\n")
                if entry.content.utf8.last == 10 { lines.removeLast() }
                approved[file] = lines.enumerated().map { Location(side: .new, number: $0.offset + 1, text: $0.element) }
            case .selectedLines:
                continue
            }
        }
        approvedChanges = approved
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
        guard let approved = approvedChanges[file], !lines.isEmpty else { return false }
        return approved == Self.locations(lines)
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
        lines.compactMap { line in
            switch line.kind {
            case .addition: line.newNumber.map { Location(side: .new, number: $0, text: line.text) }
            case .deletion: line.oldNumber.map { Location(side: .old, number: $0, text: line.text) }
            default: nil
            }
        }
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

        init(side: HostedLineAnchor.Side, number: Int, text: String) {
            coordinate = Coordinate(side: side, number: number)
            self.text = text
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
