import AppKit
import GtreeCore
import SwiftUI

struct BranchComparisonView: View {
    @ObservedObject var model: WorkspaceModel
    let repository: Repository
    @State private var sourceID = ""
    @State private var targetID = ""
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
    @State private var selectedLines: Set<Int> = []
    @State private var scrollCache = DiffScrollCache()

    private var branches: [Ref] {
        let remoteHeads = Set(repository.remotes.map { "refs/remotes/\($0)/HEAD" })
        return repository.refs.filter { $0.kind == "local" || ($0.kind == "remote" && !remoteHeads.contains($0.id)) }
    }

    private var comparisonKey: String {
        [sourceID, targetID, branches.first { $0.id == sourceID }?.commit ?? "",
         branches.first { $0.id == targetID }?.commit ?? "", refresh.uuidString].joined(separator: "|")
    }

    private var fileKey: String {
        [comparison?.targetCommit ?? "", comparison?.sourceCommit ?? "", selectedFile?.id ?? ""].joined(separator: "|")
    }

    var body: some View {
        GeometryReader { geometry in
            let showFiles = filesVisible && geometry.size.width >= 680
            let width = min(max(180, fileWidth), geometry.size.width * 0.4)
            VStack(spacing: 9) {
                Panel { header }
                HStack(spacing: 0) {
                    if showFiles {
                        Panel { fileList }.frame(width: width)
                        PaneDivider(width: $fileWidth, renderedWidth: width, direction: 1, minimum: 180,
                                    maximum: max(180, geometry.size.width * 0.4), defaultWidth: 260)
                    }
                    Panel { preview(showFiles: showFiles) }
                }
            }
        }
        .onChange(of: model.comparisonRequest, initial: true) { _, request in
            if let request, request.repository == repository.path {
                sourceID = request.sourceID
            } else if sourceID.isEmpty {
                sourceID = branches.first { $0.kind == "local" && $0.name == repository.branch }?.id ?? branches.first?.id ?? ""
            }
            if targetID.isEmpty || targetID == sourceID {
                targetID = branches.first { $0.id != sourceID && $0.kind == "local" && $0.name == "main" }?.id
                    ?? branches.first { $0.id != sourceID }?.id ?? ""
            }
        }
        .task(id: comparisonKey) { await loadComparison() }
        .task(id: fileKey) { await loadFile() }
    }

    private var header: some View {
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
                branchField("Target · before", selection: $targetID, excluding: sourceID)
                GlyphButton(symbol: "arrow.left.arrow.right", label: "Swap source and target") {
                    let previous = sourceID
                    sourceID = targetID
                    targetID = previous
                }
                .disabled(sourceID.isEmpty || targetID.isEmpty)
                branchField("Source · after", selection: $sourceID, excluding: targetID)
            }
            if let comparison {
                HStack(spacing: 12) {
                    Label("\(comparison.targetOnlyCommits) target-only commits", systemImage: "arrow.down").foregroundStyle(Theme.secondary)
                    Label("\(comparison.sourceOnlyCommits) source-only commits", systemImage: "arrow.up").foregroundStyle(Theme.accent)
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

    private func branchField(_ title: String, selection: Binding<String>, excluding other: String) -> some View {
        let choices = branches
        let indexed = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
        return VStack(alignment: .leading, spacing: 5) {
            SectionTitle(text: title)
            ReviewChooser(label: indexed[selection.wrappedValue]?.name ?? "Choose branch",
                          symbol: "arrow.triangle.branch", options: choices.filter { $0.id != other }.map(\.id),
                          selection: selection.wrappedValue.isEmpty ? nil : selection.wrappedValue,
                          action: { selection.wrappedValue = $0 },
                          searchText: { id in indexed[id]?.name ?? id }, expanded: true) { id in
                if let branch = indexed[id] {
                    HStack {
                        Text(branch.name).font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        if branch.kind == "remote" { Text("Remote").font(.system(size: 10)).foregroundStyle(Theme.muted) }
                    }
                }
            }.accessibilityLabel(title)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fileList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(text: "Changed files")
                Spacer()
                CountBadge(value: comparison?.files.count ?? 0)
            }.padding(.horizontal, 12)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(comparison?.files ?? []) { file in
                        Button { selectedFile = file } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.text").foregroundStyle(Theme.muted)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text((file.path as NSString).lastPathComponent).foregroundStyle(Theme.text).lineLimit(1)
                                    Text((file.path as NSString).deletingLastPathComponent).font(.system(size: 10))
                                        .foregroundStyle(Theme.muted).lineLimit(1)
                                }.font(.system(size: 12))
                                Spacer(minLength: 0)
                                FileStatus(status: file.status)
                            }.padding(9).background(selectedFile == file ? Theme.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(InteractiveStyle(radius: 8)).help(file.path)
                    }
                }.padding(.horizontal, 7)
            }.compactScrollbars()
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
                    GlyphButton(symbol: wrap ? "text.alignleft" : "arrow.left.and.right", label: "Toggle line wrapping") { wrap.toggle() }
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

    private func loadComparison() async {
        guard !Task.isCancelled else { return }
        comparison = nil
        selectedFile = nil
        error = nil
        loading = false
        guard let source = branches.first(where: { $0.id == sourceID }),
              let target = branches.first(where: { $0.id == targetID }), source.id != target.id else { return }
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
