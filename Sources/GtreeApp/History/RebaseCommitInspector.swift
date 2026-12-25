import GtreeCore
import SwiftUI

/// A read-only preview of a commit in the plan, independent of the workspace's History selection.
struct RebaseCommitInspector: View {
    let repository: URL
    let commit: RebaseInstruction
    let git: GitService
    let detailOnly: Bool
    @Binding var rememberedPath: String?
    let close: () -> Void

    @State private var detail: CommitDetail?
    @State private var detailError: String?
    @State private var fileResult: FileResult?
    @State private var selection: Set<Int> = []
    @State private var query = ""
    @State private var groupByFolder = true
    @State private var collapsed: Set<String> = []
    @State private var scrollCache = DiffScrollCache()

    private struct FileResult {
        let path: String
        let lines: [DiffLine]
        var error: String? = nil
    }

    private var file: CommitFile? {
        detail?.files.first(where: { $0.path == rememberedPath }) ?? detail?.files.first
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                header
                if let detail {
                    message(detail.message)
                    if detail.files.isEmpty {
                        placeholder("This commit has no changed files.")
                    } else {
                        GeometryReader { geometry in
                            let showFilePanel = geometry.size.width >= 550
                            HStack(alignment: .top, spacing: 9) {
                                if showFilePanel { fileList(detail.files).frame(width: 180) }
                                diff(files: detail.files, showFilePanel: showFilePanel)
                            }
                        }
                    }
                } else if let detailError {
                    placeholder(detailError, symbol: "exclamationmark.circle")
                } else {
                    ProgressView("Reading commit…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .task {
            do {
                let result = try await git.detail(repository, commit.id, outputLimit: 2_000_000)
                try Task.checkCancellation()
                detail = result
            } catch {
                if !Task.isCancelled { detailError = error.localizedDescription }
            }
        }
        .task(id: file) { await loadFile(file) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Label("Back to plan", systemImage: "chevron.left")
            }
            .buttonStyle(SoftButton(compact: true))
            .keyboardShortcut(detailOnly ? .cancelAction : nil)
            Spacer(minLength: 0)
            Text(commit.id.prefix(8)).font(.caption.monospaced()).foregroundStyle(Theme.accent)
        }
    }

    private func message(_ body: String) -> some View {
        let text = Text(verbatim: body.isEmpty ? commit.subject : body)
            .font(.system(size: 12)).foregroundStyle(Theme.text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        return VStack(alignment: .leading, spacing: 4) {
            SectionTitle(text: "Commit message")
            ViewThatFits(in: .vertical) {
                text.fixedSize(horizontal: false, vertical: true)
                ScrollView { text }.compactScrollbars()
            }
            .frame(maxHeight: 94)
        }
    }

    private func fileList(_ files: [CommitFile]) -> some View {
        let visible = ChangedFileNavigation.filtered(files, path: \.path, query: query)
        return VStack(alignment: .leading, spacing: 6) {
            ChangedFileFilter(query: $query, groupByFolder: $groupByFolder)
            ScrollView {
                ChangedFileRows(files: visible, path: \.path, status: { $0.status },
                                selectedID: file?.id, groupByFolder: groupByFolder,
                                query: query, collapsedFolders: $collapsed) { rememberedPath = $0.path }
            }.compactScrollbars()
        }
    }

    private func diff(files: [CommitFile], showFilePanel: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let file {
                if showFilePanel {
                    Label(file.path, systemImage: "doc.text")
                        .font(.system(size: 12)).foregroundStyle(Theme.text)
                        .lineLimit(1).truncationMode(.middle).help(file.path)
                } else {
                    ReviewChooser(label: file.path, symbol: "doc.text", options: files, selection: file,
                                  action: { rememberedPath = $0.path }, searchText: \.path,
                                  searchPlaceholder: "Search changed files", expanded: true) { item in
                        HStack(spacing: 7) {
                            FileStatus(status: item.status)
                            Text(verbatim: item.path).font(.system(size: 12)).lineLimit(1)
                        }
                    }
                    .accessibilityLabel("Changed file")
                    .accessibilityValue(file.path)
                }
                if let original = file.original {
                    Text(verbatim: (file.status == "C" ? "Copied from " : "Renamed from ") + original)
                        .font(.caption).foregroundStyle(Theme.secondary)
                        .lineLimit(1).truncationMode(.middle).help(original)
                }
                Group {
                    if let fileResult, fileResult.path == file.path {
                        if let error = fileResult.error { placeholder(error, symbol: "exclamationmark.circle") }
                        else if fileResult.lines.isEmpty { placeholder("This file has no text diff.") }
                        else {
                            NativeDiffEditor(lines: fileResult.lines, source: false, wrap: true,
                                             scrollKey: file.path, scrollCache: scrollCache,
                                             accessibilityName: "Committed diff for \(file.path)", selection: $selection)
                        }
                    } else {
                        ProgressView("Reading committed diff…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.documentSurface()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func placeholder(_ text: String, symbol: String = "doc.text.magnifyingglass") -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            .multilineTextAlignment(.center).padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadFile(_ file: CommitFile?) async {
        guard let file, !Task.isCancelled else { return }
        selection = []
        fileResult = nil
        do {
            let patch = try await git.commitFileDiff(repository, commit.id, file.path, original: file.original)
            try Task.checkCancellation()
            fileResult = FileResult(path: file.path, lines: UnifiedDiff(patch).lines)
        } catch {
            if !Task.isCancelled { fileResult = FileResult(path: file.path, lines: [], error: error.localizedDescription) }
        }
    }
}
