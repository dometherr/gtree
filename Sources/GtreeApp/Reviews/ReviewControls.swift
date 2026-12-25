import SwiftUI

/// Compact, emerald-accented choices that share the workspace's hover treatment.
struct ReviewTabs<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { option in
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: 11, weight: selection == option ? .semibold : .medium))
                        .foregroundStyle(selection == option ? Theme.accent : Theme.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .background(selection == option ? Theme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(InteractiveStyle(radius: 7))
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border.opacity(0.75), lineWidth: 1))
    }
}

struct ReviewChooser<Option: Hashable, Row: View>: View {
    let label: String
    var symbol = ""
    let options: [Option]
    let selection: Option?
    let action: (Option) -> Void
    var searchText: ((Option) -> String)? = nil
    var searchPlaceholder = "Search branches"
    var expanded = false
    var compact: Bool? = nil
    var minimumHeight: CGFloat? = nil
    @ViewBuilder let row: (Option) -> Row
    @State private var presented = false
    @State private var query = ""

    var body: some View {
        Button { query = ""; presented.toggle() } label: {
            HStack(spacing: 6) {
                if !symbol.isEmpty { Image(systemName: symbol) }
                Text(label).lineLimit(1).truncationMode(.middle)
                if expanded { Spacer(minLength: 6) }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .buttonStyle(SoftButton(active: presented, compact: compact ?? !expanded, minimumHeight: minimumHeight))
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(spacing: 3) {
                if searchText != nil {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                        TextField(searchPlaceholder, text: $query).textFieldStyle(.plain)
                    }.padding(9).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).padding(7)
                }
                ViewThatFits(in: .vertical) {
                    choices.fixedSize(horizontal: false, vertical: true)
                    ScrollView { choices }.compactScrollbars()
                }
            }
            .frame(width: expanded ? 300 : 248)
            .frame(maxHeight: 320)
            .background(Theme.panel)
        }
        .tint(Theme.accent)
    }

    private var filteredOptions: [Option] {
        guard let searchText, !query.isEmpty else { return options }
        return options.filter { searchText($0).localizedCaseInsensitiveContains(query) }
    }

    private var choices: some View {
        VStack(spacing: 3) {
            ForEach(filteredOptions, id: \.self) { option in
                Button { presented = false; action(option) } label: {
                    HStack(spacing: 8) {
                        row(option).frame(maxWidth: .infinity, alignment: .leading)
                        if selection != nil {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                                .opacity(selection == option ? 1 : 0)
                                .frame(width: 13)
                        }
                    }.padding(8).contentShape(Rectangle())
                }.buttonStyle(InteractiveStyle(radius: 7))
            }
            if filteredOptions.isEmpty { Text(query.isEmpty ? "No available choices" : "No matching choices").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(10) }
        }.padding(7)
    }
}


/// Keep a single identity for each action across width changes. Alternative
/// view trees are expensive to measure and reconcile on every divider event.
struct ReviewActionLayout: Layout {
    private let spacing: CGFloat = 6

    static func rows(width: CGFloat, sizes: [CGSize], spacing: CGFloat = 6) -> [Range<Int>] {
        guard !sizes.isEmpty else { return [] }
        if sizes.count == 4 {
            let firstPair = sizes[0].width + spacing + sizes[1].width
            let secondPair = sizes[2].width + spacing + sizes[3].width
            if firstPair + spacing + secondPair <= width { return [0..<4] }
            if max(firstPair, secondPair) <= width { return [0..<2, 2..<4] }
        }
        var rows: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            let next = used + (index == start ? 0 : spacing) + size.width
            if index > start && next > width {
                rows.append(start..<index)
                start = index
                used = size.width
            } else { used = next }
        }
        rows.append(start..<sizes.count)
        return rows
    }

    struct Cache {
        var sizes: [CGSize]
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let rows = Self.rows(width: proposal.width ?? .greatestFiniteMagnitude, sizes: cache.sizes)
        let widths = rows.map { row in row.reduce(0) { $0 + cache.sizes[$1].width } + CGFloat(max(0, row.count - 1)) * spacing }
        let heights = rows.map { row in row.map { cache.sizes[$0].height }.max() ?? 0 }
        return CGSize(width: widths.max() ?? 0, height: heights.reduce(0, +) + CGFloat(max(0, rows.count - 1)) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var y = bounds.minY
        for row in Self.rows(width: proposal.width ?? bounds.width, sizes: cache.sizes) {
            var x = bounds.minX
            let height = row.map { cache.sizes[$0].height }.max() ?? 0
            for i in row {
                let size = cache.sizes[i]
                subviews[i].place(at: CGPoint(x: x, y: y + (height - size.height) / 2), anchor: .topLeading,
                                  proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += height + spacing
        }
    }
}

/// Lay out the title beside the action group when there is room, otherwise
/// wrap it above the same action group. No duplicate interactive controls.
struct ReviewRequestHeaderLayout: Layout {
    private let spacing: CGFloat = 8
    private let minimumTitleWidth: CGFloat = 150

    private func geometry(width: CGFloat?, subviews: Subviews) -> (CGSize, CGSize, Bool, CGFloat) {
        let idealActions = subviews[1].sizeThatFits(.unspecified)
        let width = width.flatMap { $0.isFinite ? max(0, $0) : nil }
            ?? (subviews[0].sizeThatFits(.unspecified).width + spacing + idealActions.width)
        let horizontal = width >= minimumTitleWidth + spacing + idealActions.width
        let titleWidth = horizontal ? max(0, width - spacing - idealActions.width) : width
        let title = subviews[0].sizeThatFits(ProposedViewSize(width: titleWidth, height: nil))
        let actions = horizontal ? idealActions : subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return (title, actions, horizontal, width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (title, actions, horizontal, width) = geometry(width: proposal.width, subviews: subviews)
        return CGSize(width: width, height: horizontal ? max(title.height, actions.height) : title.height + spacing + actions.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (title, actions, horizontal, width) = geometry(width: bounds.width, subviews: subviews)
        let titleWidth = horizontal ? width - spacing - actions.width : width
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: titleWidth, height: nil))
        let origin = horizontal ? CGPoint(x: bounds.maxX - actions.width, y: bounds.minY) : CGPoint(x: bounds.minX, y: bounds.minY + title.height + spacing)
        subviews[1].place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(width: horizontal ? actions.width : width, height: nil))
    }
}


/// A lightweight pulsing placeholder only for data that has not arrived yet.
/// Cached content remains visible during a background refresh.
struct ReviewLoadingSkeleton: View {
    enum Kind {
        case requests, files, preview, discussions

        var label: String {
            switch self {
            case .requests: "Loading requests"
            case .files: "Loading changed files"
            case .preview: "Loading diff preview"
            case .discussions: "Loading discussions"
            }
        }
    }

    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(kind.label).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
            VStack(alignment: .leading, spacing: 8) {
                switch kind {
                case .requests:
                    card(lines: [52, 144, 90])
                case .files:
                    ForEach(0..<7) { index in
                        HStack(spacing: 8) {
                            block(height: 13, width: 13)
                            block(height: 10, width: index.isMultiple(of: 3) ? 105 : 150)
                            Spacer(minLength: 4)
                            block(height: 12, width: 15)
                        }.padding(7)
                            .background(Theme.canvas.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                    }
                case .preview:
                    block(height: 18, width: 220)
                    block(height: 11, width: 320)
                    Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 7)
                    ForEach(0..<12) { index in
                        HStack(spacing: 16) {
                            block(height: 10, width: 24)
                            block(height: 10, width: CGFloat(130 + (index * 79) % 420))
                            Spacer(minLength: 0)
                        }.padding(.vertical, 3)
                    }
                case .discussions:
                    card(lines: [85, 240, 190])
                    card(lines: [100, 210, 150])
                    card(lines: [70, 170, 120])
                }
            }
            .opacity(bright ? 0.92 : 0.45)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.95).repeatForever(autoreverses: true), value: bright)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(maxHeight: kind == .preview ? .infinity : nil, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.label)
        .onAppear { bright = true }
    }

    private func block(height: CGFloat, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Theme.panelRaised)
            .frame(maxWidth: width).frame(height: height)
    }

    private func card(lines: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, width in
                block(height: index == 0 ? 12 : 10, width: width)
            }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.canvas.opacity(0.50), in: RoundedRectangle(cornerRadius: 10))
    }
}
