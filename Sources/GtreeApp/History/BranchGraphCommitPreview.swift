import GtreeCore
import SwiftUI

struct BranchGraphCommitPreview: View {
    let commit: BranchGraphSnapshot.Node
    let context: String?
    let translucent: Bool

    private var subject: String { commit.subject.isEmpty ? String(commit.id.prefix(8)) : commit.subject }

    private var details: [String] {
        let author = commit.author.trimmingCharacters(in: .whitespacesAndNewlines)
        return [author.isEmpty ? nil : author, commit.date?.formatted(date: .abbreviated, time: .shortened), context]
            .compactMap { $0 }
    }

    var height: CGFloat { 36 + CGFloat(details.count) * 16 }

    var body: some View {
        Panel(translucentOpacity: 0.94) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: subject).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text).frame(height: 16, alignment: .leading)
                ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                    Text(verbatim: detail).font(.system(size: 11))
                        .foregroundStyle(Theme.secondary).frame(height: 13, alignment: .leading)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.86)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .environment(\.translucentWorkspace, translucent)
    }

    /// Prefer a full-width card above or below its target. In a short canvas
    /// the card can narrow to fit alongside the target without covering it.
    static func frame(height: CGFloat, near anchor: CGRect, in bounds: CGRect, avoiding controls: [CGRect] = []) -> CGRect? {
        let inset = BranchGraphCanvasMetrics.cornerRadius
        let area = bounds.insetBy(dx: inset, dy: inset)
        let width = min(256, area.width)
        let gap: CGFloat = 9
        guard !area.isEmpty, width >= 120, area.height >= height else { return nil }

        let obstacles = controls.map { $0.insetBy(dx: -3, dy: -3) }
        func fits(_ rect: CGRect) -> Bool { area.contains(rect) && !obstacles.contains { $0.intersects(rect) } }

        for y in [anchor.maxY + gap, anchor.minY - height - gap] {
            let x = max(area.minX, min(anchor.midX - width / 2, area.maxX - width))
            let candidate = CGRect(x: x, y: y, width: width, height: height)
            if fits(candidate) { return candidate }

            // Keep the card on the same side of the anchor and tuck it left of the overlay.
            let strip = CGRect(x: area.minX, y: y, width: area.width, height: height)
            let rightEdge = obstacles.filter { $0.intersects(strip) }.map { $0.minX - 1 }.min() ?? area.maxX
            let availableWidth = min(width, rightEdge - area.minX)
            if availableWidth >= 120 {
                let shifted = CGRect(x: min(x, rightEdge - availableWidth), y: y, width: availableWidth, height: height)
                if fits(shifted) { return shifted }
            }
        }

        let y = max(area.minY, min(anchor.midY - height / 2, area.maxY - height))
        let rightX = anchor.maxX + gap
        let leftEdge = anchor.minX - gap
        let rightWidth = min(width, area.maxX - rightX)
        let leftWidth = min(width, leftEdge - area.minX)
        var sides = [CGRect(x: rightX, y: y, width: max(0, rightWidth), height: height),
                     CGRect(x: leftEdge - max(0, leftWidth), y: y, width: max(0, leftWidth), height: height)]
        let strip = CGRect(x: area.minX, y: y, width: area.width, height: height)
        for obstruction in obstacles where obstruction.intersects(strip) {
            let availableEdge = min(leftEdge, obstruction.minX - 1)
            let widthLeftOfControls = min(width, availableEdge - area.minX)
            if widthLeftOfControls >= 120 {
                sides.append(CGRect(x: availableEdge - widthLeftOfControls, y: y,
                                    width: widthLeftOfControls, height: height))
            }
        }
        return sides.filter { $0.width >= 120 && fits($0) }.max { $0.width < $1.width }
    }
}
