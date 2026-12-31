import SwiftUI
import AppKit
import GtreeCore

enum PreviewMode: String, CaseIterable {
    case unified = "Unified", split = "Split", file = "File"
}

private struct DiffPresentation {
    let document: UnifiedDiff
    let changeIDs: Set<Int>
    let additions: Int
    let deletions: Int

    init(_ patch: String) {
        document = UnifiedDiff(patch)
        var ids = Set<Int>()
        var added = 0, removed = 0
        for line in document.lines where line.isChange {
            ids.insert(line.id)
            if line.kind == .addition { added += 1 } else { removed += 1 }
        }
        changeIDs = ids
        additions = added
        deletions = removed
    }
}

struct DiffWorkspace: View {
    @ObservedObject var model: WorkspaceModel
    @Binding var mode: PreviewMode
    let scrollCache: DiffScrollCache
    @State private var wrap = true
    @State private var compactToolbar = false
    @State private var renderedMarkdown = true
    @State private var selection: Set<Int> = []
    @State private var sourceSelection: Set<Int> = []
    @State private var presentation = DiffPresentation("")
    @State private var sourceLines: [DiffLine] = []
    @State private var localMarkers = LocalReviewMarkers()
    @State private var expandedFindings: Set<InlineReviewItem.ID> = []
    @State private var markerScope: LocalReviewScope?
    @State private var completedFindingJump: UUID?
    @State private var findingReveal: DiffRevealRequest?
    @StateObject private var inlineDrafts = InlineReviewReplyDrafts()

    private struct LocalReviewScope: Equatable {
        let id: UUID
        let file: LocalReviewFile
    }

    private var localScope: LocalReviewScope? {
        guard let result = model.localReviewResult, !result.stale, result.repository == model.repo?.path,
              let selected = model.selectedFile, !model.previewLoading else { return nil }
        return LocalReviewScope(id: result.id, file: LocalReviewFile(selected.change, staged: selected.staged))
    }

    private var visibleMarkers: LocalReviewMarkers {
        markerScope == localScope ? localMarkers : .init()
    }

    private var localDiscussionActions: InlineReviewActions {
        InlineReviewActions(presentation: .init(scope: "Working tree", acceptsReplies: false,
                                                enabled: true, sample: false, composing: []),
                            drafts: inlineDrafts, collapse: { expandedFindings.subtract($0) },
                            submit: { _ in }, resolve: { _ in })
    }
    private var document: UnifiedDiff { presentation.document }
    private var path: String? { model.selectedFile?.change.path ?? model.commitFile?.path }
    private var isMarkdown: Bool { path.flatMap { SourceSyntax(path: $0) } == .markdown }
    private var previewKey: String {
        "\(model.repo?.path.path ?? "")|\(model.selectedFile?.staged ?? false)|\(model.commit?.id ?? "")|\(path ?? "")"
    }
    private var selectedChanges: Set<Int> {
        selection.intersection(presentation.changeIDs)
    }
    private var canEdit: Bool {
        guard let file = model.selectedFile else { return false }
        return document.supportsLineActions && file.change.supportsLineActions
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 0) {
                if let path {
                    header(path)
                    if mode != .file { selectionBar }
                    preview
                } else if model.repo?.changes.isEmpty == true, model.commit == nil {
                    VStack(spacing: 13) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 29, weight: .light)).foregroundStyle(Theme.accent)
                        Text("Working tree clean")
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                        Button("View History") { model.navigate(.history) }
                            .buttonStyle(SoftButton(active: true))
                    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 8) {
                        historyButton
                        Text("Working changes").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        Spacer(minLength: 0)
                    }.padding(12)
                    placeholder("Choose a changed file", "Select a file in the changes panel to inspect its patch.", symbol: "doc.text.magnifyingglass")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 380 } action: { compactToolbar = $0 }
        .onChange(of: previewKey) { _, _ in
            selection = []; sourceSelection = []
            if mode == .file && path != nil { model.loadFileContents() }
        }
        .onChange(of: mode) { _, newValue in
            if newValue != .unified { findingReveal = nil }
            if newValue == .file && path != nil { model.loadFileContents() }
        }
        .onChange(of: model.previewLoading) { _, loading in
            if !loading && mode == .file && path != nil { model.loadFileContents() }
        }
        .onChange(of: model.diff, initial: true) { _, patch in
            presentation = DiffPresentation(patch)
            updateLocalMarkers()
            selection = []
            if mode == .file && path != nil && !model.previewLoading { model.loadFileContents() }
        }
        .onChange(of: localScope, initial: true) { _, _ in updateLocalMarkers() }
        .onChange(of: model.localReviewNavigation) { _, _ in revealFinding() }
        .onChange(of: model.fileContents, initial: true) { _, contents in
            sourceLines = (contents ?? "").components(separatedBy: "\n").enumerated().map {
                DiffLine(id: $0.offset, text: $0.element, oldNumber: nil, newNumber: $0.offset + 1, kind: .context)
            }
            sourceSelection = []
        }
    }

    private func updateLocalMarkers() {
        guard let scope = localScope, let result = model.localReviewResult, presentation.document.raw == model.diff else {
            localMarkers = .init()
            markerScope = nil
            return
        }
        if markerScope != scope { expandedFindings = []; findingReveal = nil }
        localMarkers = result.items(for: scope.file, lines: document.lines)
        markerScope = scope
        if result.count(for: scope.file) > 0, localMarkers.isEmpty {
            model.markLocalReviewStale(id: result.id)
        } else {
            revealFinding()
        }
    }

    private func revealFinding() {
        guard let request = model.localReviewNavigation, request.id != completedFindingJump,
              localScope?.file == request.finding.file, markerScope == localScope,
              let line = visibleMarkers.unified.first(where: { $0.value.contains { $0.id == request.finding.item.id } })?.key
        else { return }
        completedFindingJump = request.id
        mode = .unified
        expandedFindings.insert(request.finding.item.id)
        findingReveal = DiffRevealRequest(lineID: line)
    }

    private func toggleFindings(_ items: [InlineReviewItem]) {
        let ids = Set(items.map(\.id))
        if ids.isSubset(of: expandedFindings) { expandedFindings.subtract(ids) }
        else { expandedFindings.formUnion(ids) }
    }

    private func expandedThreads(_ items: [Int: [InlineReviewItem]]) -> [Int: [InlineReviewItem]] {
        var result: [Int: [InlineReviewItem]] = [:]
        for (line, items) in items {
            let visible = items.filter { expandedFindings.contains($0.id) }
            if !visible.isEmpty { result[line] = visible }
        }
        return result
    }

    private var historyButton: some View {
        GlyphButton(symbol: "chevron.left", label: "Back to History") { model.navigate(.history) }
    }

    private var revisionBadge: some View {
        let historical = model.commitFile != nil
        let revision = historical ? (model.commit?.short ?? "Commit") : (model.selectedFile?.staged == true ? "Staged" : "Unstaged")
        return Text(revision)
            .font(.system(size: 10, weight: .medium, design: historical ? .monospaced : .default))
            .foregroundStyle(historical ? Theme.accent : Theme.secondary)
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(historical ? Theme.accent.opacity(0.08) : Theme.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))
            .fixedSize()
            .help(historical ? "Commit \(model.commit?.id ?? revision)" : "\(revision) working changes")
            .accessibilityLabel(historical ? "Commit \(revision)" : revision)
    }

    private func header(_ path: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: compactToolbar ? 5 : 9) {
                historyButton
                if !compactToolbar {
                    Image(systemName: "doc.text").foregroundStyle(Theme.accent)
                        .frame(width: 32, height: 32).background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text((path as NSString).lastPathComponent).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    let folder = (path as NSString).deletingLastPathComponent
                    Text(folder.isEmpty ? "Repository root" : folder).font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                }.help(path).layoutPriority(1)
                Spacer(minLength: 4)
                revisionBadge
                if let item = model.selectedFile {
                    FileStatus(status: item.staged ? item.change.index : item.change.worktree)
                    if !item.change.isUnmerged && !item.change.path.hasSuffix("/") {
                        Menu {
                            WorkingFileActions(model: model, change: item.change)
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.system(size: 13))
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .iconAction("Working file actions")
                    }
                }
                GlyphButton(symbol: "xmark", label: "Close preview", action: model.closePreview)
            }
            HStack(spacing: compactToolbar ? 4 : 8) {
                ReviewTabs(options: PreviewMode.allCases, selection: $mode) { $0.rawValue }
                    .frame(width: 190)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Preview mode")
                    .accessibilityValue("\(presentation.additions) additions, \(presentation.deletions) deletions")
                Spacer(minLength: 0)
                if !compactToolbar {
                    Text("+\(presentation.additions)").foregroundStyle(Theme.accent)
                    Text("−\(presentation.deletions)").foregroundStyle(Theme.red)
                }
                if mode != .file || !isMarkdown || !renderedMarkdown {
                    GlyphButton(symbol: wrap ? "text.alignleft" : "arrow.left.and.right", label: wrap ? "Turn off line wrapping" : "Turn on line wrapping", size: compactToolbar ? 25 : 30) { wrap.toggle() }
                }
                GlyphButton(symbol: "doc.on.doc", label: "Copy entire preview", size: compactToolbar ? 25 : 30) { copy(mode == .file ? (model.fileContents ?? "") : model.diff, message: "Preview copied") }
            }.font(.system(size: 11, weight: .medium, design: .monospaced))
        }.padding(.horizontal, 13).padding(.vertical, 10)
            .background(Theme.panelRaised.opacity(0.66))
    }

    private var selectionBar: some View {
        HStack(spacing: 7) {
            if selection.isEmpty {
                Image(systemName: "cursorarrow.click.2").foregroundStyle(Theme.muted).font(.system(size: 11))
                Text(compactToolbar ? "Select lines" : "Select text or line numbers")
                    .foregroundStyle(Theme.secondary).font(.system(size: 11)).lineLimit(1)
                    .help("Click line numbers to select a full line. Shift-click selects a range and Command-click toggles lines.")
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.system(size: 11))
                Text("\(selection.count) selected").foregroundStyle(Theme.text).font(.system(size: 11, weight: .medium))
                Button { copy(document.selectedText(selection), message: "Selected lines copied") } label: {
                    Label("Copy lines", systemImage: "doc.on.doc")
                }.buttonStyle(SoftButton(compact: true))
                GlyphButton(symbol: "xmark", label: "Clear line selection") { selection = [] }.frame(width: 24)
            }
            Spacer(minLength: 2)
            if canEdit, let file = model.selectedFile {
                Button {
                    model.applyLines(selectedChanges, action: file.staged ? .unstage : .stage)
                } label: {
                    let symbol = file.staged ? "minus.circle" : "plus.circle"
                    if compactToolbar { Image(systemName: symbol) }
                    else { Label(file.staged ? "Unstage lines" : "Stage lines", systemImage: symbol) }
                }.buttonStyle(SoftButton(active: !selectedChanges.isEmpty, compact: true))
                    .iconAction(file.staged ? "Unstage lines" : "Stage lines")
                    .disabled(selectedChanges.isEmpty || model.busy || model.previewLoading)
                if !file.staged {
                    Button {
                        model.applyLines(selectedChanges, action: .discard)
                    } label: {
                        Label("Discard", systemImage: "arrow.uturn.backward").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.red).padding(6)
                    }.buttonStyle(InteractiveStyle())
                        .disabled(selectedChanges.isEmpty || model.busy)
                        .accessibilityLabel("Discard selected lines").help("Discard selected unstaged lines")
                }
            } else if model.selectedFile != nil && !document.lines.isEmpty {
                Text("File-level actions only").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    .help("Binary files, renames, conflicts and mode changes require file-level operations.")
            }
        }.padding(.horizontal, 12).frame(height: 38)
            .background(Theme.canvas.opacity(0.60))
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border.opacity(0.7)).frame(height: 1) }
    }

    @ViewBuilder private var preview: some View {
        if mode == .file {
            if let contents = model.fileContents {
                VStack(spacing: 0) {
                    if isMarkdown {
                        HStack {
                            Spacer()
                            MarkdownModePicker(rendered: $renderedMarkdown)
                        }.padding(.horizontal, 12).padding(.vertical, 4)
                    }
                    if isMarkdown && renderedMarkdown {
                        MarkdownDocumentView(text: contents).id(previewKey)
                    } else {
                        NativeDiffEditor(lines: sourceLines, source: true, wrap: wrap, scrollKey: previewKey + "|file", scrollCache: scrollCache,
                            syntax: path.flatMap { SourceSyntax(path: $0) }, selection: $sourceSelection)
                    }
                }
                .documentSurface()
                .padding(8)
            } else if let error = model.fileContentsError {
                placeholder("File preview unavailable", error, symbol: "doc.badge.ellipsis")
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        } else if model.previewLoading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if document.lines.isEmpty {
            placeholder("No text changes", "This file has no displayable text patch.", symbol: "doc.text")
        } else if mode == .split {
            let markers = visibleMarkers
            SplitDiffView(lines: document.lines, wrap: wrap, selection: $selection,
                          oldReviewMarkers: markers.old.mapValues(\.count), newReviewMarkers: markers.new.mapValues(\.count),
                          oldMarkerStyles: markers.old.mapValues(ReviewLineMarker.init(items:)),
                          newMarkerStyles: markers.new.mapValues(ReviewLineMarker.init(items:)),
                          oldReviewThreads: expandedThreads(markers.old), newReviewThreads: expandedThreads(markers.new),
                          discussionActions: markers.isEmpty ? nil : localDiscussionActions,
                          onReviewMarker: markers.isEmpty ? nil : { id, old in
                              toggleFindings((old ? markers.old[id] : markers.new[id]) ?? [])
                          })
        } else {
            let markers = visibleMarkers.unified
            NativeDiffEditor(lines: document.lines, source: false, wrap: wrap, scrollKey: previewKey + "|diff",
                             scrollCache: scrollCache, reveal: markers.isEmpty ? nil : findingReveal,
                             reviewMarkers: markers.mapValues(\.count),
                             markerStyles: markers.mapValues(ReviewLineMarker.init(items:)),
                             reviewThreads: expandedThreads(markers),
                             discussionActions: markers.isEmpty ? nil : localDiscussionActions,
                             onReviewMarker: markers.isEmpty ? nil : { id in toggleFindings(markers[id] ?? []) },
                             selection: $selection)
        }
    }

    private func copy(_ text: String, message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.show(message)
    }

    private func placeholder(_ title: String, _ subtitle: String, symbol: String) -> some View {
        VStack(spacing: 13) {
            Image(systemName: symbol).font(.system(size: 29, weight: .light)).foregroundStyle(Theme.accent)
                .padding(16).background(Theme.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
