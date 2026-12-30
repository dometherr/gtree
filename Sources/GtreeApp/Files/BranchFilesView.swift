import SwiftUI
import AppKit
import GtreeCore

struct BranchSnapshot: Equatable {
    let repository: URL
    let reference: String
    let commit: String?
    let workingCopy: Bool
    let changes: [Change]

    init(repository: Repository, reference: Ref?) {
        self.repository = repository.path
        workingCopy = reference == nil || reference?.id == "refs/heads/\(repository.branch)"
        self.reference = workingCopy ? "refs/heads/\(repository.branch)" : reference?.id ?? "HEAD"
        self.commit = workingCopy ? repository.headCommit : repository.refs.first { $0.id == reference?.id }?.commit
        changes = workingCopy ? repository.changes : []
    }

    func sharesHistory(with other: BranchSnapshot) -> Bool {
        repository == other.repository && reference == other.reference && workingCopy == other.workingCopy
    }
}

/// Keep the Files navigation state available when returning to the workspace.
struct BranchFileSession {
    let snapshot: BranchSnapshot
    let entries: [RepositoryTreeEntry]
    let expanded: Set<String>
    let selected: RepositoryTreeEntry?
    let preview: RepositoryFilePreview?
    let previewLines: [DiffLine]
    let search: String
    let wrap: Bool
    let renderedMarkdown: Bool
    let history: BranchFileHistory
    let scrollCache: DiffScrollCache
}

struct BranchFilesView: View {
    @ObservedObject var model: WorkspaceModel
    let repo: Repository
    @State private var loadedSnapshot: BranchSnapshot?
    @State private var entries: [RepositoryTreeEntry] = []
    @State private var expanded: Set<String> = []
    @State private var selected: RepositoryTreeEntry?
    @State private var preview: RepositoryFilePreview?
    @State private var treeError: String?
    @State private var previewError: String?
    @State private var search = ""
    @State private var revealPath: String?
    @State private var wrap = true
    @State private var renderedMarkdown = true
    @State private var history = BranchFileHistory()
    @State private var lineSelection: Set<Int> = []
    @State private var previewRefresh = 0
    @State private var previewLines: [DiffLine] = []
    @State private var scrollCache = DiffScrollCache()
    @Environment(\.translucentWorkspace) private var translucent
    @AppStorage("branchFilesWidth") private var treeWidth = 300.0

    init(model: WorkspaceModel, repo: Repository) {
        self.model = model
        self.repo = repo
        let target = BranchSnapshot(repository: repo, reference: model.ref)
        if let cached = model.branchFileSession(for: target) {
            _loadedSnapshot = State(initialValue: cached.snapshot)
            _entries = State(initialValue: cached.entries)
            _expanded = State(initialValue: cached.expanded)
            _selected = State(initialValue: cached.selected)
            _preview = State(initialValue: cached.snapshot.workingCopy ? nil : cached.preview)
            _previewLines = State(initialValue: cached.previewLines)
            _search = State(initialValue: cached.search)
            _wrap = State(initialValue: cached.wrap)
            _renderedMarkdown = State(initialValue: cached.renderedMarkdown)
            _history = State(initialValue: cached.history)
            _scrollCache = State(initialValue: cached.scrollCache)
        }
    }

    private var activeRef: Ref? {
        guard let id = model.ref?.id else { return nil }
        return repo.refs.first { $0.id == id }
    }

    private var branchName: String { activeRef?.name ?? model.ref?.name ?? repo.branch }
    private var snapshot: BranchSnapshot {
        BranchSnapshot(repository: repo, reference: model.ref)
    }

    private var previewKey: String? {
        guard loadedSnapshot == snapshot, let selected, selected.kind != .directory else { return nil }
        return "\(snapshot.repository.path)|\(snapshot.commit ?? "")|\(selected.path)|\(selected.objectID)"
    }

    private struct PreviewRequest: Equatable {
        let key: String?
        let refresh: Int
    }

    private var previewRequest: PreviewRequest {
        PreviewRequest(key: previewKey, refresh: previewRefresh)
    }

    private var fileCount: Int { entries.filter { $0.kind != .directory }.count }
    private var isMarkdown: Bool {
        selected?.kind == .file && selected.map { SourceSyntax(path: $0.path) == .markdown } == true
    }

    var body: some View {
        Panel {
            VStack(spacing: 0) {
                header
                Rectangle().fill(Theme.border).frame(height: 1)
                GeometryReader { geometry in
                    let previewMinimum = min(420, max(260, geometry.size.width * 0.58))
                    let maximumTreeWidth = max(185, min(600, geometry.size.width - previewMinimum - 10))
                    let width = min(max(185, treeWidth), maximumTreeWidth)
                    HStack(spacing: 0) {
                        tree(width: width).frame(width: width)
                        PaneDivider(width: $treeWidth, renderedWidth: width, direction: 1,
                            minimum: 185, maximum: maximumTreeWidth, defaultWidth: 300)
                        filePreview(compact: geometry.size.width - width - 10 < 480)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .task(id: snapshot) { await loadTree(snapshot) }
        .task(id: previewRequest) { await loadPreview(previewRequest, entry: selected) }
        .onReceive(model.workingFilesRefreshed) { path in
            if snapshot.workingCopy, path == repo.path, selected != nil { previewRefresh += 1 }
        }
        .onDisappear {
            guard let loadedSnapshot, treeError == nil else { return }
            model.saveBranchFileSession(BranchFileSession(snapshot: loadedSnapshot, entries: entries,
                expanded: expanded, selected: selected, preview: preview, previewLines: previewLines,
                search: search, wrap: wrap, renderedMarkdown: renderedMarkdown, history: history, scrollCache: scrollCache))
        }
        .onChange(of: search) { previous, current in
            if !previous.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let selected {
                revealFile(selected)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Branch files").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                HStack(spacing: 6) {
                    if snapshot.workingCopy {
                        Image(systemName: "folder").font(.system(size: 10))
                        Text("Working tree")
                    } else {
                        Image(systemName: "lock").font(.system(size: 10))
                        Text("Committed snapshot")
                        if let commit = snapshot.commit { Text(String(commit.prefix(8))).fontDesign(.monospaced) }
                    }
                }.font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            historyControls
            Spacer(minLength: 4)
            Menu {
                Button { model.browseFiles() } label: {
                    if snapshot.workingCopy { Label("Current branch · \(repo.branch)", systemImage: "checkmark") }
                    else { Text("Current branch · \(repo.branch)") }
                }
                ForEach(["local", "remote", "tag"], id: \.self) { kind in
                    let references = repo.refs.filter { $0.kind == kind && $0.id != "refs/heads/\(repo.branch)" }
                    if !references.isEmpty {
                        Divider()
                        ForEach(references) { ref in
                            Button {
                                model.browseFiles(at: ref)
                            } label: {
                                if model.ref?.id == ref.id { Label(ref.name, systemImage: "checkmark") }
                                else { Text(ref.name) }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.branch").foregroundStyle(Theme.accent)
                    Text(branchName).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.system(size: 9))
                }
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: 240)
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(Theme.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                .accessibilityLabel("Select branch to browse")
                .help("Choose a branch without switching the working tree")
        }.padding(14)
    }

    private func tree(width: CGFloat) -> some View {
        let rows = loadedSnapshot == snapshot ? visibleRows : []
        let changes = Dictionary(grouping: snapshot.changes) { change in
            change.index == "?" && change.path.hasSuffix("/") ? String(change.path.dropLast()) : change.path
        }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Text("FILES").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.muted)
                if loadedSnapshot == snapshot { CountBadge(value: fileCount) }
                Spacer()
                GlyphButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Collapse all folders") { expanded.removeAll() }
            }.padding(.horizontal, 10).padding(.top, 7)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Find a file…", text: $search).textFieldStyle(.plain).font(.system(size: 12))
                if !search.isEmpty {
                    GlyphButton(symbol: "xmark.circle.fill", label: "Clear file search") { search = "" }.frame(width: 22, height: 22)
                }
            }.padding(8)
                .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 7))
                .padding(.horizontal, 10)
            if loadedSnapshot != snapshot {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let treeError {
                statusMessage(treeError, symbol: "exclamationmark.circle")
            } else if !snapshot.workingCopy && snapshot.commit == nil {
                statusMessage("No committed files at this reference.", symbol: "folder")
            } else if rows.isEmpty {
                statusMessage(search.isEmpty ? "This tree is empty." : "No matching files.", symbol: "folder")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(rows) { row in
                                treeRow(row.entry, status: fileStatus(changes[row.entry.path] ?? []),
                                        depth: row.depth, width: width)
                                    .id(row.entry.path)
                            }
                        }.padding(.horizontal, 6).padding(.bottom, 8).compactScrollbars()
                    }
                    .task(id: revealPath) {
                        guard let path = revealPath else { return }
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(path, anchor: .center)
                        revealPath = nil
                    }
                }
            }
        }.frame(maxHeight: .infinity, alignment: .top)
    }

    private struct TreeRow: Identifiable {
        let entry: RepositoryTreeEntry
        let depth: Int
        var id: String { entry.id }
    }

    private var visibleRows: [TreeRow] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty {
            return entries.filter { $0.kind != .directory && $0.path.localizedCaseInsensitiveContains(term) }
                .map { TreeRow(entry: $0, depth: 0) }
        }
        let groups = Dictionary(grouping: entries, by: \.parentPath)
        var result: [TreeRow] = []
        func appendChildren(_ parent: String, depth: Int) {
            for entry in (groups[parent] ?? []).sorted(by: Self.treeOrder) {
                result.append(TreeRow(entry: entry, depth: depth))
                if entry.kind == .directory, expanded.contains(entry.path) {
                    appendChildren(entry.path, depth: depth + 1)
                }
            }
        }
        appendChildren("", depth: 0)
        return result
    }

    private static func treeOrder(_ lhs: RepositoryTreeEntry, _ rhs: RepositoryTreeEntry) -> Bool {
        if (lhs.kind == .directory) != (rhs.kind == .directory) { return lhs.kind == .directory }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    private func fileStatus(_ changes: [Change]) -> String? {
        if changes.contains(where: { $0.index == "?" }) { return "?" }
        guard let change = changes.first else { return nil }
        if change.isUnmerged { return "U" }
        if ["A", "R", "C"].contains(change.index) { return change.index }
        return change.isUnstaged ? change.worktree : change.index
    }

    private func treeRow(_ entry: RepositoryTreeEntry, status: String?, depth: Int, width: CGFloat) -> some View {
        let isDirectory = entry.kind == .directory
        let isSelected = selected?.path == entry.path
        return Button {
            if isDirectory {
                if expanded.contains(entry.path) { expanded.remove(entry.path) }
                else { expanded.insert(entry.path) }
            } else if selected != entry {
                selectFile(entry)
            }
        } label: {
            HStack(spacing: 7) {
                if isDirectory {
                    Image(systemName: expanded.contains(entry.path) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
                        .frame(width: 10)
                } else { Color.clear.frame(width: 10, height: 1) }
                Image(systemName: entrySymbol(entry)).font(.system(size: 13))
                    .foregroundStyle(isDirectory || isSelected ? Theme.accent : Theme.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name).font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Theme.accent : Theme.text).lineLimit(1)
                    if !search.isEmpty, !entry.parentPath.isEmpty {
                        Text(entry.parentPath).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let status { FileStatus(status: status).fixedSize().accessibilityHidden(true) }
            }.padding(.leading, min(CGFloat(depth) * 14, min(168, max(0, width - 110))) + 8)
                .padding(.trailing, 7).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isSelected ? Theme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(InteractiveStyle())
            .help(status.map { "\(entry.path) · \(Self.statusDescription($0))" } ?? entry.path)
            .accessibilityLabel(isDirectory ? "\(expanded.contains(entry.path) ? "Collapse" : "Expand") \(entry.path)" : entry.path)
            .accessibilityValue(status.map(Self.statusDescription) ?? "")
            .contextMenu {
                Button("Copy path") { copy(entry.path) }
                if !isDirectory && !snapshot.workingCopy { Button("Copy blob ID") { copy(entry.objectID) } }
            }
    }

    private static func statusDescription(_ status: String) -> String {
        switch status {
        case "?": "Untracked"
        case "A": "Added"
        case "R": "Renamed"
        case "C": "Copied"
        case "U": "Unmerged"
        case "T": "File type changed"
        default: "Modified"
        }
    }

    private func entrySymbol(_ entry: RepositoryTreeEntry) -> String {
        switch entry.kind {
        case .directory: "folder.fill"
        case .symbolicLink: "link"
        case .submodule: "square.on.square"
        case .file: "doc.text"
        }
    }

    @ViewBuilder private func filePreview(compact: Bool) -> some View {
        if loadedSnapshot == snapshot, let selected {
            VStack(spacing: 0) {
                Group {
                    if compact {
                        VStack(alignment: .leading, spacing: 6) {
                            fileIdentity(selected)
                            HStack(spacing: 6) {
                                fileSize(selected)
                                Spacer(minLength: 2)
                                fileActions
                            }
                        }
                    } else {
                        HStack(spacing: 9) {
                            fileIdentity(selected)
                            Spacer(minLength: 4)
                            fileSize(selected)
                            fileActions
                        }
                    }
                }
                .padding(12)
                .background(Theme.panelRaised.opacity(translucent ? 0.46 : 1))
                Rectangle().fill(Theme.border.opacity(0.55)).frame(height: 1)
                previewBody
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .documentSurface()
            .padding([.top, .trailing, .bottom], 8)
            .padding(.leading, 3)
        } else {
            statusMessage("Select a file to review its content at this branch.", symbol: "doc.text.magnifyingglass")
        }
    }

    private var historyControls: some View {
        HStack(spacing: 8) {
            Button { navigateHistory(forward: false) } label: {
                Label("Back", systemImage: "chevron.left").fixedSize()
            }
            .disabled(loadedSnapshot != snapshot || treeError != nil || !history.canGoBack)
            .help("Go back to the previous file")
            Button { navigateHistory(forward: true) } label: {
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
            .disabled(loadedSnapshot != snapshot || treeError != nil || !history.canGoForward)
            .accessibilityLabel("Forward")
            .help("Go forward to the next file")
        }
        .controlSize(.small)
    }

    private func fileIdentity(_ entry: RepositoryTreeEntry) -> some View {
        HStack(spacing: 9) {
            Image(systemName: entrySymbol(entry)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.middle)
                Text(entry.path).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
        }.help(entry.path)
    }

    @ViewBuilder private func fileSize(_ entry: RepositoryTreeEntry) -> some View {
        if let size = entry.size {
            Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                .font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }

    @ViewBuilder private var fileActions: some View {
        if case .text(let text) = preview {
            HStack(spacing: 5) {
                if isMarkdown { MarkdownModePicker(rendered: $renderedMarkdown) }
                if !isMarkdown || !renderedMarkdown {
                    GlyphButton(symbol: wrap ? "text.alignleft" : "arrow.left.and.right", label: wrap ? "Turn off line wrapping" : "Turn on line wrapping") { wrap.toggle() }
                }
                GlyphButton(symbol: "doc.on.doc", label: "Copy file contents") { copy(text) }
            }.fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder private var previewBody: some View {
        if let error = previewError {
            statusMessage(error, symbol: "exclamationmark.circle")
        } else if let preview, let key = previewKey {
            switch preview {
            case .text(let text):
                if text.isEmpty { statusMessage("Empty file", symbol: "doc") }
                else if isMarkdown && renderedMarkdown {
                    let position = history.current?.readingPosition
                    MarkdownDocumentView(text: text, anchor: history.current?.anchor, onRepositoryLink: { href in
                        guard history.current?.readingPosition === position else { return }
                        openRepositoryLink(href)
                    }, repositoryImage: repositoryImage, readingPosition: position)
                    .id(position?.id)
                    .id(key)
                }
                else {
                    NativeDiffEditor(lines: previewLines, source: true, wrap: wrap, scrollKey: key,
                        scrollCache: scrollCache, syntax: selected.flatMap { SourceSyntax(path: $0.path) }, selection: $lineSelection)
                }
            case .binary(let data):
                if let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFit().padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else { statusMessage("Binary file · no preview available", symbol: "doc.zipper") }
            case .tooLarge(let bytes):
                statusMessage("File is too large to preview (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))).", symbol: "doc")
            case .submodule(let commit):
                statusMessage("Submodule pinned to \(commit)", symbol: "square.on.square")
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func statusMessage(_ title: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 25, weight: .light)).foregroundStyle(Theme.muted)
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadTree(_ target: BranchSnapshot) async {
        guard loadedSnapshot != target || target.workingCopy || treeError != nil else { return }
        let previous = loadedSnapshot
        let sameReference = previous?.sharesHistory(with: target) == true
        if !sameReference {
            loadedSnapshot = nil; selected = nil; history = BranchFileHistory()
            expanded.removeAll(); search = ""
        }
        preview = nil; previewError = nil; treeError = nil; revealPath = nil
        do {
            let tree: [RepositoryTreeEntry]
            if target.workingCopy { tree = try await model.git.workingTree(target.repository, changes: target.changes) }
            else if let commit = target.commit { tree = try await model.git.repositoryTree(target.repository, commit: commit) }
            else { tree = [] }
            guard !Task.isCancelled, snapshot == target else { return }
            entries = tree
            expanded.formIntersection(Set(tree.filter { $0.kind == .directory }.map(\.path)))
            loadedSnapshot = target
            history.retainFiles(Set(tree.lazy.filter { $0.kind != .directory }.map(\.path)))
            selected = history.current.flatMap { location in
                tree.first { $0.path == location.path && $0.kind != .directory }
            }
            if selected != nil { previewRefresh += 1 }
        } catch {
            guard !Task.isCancelled, snapshot == target else { return }
            entries = []; selected = nil; treeError = error.localizedDescription; loadedSnapshot = target
        }
    }

    private func loadPreview(_ request: PreviewRequest, entry: RepositoryTreeEntry?) async {
        let target = snapshot
        guard let entry, request.key != nil, treeError == nil, target.workingCopy || preview == nil else { return }
        do {
            let result = try await readPreview(entry, in: target)
            guard !Task.isCancelled, previewRequest == request, snapshot == target else { return }
            previewError = nil
            guard preview != result else { return }
            lineSelection = []
            if case .text(let text) = result {
                previewLines = text.components(separatedBy: "\n").enumerated().map {
                    DiffLine(id: $0.offset, text: $0.element, oldNumber: nil, newNumber: $0.offset + 1, kind: .context)
                }
            } else { previewLines = [] }
            preview = result
        } catch {
            guard !Task.isCancelled, previewRequest == request, snapshot == target else { return }
            preview = nil
            previewError = error.localizedDescription
        }
    }

    private func readPreview(_ entry: RepositoryTreeEntry, in target: BranchSnapshot) async throws -> RepositoryFilePreview {
        if target.workingCopy { return try await model.git.workingFilePreview(target.repository, entry: entry) }
        return try await model.git.repositoryFilePreview(target.repository, entry: entry)
    }

    private func selectFile(_ entry: RepositoryTreeEntry, anchor: String? = nil) {
        history.open(entry.path, anchor: anchor)
        showFile(entry)
    }

    private func showFile(_ entry: RepositoryTreeEntry) {
        guard selected != entry else { return }
        selected = entry
        preview = nil; previewError = nil; lineSelection = []
    }

    private func navigateHistory(forward: Bool) {
        guard loadedSnapshot == snapshot, treeError == nil else { return }
        if forward { history.goForward() } else { history.goBack() }
        guard let location = history.current,
              let entry = entries.first(where: { $0.path == location.path && $0.kind != .directory }) else { return }
        search = ""
        showFile(entry)
        revealFile(entry)
    }

    private func openRepositoryLink(_ href: String) {
        guard loadedSnapshot == snapshot, let selected, let target = RepositoryDocumentLink(href: href, relativeTo: selected.path),
              let entry = entries.first(where: { $0.path == target.path && $0.kind != .directory }) else {
            model.show("Linked file is unavailable at this reference")
            return
        }
        search = ""
        selectFile(entry, anchor: target.fragment)
        revealFile(entry)
    }

    private func revealFile(_ entry: RepositoryTreeEntry) {
        var folder = entry.parentPath
        while !folder.isEmpty {
            expanded.insert(folder)
            folder = folder.lastIndex(of: "/").map { String(folder[..<$0]) } ?? ""
        }
        revealPath = entry.path
    }

    private func repositoryImage(_ href: String) async -> String? {
        let targetSnapshot = snapshot
        guard loadedSnapshot == targetSnapshot, let selected,
              let target = RepositoryDocumentLink(href: href, relativeTo: selected.path),
              let entry = entries.first(where: { $0.path == target.path && $0.kind == .file }) else { return nil }
        let mimeTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
            "gif": "image/gif", "webp": "image/webp", "svg": "image/svg+xml"]
        guard let mime = mimeTypes[(entry.path as NSString).pathExtension.lowercased()],
              let result = try? await readPreview(entry, in: targetSnapshot),
              loadedSnapshot == targetSnapshot, snapshot == targetSnapshot else { return nil }
        let data: Data
        switch result {
        case .binary(let bytes): data = bytes
        case .text(let text) where mime == "image/svg+xml": data = Data(text.utf8)
        default: return nil
        }
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.show("Copied to clipboard")
    }
}
