import SwiftUI

enum ChangedFileNavigation {
    static func filtered<File>(_ files: [File], path: KeyPath<File, String>, query: String) -> [File] {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filter.isEmpty else { return files }
        return files.filter { $0[keyPath: path].localizedCaseInsensitiveContains(filter) }
    }

    static func hostedStatus(_ status: String) -> String {
        switch status {
        case "added": "A"
        case "removed", "deleted": "D"
        case "renamed": "R"
        case "copied": "C"
        default: "M"
        }
    }
}

enum ChangedFileTreeRow<File: Identifiable>: Identifiable {
    enum ID: Hashable { case folder(String), file(File.ID) }

    case folder(path: String, depth: Int)
    case file(File, depth: Int)

    var id: ID {
        switch self {
        case .folder(let path, _): .folder(path)
        case .file(let file, _): .file(file.id)
        }
    }

    static func visibleRows(_ files: [File], path: KeyPath<File, String>,
                            collapsedFolders: Set<String>) -> [Self] {
        let filesByParent = Dictionary(grouping: files) { parent(of: $0[keyPath: path]) }
        var foldersByParent: [String: [String]] = [:]
        var seenFolders: Set<String> = []
        for parentPath in filesByParent.keys {
            var folder = parentPath
            while !folder.isEmpty, seenFolders.insert(folder).inserted {
                let parentPath = parent(of: folder)
                foldersByParent[parentPath, default: []].append(folder)
                folder = parentPath
            }
        }

        var rows: [Self] = []
        rows.reserveCapacity(files.count + seenFolders.count)
        func appendChildren(of folder: String, depth: Int) {
            for child in (foldersByParent[folder] ?? []).sorted() {
                rows.append(.folder(path: child, depth: depth))
                if !collapsedFolders.contains(child) {
                    appendChildren(of: child, depth: depth + 1)
                }
            }
            for file in filesByParent[folder] ?? [] {
                rows.append(.file(file, depth: depth))
            }
        }
        appendChildren(of: "", depth: 0)
        return rows
    }

    private static func parent(of path: String) -> String {
        let scalars = path.unicodeScalars
        guard let separator = scalars.lastIndex(of: "/") else { return "" }
        return String(scalars[..<separator])
    }
}

struct ChangedFileFilter: View {
    @Binding var query: String
    @Binding var showsFolders: Bool
    var usesNestedFolders = true
    var backgroundOpacity = 0.68

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            TextField("Filter changed files", text: $query).textFieldStyle(.plain).font(.system(size: 12))
            if !query.isEmpty {
                GlyphButton(symbol: "xmark", label: "Clear file filter") { query = "" }
                    .frame(width: 22, height: 22)
            }
            GlyphButton(symbol: showsFolders ? "folder.fill" : "list.bullet",
                        label: showsFolders ? "Show flat file list" : (usesNestedFolders ? "Show file tree" : "Group files by folder")) {
                showsFolders.toggle()
            }
        }
        .padding(.horizontal, 9).frame(height: 34)
        .background(Theme.canvas.opacity(backgroundOpacity), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border).allowsHitTesting(false))
    }
}

/// The same file rows and collapsible folders for historical, comparison,
/// and hosted review changes. Each workspace supplies its own selection action.
struct ChangedFileRows<File: Identifiable>: View {
    let files: [File]
    let path: KeyPath<File, String>
    let status: (File) -> String
    let selectedID: File.ID?
    let showFileTree: Bool
    let query: String
    @Binding var collapsedFolders: Set<String>
    var compact = false
    var hasDiscussion: (File) -> Bool = { _ in false }
    let select: (File) -> Void

    private var filtering: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 3) {
            if files.isEmpty {
                Text(filtering ? "No matching files" : "No changed files")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            } else if showFileTree {
                ForEach(ChangedFileTreeRow.visibleRows(files, path: path,
                        collapsedFolders: filtering ? [] : collapsedFolders)) { row in
                    switch row {
                    case .folder(let folder, let depth):
                        folderHeader(folder, depth: depth)
                    case .file(let file, let depth):
                        fileRow(file, depth: depth, inTree: true)
                    }
                }
            } else {
                ForEach(files) { file in fileRow(file, depth: 0, inTree: false) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func folderHeader(_ folder: String, depth: Int) -> some View {
        let expanded = filtering || !collapsedFolders.contains(folder)
        return Button {
            if collapsedFolders.contains(folder) { collapsedFolders.remove(folder) }
            else { collapsedFolders.insert(folder) }
        } label: {
            HStack(spacing: compact ? 5 : 7) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold)).frame(width: 10)
                Image(systemName: "folder").foregroundStyle(Theme.accent)
                Text((folder as NSString).lastPathComponent)
                    .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
            .padding(.horizontal, 8).padding(.vertical, 7)
            .padding(.leading, indent(depth)).contentShape(Rectangle())
        }
        .buttonStyle(InteractiveStyle())
        .disabled(filtering)
        .help(folder)
        .accessibilityLabel(filtering ? folder : "\(expanded ? "Collapse" : "Expand") \(folder)")
    }

    private func indent(_ depth: Int) -> CGFloat {
        compact ? min(CGFloat(depth) * 8, 40) : min(CGFloat(depth) * 14, 70)
    }

    private func fileRow(_ file: File, depth: Int, inTree: Bool) -> some View {
        let filePath = file[keyPath: path]
        let fileStatus = status(file)
        let discussed = hasDiscussion(file)
        return Button { select(file) } label: {
            ChangedFileRowContent(path: filePath, status: fileStatus,
                                  showsBasename: inTree, hasDiscussion: discussed, compact: compact)
                .padding(.horizontal, compact ? 6 : 8).padding(.vertical, 8)
                .padding(.leading, inTree ? indent(depth) + (compact ? 15 : 17) : 0)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .background(selectedID == file.id ? Theme.soft : Theme.canvas, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(InteractiveStyle()).help(filePath)
        .accessibilityLabel(filePath)
        .accessibilityValue(discussed ? "\(fileStatus), Has line discussion" : fileStatus)
        .accessibilityAddTraits(selectedID == file.id ? .isSelected : [])
    }
}

/// Keeps changed-file browsing available when there is no room for the sidebar.
struct ChangedFileChooser<File: Identifiable>: View {
    let files: [File]
    let path: KeyPath<File, String>
    let status: (File) -> String
    let selected: File?
    @Binding var showFileTree: Bool
    @Binding var collapsedFolders: Set<String>
    var hasDiscussion: (File) -> Bool = { _ in false }
    let select: (File) -> Void
    @State private var presented = false
    @State private var query = ""

    var body: some View {
        Button { query = ""; presented.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                Text(selected.map { $0[keyPath: path] } ?? "Choose changed file")
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .accessibilityLabel("Choose changed file")
        .accessibilityValue(selected.map { $0[keyPath: path] } ?? "")
        .buttonStyle(SoftButton(active: presented, compact: true))
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(spacing: 7) {
                ChangedFileFilter(query: $query, showsFolders: $showFileTree)
                    .padding(.horizontal, 7)
                ScrollView {
                    ChangedFileRows(files: ChangedFileNavigation.filtered(files, path: path, query: query),
                                    path: path, status: status, selectedID: selected?.id,
                                    showFileTree: showFileTree, query: query, collapsedFolders: $collapsedFolders,
                                    compact: true, hasDiscussion: hasDiscussion) { file in
                        presented = false
                        select(file)
                    }.padding(.horizontal, 7)
                }.compactScrollbars()
            }
            .padding(.vertical, 7)
            .frame(width: 270, height: 300)
            .background(Theme.panel)
        }
        .tint(Theme.accent)
    }
}

private struct ChangedFileRowContent: View {
    let path: String
    let status: String
    var showsBasename = false
    var hasDiscussion = false
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 5 : 8) {
            Image(systemName: "doc.text").foregroundStyle(Theme.muted)
            Text(showsBasename ? (path as NSString).lastPathComponent : path)
                .font(.system(size: 11)).lineLimit(compact ? 3 : 2)
                .truncationMode(.middle).foregroundStyle(Theme.text).layoutPriority(1)
            Spacer(minLength: 3)
            if hasDiscussion {
                Image(systemName: "bubble.left").font(.system(size: 10)).foregroundStyle(Theme.accent)
                    .accessibilityLabel("Has line discussion")
            }
            FileStatus(status: status).fixedSize()
            if !compact {
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted)
            }
        }
    }
}
