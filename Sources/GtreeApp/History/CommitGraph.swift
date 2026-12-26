import SwiftUI
import GtreeCore

struct GraphLane {
    let id: String
    let color: Int
}

struct GraphLink {
    let target: Int
    let color: Int
}

struct GraphRow {
    let before: [GraphLane?]
    let lane: Int
    let color: Int
    let links: [GraphLink]
}

/// Reuse the filtered history and graph until their actual inputs change.
struct HistoryPresentation {
    let sourceCommits: [Commit]
    let referenceCommit: String?
    let query: String
    let commits: [Commit]
    let rows: [GraphRow]

    init(commits: [Commit], referenceCommit: String?, query: String) {
        self.sourceCommits = commits
        self.referenceCommit = referenceCommit
        self.query = query
        var visible = commits
        if let referenceCommit {
            let parents = Dictionary(uniqueKeysWithValues: commits.map { ($0.id, $0.parents) })
            var pending = [referenceCommit]
            var visited = Set<String>()
            while let next = pending.popLast() {
                if visited.insert(next).inserted { pending += parents[next] ?? [] }
            }
            visible = visible.filter { visited.contains($0.id) }
        }
        if !query.isEmpty {
            visible = visible.filter {
                ([$0.subject, $0.author, $0.id] + $0.refs).joined(separator: " ").localizedCaseInsensitiveContains(query)
            }
        }
        self.commits = visible
        self.rows = graphRows(visible)
    }

    func matches(commits: [Commit], referenceCommit: String?, query: String) -> Bool {
        self.referenceCommit == referenceCommit && self.query == query && sourceCommits == commits
    }
}

func graphRows(_ commits: [Commit]) -> [GraphRow] {
    graphRows(commits.map { (id: $0.id, parents: $0.parents) })
}

func graphRows(_ commits: [(id: String, parents: [String])]) -> [GraphRow] {
    var lanes = [GraphLane?](), nextColor = 0
    return commits.map { commit in
        let before = lanes
        let lane: Int
        if let existing = lanes.firstIndex(where: { $0?.id == commit.id }) {
            lane = existing
        } else {
            lane = lanes.firstIndex(where: { $0 == nil }) ?? lanes.count
            let current = GraphLane(id: commit.id, color: nextColor)
            nextColor += 1
            if lane == lanes.count { lanes.append(current) } else { lanes[lane] = current }
        }
        let color = lanes[lane]?.color ?? 0
        lanes[lane] = nil
        var links = [GraphLink]()
        for (index, parent) in commit.parents.enumerated() {
            let target: Int
            if let existing = lanes.firstIndex(where: { $0?.id == parent }) {
                target = existing
            } else {
                target = index == 0 ? lane : lanes.firstIndex(where: { $0 == nil }) ?? lanes.count
                let newColor = index == 0 ? color : nextColor
                if index != 0 { nextColor += 1 }
                let parentLane = GraphLane(id: parent, color: newColor)
                if target == lanes.count { lanes.append(parentLane) } else { lanes[target] = parentLane }
            }
            links.append(GraphLink(target: target, color: lanes[target]?.color ?? color))
        }
        while let last = lanes.last, last == nil { lanes.removeLast() }
        return GraphRow(before: before, lane: lane, color: color, links: links)
    }
}

struct GraphCell: View {
    let row: GraphRow
    let selected: Bool
    var body: some View {
        Canvas { context, size in
            let palette: [Color] = [Theme.accent, Color(hex: 0xA18BFF), Color(hex: 0xF6BD69), Color(hex: 0x70A8FF), Color(hex: 0xED84AF), Color(hex: 0x62CEE1)]
            func color(_ index: Int) -> Color { palette[index % palette.count] }
            func x(_ index: Int) -> CGFloat { 13 + CGFloat(index) * 16 }
            let mid = size.height / 2
            for (index, lane) in row.before.enumerated() {
                guard let lane else { continue }
                var path = Path()
                path.move(to: CGPoint(x: x(index), y: 0))
                path.addLine(to: CGPoint(x: x(index), y: index == row.lane ? mid : size.height))
                context.stroke(path, with: .color(color(lane.color).opacity(0.88)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            }
            for link in row.links {
                var path = Path()
                path.move(to: CGPoint(x: x(row.lane), y: mid))
                path.addCurve(to: CGPoint(x: x(link.target), y: size.height), control1: CGPoint(x: x(row.lane), y: mid + 14), control2: CGPoint(x: x(link.target), y: size.height - 12))
                context.stroke(path, with: .color(color(link.color).opacity(0.88)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            }
            let center = CGPoint(x: x(row.lane), y: mid)
            let rect = CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9)
            context.fill(Path(ellipseIn: rect), with: .color(selected ? Theme.panelRaised : Theme.canvas))
            context.stroke(Path(ellipseIn: rect), with: .color(color(row.color)), lineWidth: 2)
        }
        .accessibilityHidden(true)
    }
}
