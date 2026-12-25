import Foundation
import SwiftUI

/// Reads one directory at a time, independently of the system Open/Save panel service.
struct RepositoryFolderBrowser {
    static func directory(at path: String) -> URL? {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/"), !expanded.contains("\0") else { return nil }
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
    }

    static func folders(in directory: URL) throws -> [URL] {
        let manager = FileManager.default
        return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            .filter { url in
                if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]), values.isSymbolicLink != true {
                    return values.isDirectory == true
                }
                var isDirectory: ObjCBool = false
                return manager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

struct RepositoryFolderPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var directory: URL
    @State private var path: String
    @State private var folders: [URL] = []
    @State private var selected: Set<URL> = []
    @State private var loadedDirectory: URL?
    @State private var error: String?
    @State private var invalidPath = false
    @State private var reload = UUID()
    let onOpen: ([URL]) -> Void

    init(startingAt directory: URL, onOpen: @escaping ([URL]) -> Void) {
        _directory = State(initialValue: directory)
        _path = State(initialValue: directory.path)
        self.onOpen = onOpen
    }

    private var loading: Bool { loadedDirectory != directory && error == nil }
    private var ready: Bool { loadedDirectory == directory && error == nil && !invalidPath && path == directory.path }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Open repositories").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
                Text("Browse to a local Git folder or select several folders to open together.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            HStack(spacing: 8) {
                Button { navigate(directory.deletingLastPathComponent()) } label: {
                    Image(systemName: "arrow.up").frame(width: 18)
                }.buttonStyle(SoftButton()).disabled(directory.path == "/").iconAction("Go to parent folder", unavailableReason: "Already at the root folder")
                Button { navigate(FileManager.default.homeDirectoryForCurrentUser) } label: {
                    Image(systemName: "house").frame(width: 18)
                }.buttonStyle(SoftButton()).iconAction("Go to home folder")
                TextField("Folder path", text: $path)
                    .textFieldStyle(.plain).padding(10)
                    .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                    .onSubmit(goToPath)
                    .accessibilityLabel("Folder path")
                    .onChange(of: path) { _, _ in invalidPath = false }
                Button("Go", action: goToPath).buttonStyle(SoftButton())
            }
            if invalidPath {
                Text("Enter an absolute folder path, such as ~/Projects.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            folderList
                .frame(minHeight: 230, maxHeight: .infinity)
                .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
            HStack(spacing: 10) {
                Text(selected.isEmpty ? "Open the current folder, or select folders above." : "\(selected.count) selected")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
                Button(selected.isEmpty ? "Open current folder" : "Open selected") {
                    let urls = selected.isEmpty ? [directory] : folders.filter { selected.contains($0) }
                    dismiss()
                    onOpen(urls)
                }.buttonStyle(AccentButton()).disabled(!ready)
            }
        }
        .padding(24)
        .frame(minWidth: 590, idealWidth: 650, minHeight: 435, idealHeight: 500)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
        .task(id: reload) { await loadFolders() }
    }

    private var folderList: some View {
        Group {
            if let error {
                VStack(spacing: 10) {
                    Image(systemName: "folder.badge.questionmark").font(.system(size: 25)).foregroundStyle(Theme.secondary)
                    Text("Unable to open this folder").font(.system(size: 14, weight: .medium))
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                    Button("Retry") { navigate(directory) }.buttonStyle(SoftButton(compact: true))
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if loading {
                ProgressView("Loading folders…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if folders.isEmpty {
                Text("No subfolders").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(folders, id: \.self) { folder in
                            HStack(spacing: 9) {
                                Button {
                                    if selected.contains(folder) { selected.remove(folder) } else { selected.insert(folder) }
                                } label: {
                                    Image(systemName: selected.contains(folder) ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(selected.contains(folder) ? Theme.accent : Theme.secondary)
                                        .frame(width: 25, height: 30)
                                }.buttonStyle(InteractiveStyle()).iconAction("\(selected.contains(folder) ? "Deselect" : "Select") \(folder.lastPathComponent)")
                                .accessibilityAddTraits(selected.contains(folder) ? .isSelected : [])
                                Button { navigate(folder) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                                        Text(folder.lastPathComponent).foregroundStyle(Theme.text).lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Theme.secondary)
                                    }.padding(.horizontal, 8).frame(height: 33).contentShape(Rectangle())
                                }.buttonStyle(InteractiveStyle()).accessibilityLabel("Browse \(folder.lastPathComponent)")
                            }.padding(.horizontal, 6)
                                .background(selected.contains(folder) ? Theme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        }
                    }.padding(7)
                }.compactScrollbars()
            }
        }
    }

    private func goToPath() {
        guard let target = RepositoryFolderBrowser.directory(at: path) else { invalidPath = true; return }
        navigate(target)
    }

    private func navigate(_ target: URL) {
        directory = target
        path = target.path
        invalidPath = false
        error = nil
        loadedDirectory = nil
        folders = []
        selected = []
        reload = UUID()
    }

    private func loadFolders() async {
        let requested = directory
        let request = reload
        let result = await Task.detached(priority: .userInitiated) {
            Result { try RepositoryFolderBrowser.folders(in: requested) }
        }.value
        guard !Task.isCancelled, reload == request else { return }
        switch result {
        case .success(let children):
            folders = children
            loadedDirectory = requested
        case .failure(let failure):
            error = failure.localizedDescription
        }
    }
}
