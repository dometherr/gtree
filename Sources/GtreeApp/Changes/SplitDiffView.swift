import AppKit
import GtreeCore
import SwiftUI

struct SplitDiffView: View {
    let lines: [DiffLine]
    let wrap: Bool
    @Binding var selection: Set<Int>
    @State private var anchor: Int?
    @State private var beforeScroll = PinnedHorizontalScroll()
    @State private var afterScroll = PinnedHorizontalScroll()
    @State private var columnViewportWidth: CGFloat = 0
    @FocusState private var focused: Bool
    private let gutterWidth: CGFloat = 68

    private struct Pair: Identifiable {
        let id: Int
        let old: DiffLine?
        let new: DiffLine?
        let metadata: DiffLine?
    }

    private var pairs: [Pair] {
        var result: [Pair] = []
        var removed: [DiffLine] = []
        var added: [DiffLine] = []
        func flush() {
            for index in 0..<max(removed.count, added.count) {
                result.append(
                    Pair(
                        id: result.count, old: index < removed.count ? removed[index] : nil,
                        new: index < added.count ? added[index] : nil, metadata: nil))
            }
            removed.removeAll()
            added.removeAll()
        }
        for line in lines {
            switch line.kind {
            case .deletion:
                if !added.isEmpty { flush() }
                removed.append(line)
            case .addition: added.append(line)
            case .hunk, .note:
                flush()
                result.append(Pair(id: result.count, old: nil, new: nil, metadata: line))
            case .context:
                flush()
                result.append(Pair(id: result.count, old: line, new: line, metadata: nil))
            }
        }
        flush()
        return result
    }

    var body: some View {
        GeometryReader { geometry in
            let rows = pairs
            let maxLine = CGFloat(lines.map { $0.text.count }.max() ?? 0) * 7.5 + 65
            let width = wrap ? max(130, geometry.size.width / 2) : max(maxLine, geometry.size.width / 2)
            let contentHeight = max(0, geometry.size.height - 29)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text("Before").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
                    Text("After").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .frame(height: 29)
                .background(Theme.panelRaised.opacity(0.7))

                Group {
                    if wrap {
                        ScrollView(.vertical) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(rows) { pair in
                                    if let metadata = pair.metadata {
                                        Text(metadata.text)
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundStyle(Theme.violet).padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(Theme.panelRaised.opacity(0.6))
                                    } else {
                                        HStack(alignment: .top, spacing: 0) {
                                            cell(pair.old, old: true, width: width)
                                            cell(pair.new, old: false, width: width)
                                        }.fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .frame(minWidth: 2 * width, minHeight: contentHeight, alignment: .topLeading)
                            .background(CompactDiffScrollers().frame(width: 0, height: 0))
                        }
                    } else {
                        unwrappedColumns(rows: rows, width: width, viewport: geometry.size.width, height: contentHeight)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Theme.canvas.opacity(0.25))
                .overlay {
                    Rectangle().fill(Theme.border.opacity(0.6)).frame(width: 1)
                        .allowsHitTesting(false)
                }
            }
        }.focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onCopyCommand {
                let text = lines.filter { selection.contains($0.id) }.map(\.clipboardText).joined(separator: "\n")
                return text.isEmpty ? [] : [NSItemProvider(object: text as NSString)]
            }
    }

    private func unwrappedColumns(rows: [Pair], width: CGFloat, viewport: CGFloat, height: CGFloat) -> some View {
        let scrollbarHeight = PinnedHorizontalScroll.height
        let visibleHeight = max(0, height - scrollbarHeight)
        let rowsHeight = rows.reduce(CGFloat.zero) { $0 + ($1.metadata == nil ? 25 : 29) }
        let columnHeight = max(rowsHeight, visibleHeight)
        let footerWidth = columnViewportWidth > 0 ? min(viewport, columnViewportWidth) : viewport
        return VStack(spacing: 0) {
            ScrollView(.vertical) {
                GeometryReader { geometry in
                    let paneWidth = geometry.size.width / 2
                    HStack(alignment: .top, spacing: 0) {
                        unwrappedColumn(rows: rows, old: true, width: width, viewportWidth: paneWidth,
                                        height: columnHeight, scroll: beforeScroll)
                        unwrappedColumn(rows: rows, old: false, width: width, viewportWidth: paneWidth,
                                        height: columnHeight, scroll: afterScroll)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnViewportWidth = $0 }
                }
                .frame(height: columnHeight)
                .background(CompactDiffScrollers().frame(width: 0, height: 0))
            }
            .frame(height: visibleHeight)
            HStack(spacing: 0) {
                horizontalBar(beforeScroll, label: "Scroll before horizontally", width: footerWidth / 2)
                horizontalBar(afterScroll, label: "Scroll after horizontally", width: footerWidth / 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: scrollbarHeight)
        }
    }

    private func horizontalBar(_ scroll: PinnedHorizontalScroll, label: String, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: min(gutterWidth, width))
            PinnedHorizontalScroller(controller: scroll, label: label)
                .frame(width: max(0, width - gutterWidth), height: PinnedHorizontalScroll.height)
        }.frame(width: width)
    }

    // Both stacks use matching row heights so the gutter stays aligned while content scrolls.
    private func unwrappedColumn(rows: [Pair], old: Bool, width: CGFloat, viewportWidth: CGFloat,
                                 height: CGFloat, scroll: PinnedHorizontalScroll) -> some View {
        let contentWidth = max(1, width - gutterWidth)
        return HStack(alignment: .top, spacing: 0) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { pair in
                    if pair.metadata != nil {
                        Theme.panelRaised.opacity(0.6).frame(width: gutterWidth, height: 29)
                    } else {
                        cell(old ? pair.old : pair.new, old: old, width: gutterWidth, showContent: false)
                            .frame(height: 25)
                    }
                }
            }
            .frame(width: gutterWidth, height: height, alignment: .topLeading)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { pair in
                        if let metadata = pair.metadata {
                            Text(metadata.text)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.violet).padding(8)
                                .frame(width: contentWidth, height: 29, alignment: .leading)
                                .background(Theme.panelRaised.opacity(0.6))
                        } else {
                            cell(old ? pair.old : pair.new, old: old, width: contentWidth, showGutter: false)
                                .frame(height: 25)
                        }
                    }
                }
                .frame(width: contentWidth, height: height, alignment: .topLeading)
                .background(PinnedScrollAttachment(controller: scroll).frame(width: 0, height: 0))
            }
            .frame(width: max(1, viewportWidth - gutterWidth), height: height, alignment: .topLeading)
        }
        .frame(width: viewportWidth, height: height, alignment: .topLeading)
    }

    private func cell(_ line: DiffLine?, old: Bool, width: CGFloat, showGutter: Bool = true, showContent: Bool = true) -> some View {
        let selected = line.map { selection.contains($0.id) } ?? false
        let tint =
            line?.kind == .addition
            ? Theme.accent : line?.kind == .deletion ? Theme.red : Theme.muted
        let backgroundTint = line?.kind == .addition ? Theme.diffAdded : Theme.diffRemoved
        return HStack(alignment: .top, spacing: 7) {
            if let line {
                if showGutter {
                    Text((old ? line.oldNumber : line.newNumber).map(String.init) ?? "")
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                        .frame(width: 32, alignment: .trailing)
                    Text(line.kind == .addition ? "+" : line.kind == .deletion ? "-" : " ")
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(tint).frame(width: 10)
                }
                if showContent {
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: !wrap, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 5).padding(.horizontal, 6)
            .frame(width: width, alignment: .leading).frame(maxHeight: .infinity, alignment: .top)
            .background {
                if line?.isChange == true {
                    backgroundTint.opacity(Theme.diffBackgroundOpacity)
                }
                if selected {
                    (line?.isChange == true ? Color.white : Theme.accent).opacity(0.17)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if let line { choose(line) } }
            .contextMenu {
                if let line {
                    Button("Copy line") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(line.text, forType: .string)
                    }
                }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if let line { choose(line) } }
    }

    private func choose(_ line: DiffLine) {
        focused = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor {
            selection = Set(
                lines.filter { min(anchor, line.id)...max(anchor, line.id) ~= $0.id }.map(\.id))
        } else if flags.contains(.command) {
            if selection.contains(line.id) {
                selection.remove(line.id)
            } else {
                selection.insert(line.id)
            }
            anchor = line.id
        } else {
            selection = [line.id]
            anchor = line.id
        }
    }
}

/// Apply the compact native scroller size to the containing SwiftUI scroll view.
private struct CompactDiffScrollers: NSViewRepresentable {
    func makeNSView(context: Context) -> ScrollerView { ScrollerView() }

    func updateNSView(_ view: ScrollerView, context: Context) { view.configureScrollers() }

    final class ScrollerView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureScrollers()
        }

        func configureScrollers() {
            DispatchQueue.main.async { [weak self] in
                guard let scroll = self?.enclosingScrollView else { return }
                let scrollers = [scroll.horizontalScroller, scroll.verticalScroller].compactMap { $0 }
                let regular = scrollers.filter { $0.controlSize != .mini }
                guard !regular.isEmpty else { return }
                for scroller in regular { scroller.controlSize = .mini }
                scroll.tile()
            }
        }
    }
}
