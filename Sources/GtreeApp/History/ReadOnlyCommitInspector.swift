import GtreeCore
import SwiftUI

/// Inspect an immutable commit without changing the workspace's History selection.
struct ReadOnlyCommitInspector: View {
    let repository: URL
    let commitID: String
    let subject: String
    let git: GitService
    var backTitle: String? = nil
    var localOnly = false
    var messageHeightLimit: CGFloat = 102
    @Binding var rememberedPath: String?
    @Binding var wrap: Bool
    @Environment(\.translucentWorkspace) private var translucent
    @AppStorage("commitInspectorFileListWidth") private var savedFileListWidth: Double?
    @State private var draggedFileListWidth: Double?
    @State private var messageHeight: CGFloat = 38
    var close: (() -> Void)? = nil

    @State private var detail: CommitDetail?
    @State private var detailError: String?
    @State private var fileResult: FileResult?
    @State private var selection: Set<Int> = []
    @State private var query = ""
    @State private var showFileTree = true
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
        Panel(translucentOpacity: 0.14) {
            VStack(alignment: .leading, spacing: 10) {
                header
                if let detail {
                    message(detail.message)
                    if detail.files.isEmpty {
                        placeholder("This commit has no changed files.")
                    } else {
                        GeometryReader { geometry in
                            let split = CommitInspectorFileSplit(width: geometry.size.width,
                                                                 preferred: draggedFileListWidth ?? savedFileListWidth)
                            HStack(alignment: .top, spacing: 0) {
                                if let split {
                                    fileList(detail.files).frame(width: split.fileWidth)
                                    fileDivider(split)
                                }
                                diff(files: detail.files, showFilePanel: split != nil)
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
                let result = try await git.detail(repository, commitID, outputLimit: 2_000_000, localOnly: localOnly)
                try Task.checkCancellation()
                detail = result
            } catch {
                if !Task.isCancelled { detailError = error.localizedDescription }
            }
        }
        .task(id: file) { await loadFile(file) }
    }

    private func fileDivider(_ split: CommitInspectorFileSplit) -> some View {
        let preference = Binding(get: { Double(split.fileWidth) }, set: { draggedFileListWidth = $0 })
        return PaneDivider(width: preference, renderedWidth: split.fileWidth, direction: 1,
                           minimum: split.minimum, maximum: split.maximum, defaultWidth: Double(split.defaultWidth),
                           accessibilityName: "Resize changed files and file preview") { width in
            savedFileListWidth = width == Double(split.defaultWidth) ? nil : width
            draggedFileListWidth = nil
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let backTitle, let close {
                Button(action: close) {
                    Label(backTitle, systemImage: "chevron.left")
                }
                .buttonStyle(SoftButton(compact: true))
                .keyboardShortcut(.cancelAction)
            } else {
                Text("Commit Inspector").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            Text(commitID.prefix(8)).font(.caption.monospaced()).foregroundStyle(Theme.accent)
            if backTitle == nil, let close {
                GlyphButton(symbol: "xmark", label: "Close commit details", action: close)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func message(_ body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionTitle(text: "Commit message")
            ScrollView {
                Text(verbatim: body.isEmpty ? subject : body)
                    .font(.system(size: 12)).foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { messageHeight = $0 }
            }
            .frame(height: min(messageHeight, messageHeightLimit))
            .compactScrollbars()
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border.opacity(0.75)).allowsHitTesting(false))
    }

    private func fileList(_ files: [CommitFile]) -> some View {
        let visible = ChangedFileNavigation.filtered(files, path: \.path, query: query)
        return VStack(alignment: .leading, spacing: 6) {
            ChangedFileFilter(query: $query, showsFolders: $showFileTree, backgroundOpacity: translucent ? 0.27 : 0.68)
            ScrollView {
                ChangedFileRows(files: visible, path: \.path, status: { $0.status },
                                selectedID: file?.id, showFileTree: showFileTree,
                                query: query, collapsedFolders: $collapsed, compact: true) { rememberedPath = $0.path }
            }.compactScrollbars()
        }
    }

    private func diff(files: [CommitFile], showFilePanel: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let file {
                HStack(spacing: 6) {
                    if showFilePanel {
                        Label(file.path, systemImage: "doc.text")
                            .font(.system(size: 12)).foregroundStyle(Theme.text)
                            .lineLimit(1).truncationMode(.middle).help(file.path)
                        Spacer(minLength: 0)
                    } else {
                        ChangedFileChooser(files: files, path: \.path, status: { $0.status },
                                           selected: file, showFileTree: $showFileTree,
                                           collapsedFolders: $collapsed) { rememberedPath = $0.path }
                        Spacer(minLength: 0)
                    }
                    GlyphButton(symbol: wrap ? "text.alignleft" : "arrow.left.and.right",
                                label: wrap ? "Turn off line wrapping" : "Turn on line wrapping") { wrap.toggle() }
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
                            NativeDiffEditor(lines: fileResult.lines, source: false, wrap: wrap,
                                             scrollKey: file.path, scrollCache: scrollCache,
                                             accessibilityName: "Committed diff for \(file.path)", selection: $selection)
                        }
                    } else {
                        ProgressView("Reading committed diff…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.documentSurface().environment(\.translucentWorkspace, false)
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
            let patch = try await git.commitFileDiff(repository, commitID, file.path, original: file.original, localOnly: localOnly)
            try Task.checkCancellation()
            fileResult = FileResult(path: file.path, lines: UnifiedDiff(patch).lines)
        } catch {
            if !Task.isCancelled { fileResult = FileResult(path: file.path, lines: [], error: error.localizedDescription) }
        }
    }
}


struct CommitInspectorFileSplit {
    private static let dividerWidth: CGFloat = 10
    let minimum: CGFloat = 180
    let maximum: CGFloat
    let defaultWidth: CGFloat
    let fileWidth: CGFloat

    init?(width: CGFloat, preferred: Double? = nil) {
        guard width >= 550 else { return nil }
        maximum = width - Self.dividerWidth - 310
        defaultWidth = min(width * 0.42, 320, maximum)
        fileWidth = min(max(preferred.map { CGFloat($0) } ?? defaultWidth, minimum), maximum)
    }
}
