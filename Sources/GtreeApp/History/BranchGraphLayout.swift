import CoreGraphics
import GtreeCore
import SwiftUI

struct BranchGraphLayout {
    struct Node: Identifiable {
        let commit: BranchGraphSnapshot.Node
        let position: CGPoint
        let color: Int
        var id: String { commit.id }
    }

    struct Edge {
        let parent: Node
        let child: Node
        let isFirstParent: Bool
        let color: Int

        /// Concentrate the transition near the fork or merge, with horizontal tangents at both ends.
        var transition: (start: CGPoint, control1: CGPoint, control2: CGPoint, end: CGPoint) {
            let from = parent.position, to = child.position
            let distance = to.x - from.x
            let run = min(distance * 0.84, BranchGraphLayout.columnSpacing * 0.90)
            let lead = min(8, (distance - run) * 0.5)
            let x = isFirstParent ? from.x + lead : to.x - lead - run
            return (CGPoint(x: x, y: from.y),
                    CGPoint(x: x + run * 0.42, y: from.y),
                    CGPoint(x: x + run * 0.58, y: to.y),
                    CGPoint(x: x + run, y: to.y))
        }
    }

    private struct LaneSlot {
        let lane: Int
        let color: Int
    }

    static let columnSpacing: CGFloat = 108
    private static let laneSpacing: CGFloat = 68

    let nodes: [Node]
    let edges: [Edge]
    let bounds: CGRect
    let nodesByID: [String: Node]

    init(snapshot: BranchGraphSnapshot, preferredTips: [String] = []) {
        let commits = snapshot.nodes
        let byID = Dictionary(uniqueKeysWithValues: commits.map { ($0.id, $0) })
        var columns: [String: Int] = [:]
        var lastMergeColumn: [String: Int] = [:]
        // Git returns children before parents. Independent histories can share a column.
        for commit in commits.reversed() {
            let column = (commit.parents.compactMap { columns[$0] }.max() ?? -1) + 1
            columns[commit.id] = column
            for secondary in commit.parents.dropFirst() {
                lastMergeColumn[secondary] = max(lastMergeColumn[secondary] ?? 0, column)
            }
        }

        // Reserve the checkout lineage first, then its merged side chains. Unrelated histories
        // can reuse a lane only when their paths, including fork and merge endpoints, don't overlap.
        var slots: [String: LaneSlot] = [:]
        var lanes: [[ClosedRange<Int>]] = []
        var nextColor = 0
        var pending = Array((preferredTips + commits.map(\.id)).reversed())
        while let tip = pending.popLast() {
            var chain: [String] = []
            var next: String? = tip
            while let id = next, let commit = byID[id], slots[id] == nil {
                chain.append(id)
                next = commit.parents.first
            }
            guard let oldest = chain.last, let start = columns[oldest], let end = columns[tip] else { continue }
            let fork = next.flatMap { columns[$0] } ?? start
            let merge = chain.compactMap { lastMergeColumn[$0] }.max() ?? end
            let span = min(fork, start)...max(merge, end)
            let lane = lanes.firstIndex { $0.allSatisfy { !$0.overlaps(span) } } ?? lanes.count
            if lane == lanes.count { lanes.append([]) }
            lanes[lane].append(span)
            let slot = LaneSlot(lane: lane, color: nextColor)
            nextColor += 1
            for id in chain { slots[id] = slot }
            let mergeParents = chain.flatMap { byID[$0]?.parents.dropFirst() ?? [] }
            pending.append(contentsOf: mergeParents.reversed())
        }

        let positioned = commits.reversed().compactMap { commit -> Node? in
            guard let column = columns[commit.id], let slot = slots[commit.id] else { return nil }
            return Node(commit: commit,
                        position: CGPoint(x: CGFloat(column) * Self.columnSpacing, y: CGFloat(slot.lane) * Self.laneSpacing),
                        color: slot.color)
        }
        let index = Dictionary(uniqueKeysWithValues: positioned.map { ($0.id, $0) })
        nodes = positioned.sorted { $0.position.x < $1.position.x }
        nodesByID = index
        edges = positioned.flatMap { child in
            child.commit.parents.enumerated().compactMap { offset, id -> Edge? in
                guard let parent = index[id] else { return nil }
                return Edge(parent: parent, child: child, isFirstParent: offset == 0,
                            color: offset == 0 ? child.color : parent.color)
            }
        }
        let width = (nodes.last?.position.x ?? 0) + 96
        let height = (nodes.map(\.position.y).max() ?? 0) + 86
        bounds = CGRect(x: -48, y: -46, width: width, height: height)
    }

    func firstParentLine(from tip: String?) -> Set<String> {
        var result: Set<String> = []
        var current = tip.flatMap { nodesByID[$0] }
        while let node = current, result.insert(node.id).inserted {
            current = node.commit.parents.first.flatMap { nodesByID[$0] }
        }
        return result
    }

}

struct BranchGraphCamera: Equatable {
    let center: CGPoint
    let scale: CGFloat
    static let minimumScale: CGFloat = 0.004
    static let maximumScale: CGFloat = 2.5
    static let dragThreshold: CGFloat = 5

    static func initial(for layout: BranchGraphLayout, in viewport: CGSize,
                        checkoutID: String?, baseID: String?, topicID: String?, avoiding controls: CGRect = .null) -> Self {
        let anchor = [checkoutID, baseID, topicID].compactMap { $0 }
            .compactMap { layout.nodesByID[$0]?.position }.first
            ?? layout.nodes.last?.position
            ?? CGPoint(x: layout.bounds.midX, y: layout.bounds.midY)
        return Self(center: anchor, scale: 1.5)
            .centeredKeepingVisible(anchor, graphBounds: layout.bounds, in: viewport)
            .revealing(anchor, above: controls, in: viewport)
    }

    static func fit(_ bounds: CGRect, in viewport: CGSize, bottomInset: CGFloat = 0) -> Self {
        let fitScale = min(1.2, max(1, viewport.width - 36) / bounds.width,
                           max(1, viewport.height - 36 - bottomInset) / bounds.height)
        let scale = max(minimumScale, fitScale)
        return Self(center: CGPoint(x: bounds.midX, y: bounds.minY + max(0, viewport.height * 0.5 - 18) / scale),
                    scale: scale)
    }

    func screenPoint(_ point: CGPoint, in viewport: CGSize) -> CGPoint {
        CGPoint(x: (point.x - center.x) * scale + viewport.width * 0.5,
                y: (point.y - center.y) * scale + viewport.height * 0.5)
    }

    func centeredKeepingVisible(_ selected: CGPoint, graphBounds: CGRect, in viewport: CGSize) -> Self {
        func center(ideal: CGFloat, selected: CGFloat, length: CGFloat) -> CGFloat {
            let inset = min(32, length * 0.25)
            let reach = max(0, length * 0.5 - inset) / scale
            return min(max(ideal, selected - reach), selected + reach)
        }
        return Self(center: CGPoint(x: center(ideal: graphBounds.midX, selected: selected.x, length: viewport.width),
                                    y: center(ideal: graphBounds.midY, selected: selected.y, length: viewport.height)),
                    scale: scale)
    }

    func panned(by distance: CGSize) -> Self {
        Self(center: CGPoint(x: center.x - distance.width / scale, y: center.y - distance.height / scale), scale: scale)
    }

    func revealing(_ node: CGPoint, above controls: CGRect, in viewport: CGSize) -> Self {
        let point = screenPoint(node, in: viewport)
        let obstruction = controls.insetBy(dx: -14, dy: -14)
        guard obstruction.contains(point) else { return self }
        return panned(by: CGSize(width: 0, height: obstruction.minY - point.y))
    }

    func zoomed(by factor: CGFloat, around point: CGPoint, in viewport: CGSize) -> Self {
        zoomed(to: scale * factor, around: point, in: viewport)
    }

    func zoomed(to requestedScale: CGFloat, around point: CGPoint, in viewport: CGSize) -> Self {
        let newScale = min(Self.maximumScale, max(Self.minimumScale, requestedScale))
        let x = point.x - viewport.width * 0.5
        let y = point.y - viewport.height * 0.5
        return Self(center: CGPoint(x: center.x + x / scale - x / newScale,
                                    y: center.y + y / scale - y / newScale), scale: newScale)
    }
}

enum BranchGraphCanvasMetrics {
    static let controlsInset: CGFloat = 10
    static let surfaceInset: CGFloat = 8
    // Match Gtree's Panel outline when deciding where AppKit pointer events belong.
    static let cornerRadius: CGFloat = 13

    static func viewport(in size: CGSize) -> CGSize {
        CGSize(width: max(0, size.width - 2 * surfaceInset),
               height: max(0, size.height - surfaceInset))
    }

    static func controlsFrame(size: CGSize, in viewport: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .null }
        return CGRect(x: viewport.width - controlsInset - size.width, y: viewport.height - controlsInset - size.height,
                      width: size.width, height: size.height)
    }

    static func outline(in bounds: CGRect) -> CGPath {
        RoundedRectangle(cornerRadius: cornerRadius).path(in: bounds).cgPath
    }
}

/// The same viewport geometry is used for both drawing and pointer selection.
struct BranchGraphCanvasGeometry {
    struct Caption {
        let id: String
        let text: String
        let width: CGFloat
        let priority: Int
        var context: String? = nil
    }

    struct VisibleLabel {
        let id: String
        let text: String
        let context: String?
        let rect: CGRect
    }

    struct CommitTarget: Equatable {
        let id: String
        let anchor: CGRect
    }

    let bounds: CGRect
    let outline: CGPath
    let controlsFrame: CGRect
    let nodes: [(id: String, point: CGPoint)]
    let labels: [VisibleLabel]

    init(layout: BranchGraphLayout, camera: BranchGraphCamera, viewport: CGSize, captions: [Caption],
         controlsFrame: CGRect = .null) {
        let bounds = CGRect(origin: .zero, size: viewport)
        self.bounds = bounds
        let outline = BranchGraphCanvasMetrics.outline(in: bounds)
        self.outline = outline
        self.controlsFrame = controlsFrame
        let positions = layout.nodes.map { ($0.id, camera.screenPoint($0.position, in: viewport)) }
        let visibleNodes = positions.filter { outline.contains($0.1) }
        nodes = visibleNodes
        let positionsByID = Dictionary(uniqueKeysWithValues: visibleNodes)
        var placed: [VisibleLabel] = []
        for caption in captions.sorted(by: { $0.priority > $1.priority }) {
            guard let point = positionsByID[caption.id], bounds.width >= 50 else { continue }
            let width = min(max(44, caption.width + 16), min(284, bounds.width - 12))
            let x = max(6, min(point.x - width * 0.5, bounds.maxX - width - 6))
            let height: CGFloat = caption.context == nil ? 23 : 37
            let above = CGRect(x: x, y: point.y - height - 12, width: width, height: height)
            let below = CGRect(x: x, y: point.y + 12, width: width, height: height)
            guard let rect = [above, below].first(where: { candidate in
                bounds.contains(candidate) && outline.contains(CGPoint(x: candidate.minX, y: candidate.minY))
                    && outline.contains(CGPoint(x: candidate.maxX, y: candidate.minY))
                    && outline.contains(CGPoint(x: candidate.minX, y: candidate.maxY))
                    && outline.contains(CGPoint(x: candidate.maxX, y: candidate.maxY))
                    && !controlsFrame.insetBy(dx: -4, dy: -4).intersects(candidate)
                    && !placed.contains { $0.rect.intersects(candidate.insetBy(dx: -5, dy: -3)) }
                    && !visibleNodes.contains { id, point in
                        id != caption.id && candidate.insetBy(dx: -7, dy: -7).contains(point)
                    }
            }) else { continue }
            placed.append(VisibleLabel(id: caption.id, text: caption.text, context: caption.context, rect: rect))
        }
        labels = placed
    }

    func commit(at point: CGPoint) -> String? { commitTarget(at: point)?.id }

    func commitTarget(at point: CGPoint) -> CommitTarget? {
        guard outline.contains(point), !controlsFrame.contains(point) else { return nil }
        if let label = labels.first(where: { $0.rect.contains(point) }) {
            return CommitTarget(id: label.id, anchor: label.rect)
        }
        let nearest = nodes.min { distanceSquared($0.point, point) < distanceSquared($1.point, point) }
        guard let nearest, distanceSquared(nearest.point, point) <= 14 * 14 else { return nil }
        let anchor = CGRect(x: nearest.point.x - 8, y: nearest.point.y - 8, width: 16, height: 16)
        return CommitTarget(id: nearest.id, anchor: anchor)
    }

    private func distanceSquared(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let x = a.x - b.x, y = a.y - b.y
        return x * x + y * y
    }
}

struct BranchGraphScroll {
    let delta: CGSize
    let precise: Bool
    let gesture: Bool
    let command: Bool

    var zooms: Bool { !precise || !gesture || command }

    func applying(to camera: BranchGraphCamera, at point: CGPoint, in viewport: CGSize) -> BranchGraphCamera {
        if zooms {
            let direction = delta.height == 0 ? delta.width : delta.height
            let exponent = direction * (precise ? 0.012 : 0.16)
            let factor = exp(min(0.40, max(-0.40, exponent)))
            return camera.zoomed(by: factor, around: point, in: viewport)
        }
        return camera.panned(by: delta)
    }
}

enum BranchGraphZoomPercentage {
    static func display(_ scale: CGFloat, locale: Locale = .current) -> String {
        Double(scale).formatted(.percent.precision(.fractionLength(0...2)).locale(locale))
    }

    static func scale(from input: String, locale: Locale = .current) -> CGFloat? {
        let formatter = NumberFormatter()
        formatter.locale = locale
        let percentSign = formatter.percentSymbol ?? "%"
        var number = input.filter { !$0.unicodeScalars.allSatisfy { $0.properties.generalCategory == .format } }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let suffix = ["%", percentSign].first(where: { !$0.isEmpty && number.hasSuffix($0) }) {
            number = String(number.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        number = number.map { $0.wholeNumberValue.flatMap { (0...9).contains($0) ? String($0) : nil } ?? String($0) }.joined()
        let separator = locale.decimalSeparator ?? "."
        if separator != "." { number = number.replacingOccurrences(of: separator, with: ".") }
        guard number.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
              let value = Double(number), value.isFinite else { return nil }
        return min(BranchGraphCamera.maximumScale, max(BranchGraphCamera.minimumScale, CGFloat(value / 100)))
    }
}

struct BranchGraphInspectorSplit {
    static let dividerSize: CGFloat = 10

    let horizontal: Bool
    let minimum: CGFloat
    let maximum: CGFloat
    let defaultSize: CGFloat
    let size: CGFloat

    init(viewport: CGSize, preferredWidth: Double, preferredHeight: Double) {
        let wide = viewport.width >= 600
        horizontal = wide
        let available = max(0, (wide ? viewport.width : viewport.height) - Self.dividerSize)
        let lower = wide ? 260 : min(132, available * 0.42)
        let upper = wide ? max(lower, available - 315) : available - min(140, available * 0.32)
        minimum = lower
        maximum = max(lower, upper)
        let suggested = wide ? available * 0.38 : available * 0.52
        defaultSize = max(lower, min(upper, suggested))
        let preferred = wide ? preferredWidth : preferredHeight
        size = preferred > 0 ? max(lower, min(upper, CGFloat(preferred))) : defaultSize
    }
}
