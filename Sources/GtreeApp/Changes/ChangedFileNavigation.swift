import SwiftUI

enum ChangedFileNavigation {
    static func filtered<File>(_ files: [File], path: KeyPath<File, String>, query: String) -> [File] {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filter.isEmpty else { return files }
        return files.filter { $0[keyPath: path].localizedCaseInsensitiveContains(filter) }
    }

    static func folders<File>(_ files: [File], path: KeyPath<File, String>) -> [String: [File]] {
        Dictionary(grouping: files) { file in
            let directory = (file[keyPath: path] as NSString).deletingLastPathComponent
            return directory == "." || directory.isEmpty ? "/" : directory
        }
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

struct ChangedFileFilter: View {
    @Binding var query: String
    @Binding var groupByFolder: Bool
    var backgroundOpacity = 0.68

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            TextField("Filter changed files", text: $query).textFieldStyle(.plain).font(.system(size: 12))
            if !query.isEmpty {
                GlyphButton(symbol: "xmark", label: "Clear file filter") { query = "" }
                    .frame(width: 22, height: 22)
            }
            GlyphButton(symbol: groupByFolder ? "folder.fill" : "list.bullet",
                        label: groupByFolder ? "Show flat file list" : "Group files by folder") {
                groupByFolder.toggle()
            }
        }
        .padding(.horizontal, 9).frame(height: 34)
        .background(Theme.canvas.opacity(backgroundOpacity), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border).allowsHitTesting(false))
    }
}

/// The same file rows and collapsible folder groups for historical, comparison,
/// and hosted review changes. Each workspace supplies its own selection action.
struct ChangedFileRows<File: Identifiable>: View {
    let files: [File]
    let path: KeyPath<File, String>
    let status: (File) -> String
    let selectedID: File.ID?
    let groupByFolder: Bool
    let query: String
    @Binding var collapsedFolders: Set<String>
    var hasDiscussion: (File) -> Bool = { _ in false }
    let select: (File) -> Void

    private var filtering: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 3) {
            if files.isEmpty {
                Text(filtering ? "No matching files" : "No changed files")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            } else if groupByFolder {
                let folders = ChangedFileNavigation.folders(files, path: path)
                ForEach(groupedRows(folders)) { row in
                    switch row {
                    case .folder(let name, let count):
                        folderHeader(name, count: count)
                    case .file(let file):
                        fileRow(file, grouped: true)
                    }
                }
            } else {
                ForEach(files) { file in fileRow(file, grouped: false) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private enum GroupedRow: Identifiable {
        enum ID: Hashable { case folder(String), file(File.ID) }
        case folder(String, Int)
        case file(File)

        var id: ID {
            switch self {
            case .folder(let name, _): .folder(name)
            case .file(let file): .file(file.id)
            }
        }
    }

    private func groupedRows(_ folders: [String: [File]]) -> [GroupedRow] {
        folders.keys.sorted().flatMap { folder -> [GroupedRow] in
            let files = folders[folder] ?? []
            let header = GroupedRow.folder(folder, files.count)
            return filtering || !collapsedFolders.contains(folder) ? [header] + files.map(GroupedRow.file) : [header]
        }
    }

    private func folderHeader(_ folder: String, count: Int) -> some View {
        let expanded = filtering || !collapsedFolders.contains(folder)
        return Button {
            if collapsedFolders.contains(folder) { collapsedFolders.remove(folder) }
            else { collapsedFolders.insert(folder) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                Image(systemName: "folder")
                Text(folder == "/" ? "Repository root" : folder).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 3)
                Text("\(count)").monospacedDigit()
            }
            .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
            .padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
        }
        .buttonStyle(InteractiveStyle())
        .help(folder)
        .accessibilityLabel("\(expanded ? "Collapse" : "Expand") \(folder == "/" ? "Repository root" : folder)")
    }

    private func fileRow(_ file: File, grouped: Bool) -> some View {
        Button { select(file) } label: {
            ChangedFileRowContent(path: file[keyPath: path], status: status(file),
                                  grouped: grouped, hasDiscussion: hasDiscussion(file))
                .padding(8).padding(.leading, grouped ? 18 : 0)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .background(selectedID == file.id ? Theme.soft : Theme.canvas, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(InteractiveStyle()).help(file[keyPath: path])
        .accessibilityAddTraits(selectedID == file.id ? .isSelected : [])
    }
}

struct ChangedFileRowContent: View {
    let path: String
    let status: String
    var grouped = false
    var hasDiscussion = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text").foregroundStyle(Theme.muted)
            Text(grouped ? (path as NSString).lastPathComponent : path)
                .font(.system(size: 11)).lineLimit(2).truncationMode(.middle).foregroundStyle(Theme.text)
            Spacer(minLength: 3)
            if hasDiscussion {
                Image(systemName: "bubble.left").font(.system(size: 10)).foregroundStyle(Theme.accent)
                    .accessibilityLabel("Has line discussion")
            }
            FileStatus(status: status)
            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted)
        }
    }
}
