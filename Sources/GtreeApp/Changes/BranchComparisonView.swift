import AppKit
import GtreeCore
import SwiftUI

struct BranchComparisonView: View {
    @ObservedObject var model: WorkspaceModel
    let repository: Repository
    @State private var refresh = UUID()
    @State private var comparison: BranchComparison?
    @State private var selectedFile: CommitFile?
    @State private var patch = ""
    @State private var lines: [DiffLine] = []
    @State private var loading = false
    @State private var fileLoading = false
    @State private var error: String?
    @State private var fileError: String?
    @State private var split = false
    @State private var wrap = true
    @State private var filesVisible = true
    @State private var fileWidth = 260.0
    @State private var fileQuery = ""
    @State private var groupFilesByFolder = true
    @State private var collapsedFolders: Set<String> = []
    @State private var selectedLines: Set<Int> = []
    @State private var scrollCache = DiffScrollCache()

    private var fileKey: String {
        [comparison?.targetCommit ?? "", comparison?.sourceCommit ?? "", selectedFile?.id ?? ""].joined(separator: "|")
    }

    var body: some View {
        let branches = BranchComparisonSelection.branches(in: repository)
        let selection = model.comparisonSelection(for: repository, branches: branches)
        let source = branches.first { $0.id == selection.sourceID }
        let target = branches.first { $0.id == selection.targetID }
        let comparisonKey = [source?.id ?? "", target?.id ?? "", source?.commit ?? "", target?.commit ?? "",
                             refresh.uuidString].joined(separator: "|")
        return GeometryReader { geometry in
            let showFiles = filesVisible && geometry.size.width >= 680
            let width = min(max(180, fileWidth), geometry.size.width * 0.4)
            VStack(spacing: 9) {
                Panel { header(selection: selection, branches: branches) }
                HStack(spacing: 0) {
                    if showFiles {
                        Panel { fileList(hasBranches: source != nil && target != nil) }.frame(width: width)
                        PaneDivider(width: $fileWidth, renderedWidth: width, direction: 1, minimum: 180,
                                    maximum: max(180, geometry.size.width * 0.4), defaultWidth: 260)
                    }
                    Panel { preview(showFiles: showFiles) }
                }
            }
        }
        .task(id: comparisonKey) { await loadComparison(source: source, target: target) }
        .task(id: fileKey) { await loadFile() }
    }

    private func header(selection: BranchComparisonSelection, branches: [Ref]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Compare branches", systemImage: "arrow.left.arrow.right")
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                GlyphButton(symbol: "sidebar.left", label: filesVisible ? "Collapse changed files" : "Expand changed files") { filesVisible.toggle() }
                GlyphButton(symbol: "arrow.clockwise", label: "Refresh comparison") { refresh = UUID() }
            }
            HStack(alignment: .bottom, spacing: 12) {
                branchField("Source · after", selection: selection.sourceID, excluding: selection.targetID,
                            branches: branches) { id in
                    model.updateComparisonSelection(in: repository.path) { $0.selectSource(id) }
                }
                GlyphButton(symbol: "arrow.left.arrow.right", label: "Swap source and target") {
                    model.updateComparisonSelection(in: repository.path) {
                        $0 = BranchComparisonSelection(sourceID: selection.targetID, targetID: selection.sourceID)
                    }
                }
                .disabled(selection.sourceID == nil || selection.targetID == nil)
                branchField("Target · before", selection: selection.targetID, excluding: selection.sourceID,
                            branches: branches) { id in
                    model.updateComparisonSelection(in: repository.path) { $0.selectTarget(id) }
                }
            }
            if let comparison {
                HStack(spacing: 12) {
                    Label("\(comparison.sourceOnlyCommits) source-only commits", systemImage: "arrow.up").foregroundStyle(Theme.accent)
                    Label("\(comparison.targetOnlyCommits) target-only commits", systemImage: "arrow.down").foregroundStyle(Theme.secondary)
                    Text(comparison.stats.isEmpty ? "No file differences" : comparison.stats).foregroundStyle(Theme.muted)
                    Spacer(minLength: 0)
                }.font(.system(size: 11)).lineLimit(1)
                if !comparison.hasCommonAncestor {
                    Label("These branches have unrelated histories. Showing differences between their committed trees.", systemImage: "exclamationmark.circle")
                        .font(.system(size: 11)).foregroundStyle(Theme.amber)
                }
            }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true) }
        }.padding(14)
    }

    private func branchField(_ title: String, selection: String?, excluding other: String?,
                             branches: [Ref], action: @escaping (String) -> Void) -> some View {
        let indexed = Dictionary(uniqueKeysWithValues: branches.map { ($0.id, $0) })
        let name = selection.flatMap { indexed[$0]?.name }
        return VStack(alignment: .leading, spacing: 5) {
            SectionTitle(text: title)
            ReviewChooser(label: name ?? "Choose branch",
                          symbol: "arrow.triangle.branch", options: branches.filter { $0.id != other }.map(\.id),
                          selection: selection, action: action,
                          searchText: { id in indexed[id]?.name ?? id }, expanded: true) { id in
                if let branch = indexed[id] {
                    HStack {
                        Text(branch.name).font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        if branch.kind == "remote" { Text("Remote").font(.system(size: 10)).foregroundStyle(Theme.muted) }
                    }
                }
            }
            .accessibilityLabel(title)
            .accessibilityValue(name ?? "No branch selected")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fileList(hasBranches: Bool) -> some View {
        let visibleFiles = ChangedFileNavigation.filtered(comparison?.files ?? [], path: \.path, query: fileQuery)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(text: "Changed files")
                Spacer()
                if comparison != nil { CountBadge(value: visibleFiles.count) }
            }.padding(.horizontal, 12)
            if comparison != nil {
                ChangedFileFilter(query: $fileQuery, groupByFolder: $groupFilesByFolder).padding(.horizontal, 9)
                ScrollView {
                    ChangedFileRows(files: visibleFiles, path: \.path, status: { $0.status },
                                    selectedID: selectedFile?.id, groupByFolder: groupFilesByFolder,
                                    query: fileQuery, collapsedFolders: $collapsedFolders) { selectedFile = $0 }
                        .padding(.horizontal, 9)
                }.compactScrollbars()
            } else if !hasBranches {
                Text("Choose two branches to see changed files.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.horizontal, 12)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.vertical, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func preview(showFiles: Bool) -> some View {
        VStack(spacing: 0) {
            if let file = selectedFile {
                HStack(spacing: 8) {
                    if !showFiles {
                        ReviewChooser(label: file.path, symbol: "doc.text", options: comparison?.files ?? [],
                                      selection: selectedFile, action: { selectedFile = $0 },
                                      searchText: { $0.path }, searchPlaceholder: "Search files") { option in
                            Text(option.path).font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(1)
                        }
                    } else {
                        Label(file.path, systemImage: "doc.text").font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    ReviewTabs(options: [false, true], selection: $split) { $0 ? "Split" : "Unified" }
                        .frame(width: 130)
                    GlyphButton(symbol: wrap ? "text.alignleft" : "arrow.left.and.right", label: wrap ? "Turn off line wrapping" : "Turn on line wrapping") { wrap.toggle() }
                    GlyphButton(symbol: "doc.on.doc", label: "Copy diff") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(patch, forType: .string)
                    }.disabled(patch.isEmpty)
                }.foregroundStyle(Theme.text).padding(10).background(Theme.canvas.opacity(0.45))
                if fileLoading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                else if let fileError { placeholder(fileError, symbol: "exclamationmark.circle") }
                else if lines.isEmpty { placeholder("This file has no text diff.", symbol: "doc.text.magnifyingglass") }
                else if split { SplitDiffView(lines: lines, wrap: wrap, selection: $selectedLines) }
                else {
                    NativeDiffEditor(lines: lines, source: false, wrap: wrap, scrollKey: fileKey,
                                     scrollCache: scrollCache, selection: $selectedLines)
                }
            } else if loading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { placeholder(comparison?.files.isEmpty == true ? "The committed trees have no file differences." : "Choose two branches to compare.", symbol: "arrow.left.arrow.right") }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func placeholder(_ title: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(Theme.muted)
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadComparison(source: Ref?, target: Ref?) async {
        guard !Task.isCancelled else { return }
        comparison = nil
        selectedFile = nil
        error = nil
        loading = false
        guard let source, let target, source.id != target.id else { return }
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        do {
            let result = try await model.git.compareBranches(repository.path, source: source, target: target)
            try Task.checkCancellation()
            comparison = result
            selectedFile = result.files.first
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func loadFile() async {
        guard !Task.isCancelled else { return }
        patch = ""
        lines = []
        selectedLines = []
        fileError = nil
        fileLoading = false
        guard let comparison, let selectedFile else { return }
        fileLoading = true
        defer { if !Task.isCancelled { fileLoading = false } }
        do {
            let result = try await model.git.comparisonFileDiff(repository.path, comparison: comparison, file: selectedFile)
            try Task.checkCancellation()
            patch = result
            lines = UnifiedDiff(result).lines
        } catch {
            if !Task.isCancelled { fileError = error.localizedDescription }
        }
    }
}
