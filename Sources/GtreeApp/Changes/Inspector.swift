import SwiftUI
import GtreeCore
import AppKit

struct Inspector: View {
    @ObservedObject var model: WorkspaceModel
    let repo: Repository
    @State private var unstagedExpanded = true
    @State private var stagedExpanded = true
    @State private var composerExpanded = true
    @State private var fileQuery = ""
    @State private var commitFileQuery = ""
    @State private var commitGroupByFolder = false
    @State private var commitCollapsedFolders: Set<String> = []
    @State private var groupByFolder = true
    @State private var collapsedFolders: Set<String> = []
    var body: some View {
        Panel {
            if let commit = model.commit {
                details(commit)
            } else {
                GeometryReader { geometry in
                    if geometry.size.height < 530 {
                        ScrollView {
                            workingTree.frame(height: 530, alignment: .top).compactScrollbars()
                        }
                    } else {
                        workingTree
                    }
                }
            }
        }.frame(maxHeight: .infinity).onChange(of: model.commit?.id) { commitFileQuery = ""; commitCollapsedFolders.removeAll() }
    }

    private var workingTree: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 5) {
                    SectionTitle(text: "Working tree")
                    HStack(spacing: 8) {
                        Text("Changes").font(.system(size: 19, weight: .semibold)).tracking(-0.4).foregroundStyle(Theme.text)
                        CountBadge(value: repo.changes.count)
                    }
                }
                Spacer()
                GlyphButton(symbol: "arrow.clockwise", label: "Refresh changes", action: model.refresh)
            }.padding(16)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
                TextField("Filter changed files", text: $fileQuery).textFieldStyle(.plain).font(.system(size: 12))
                if !fileQuery.isEmpty { GlyphButton(symbol: "xmark", label: "Clear file filter") { fileQuery = "" }.frame(width: 22, height: 22) }
                GlyphButton(symbol: groupByFolder ? "folder.fill" : "list.bullet", label: groupByFolder ? "Show flat file list" : "Group files by folder") { groupByFolder.toggle() }
            }.padding(.horizontal, 9).frame(height: 34)
                .background(Theme.canvas.opacity(0.68), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border).allowsHitTesting(false))
                .padding(.horizontal, 13).padding(.bottom, 12)

            VStack(spacing: 0) {
                fileGroup("Unstaged", changes: repo.unstaged, staged: false, expanded: $unstagedExpanded)
                Rectangle().fill(Theme.border).frame(height: 1)
                fileGroup("Staged", changes: repo.staged, staged: true, expanded: $stagedExpanded)
                if !unstagedExpanded && !stagedExpanded { Spacer() }
            }.frame(maxHeight: .infinity, alignment: .top)
            commitForm
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fileGroup(_ title: String, changes: [Change], staged: Bool, expanded: Binding<Bool>) -> some View {
        let visible = changes.filter { fileQuery.isEmpty || $0.path.localizedCaseInsensitiveContains(fileQuery) }
        return VStack(spacing: 0) {
            HStack(spacing: 5) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold)).frame(width: 11)
                        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                        CountBadge(value: changes.count)
                        Spacer(minLength: 0)
                    }.foregroundStyle(Theme.secondary).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(InteractiveStyle()).accessibilityLabel((expanded.wrappedValue ? "Collapse " : "Expand ") + title)
                Button { model.run(staged ? .unstage(changes.map(\.path)) : .stageAll) } label: {
                    Text(staged ? "Unstage all" : "Stage all").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.accent).padding(6).contentShape(Rectangle())
                }.buttonStyle(InteractiveStyle()).disabled(changes.isEmpty || model.busy).opacity(changes.isEmpty ? 0.35 : 1)
            }.padding(.horizontal, 12).frame(height: 38).background(Theme.panelRaised.opacity(0.5))
            if expanded.wrappedValue {
                if visible.isEmpty {
                    Text(changes.isEmpty ? "No files" : "No matching files").font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .frame(maxHeight: changes.isEmpty ? 39 : .infinity, alignment: .top)
                } else {
                    ScrollView(showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            if groupByFolder {
                                let folders = Dictionary(grouping: visible) { file in
                                    let directory = (file.path as NSString).deletingLastPathComponent
                                    return directory == "." || directory.isEmpty ? "/" : directory
                                }
                                ForEach(folders.keys.sorted(), id: \.self) { folder in
                                    let key = title + folder
                                    Button {
                                        if collapsedFolders.contains(key) { collapsedFolders.remove(key) } else { collapsedFolders.insert(key) }
                                    } label: {
                                        HStack(spacing: 7) {
                                            Image(systemName: collapsedFolders.contains(key) ? "chevron.right" : "chevron.down").font(.system(size: 8, weight: .medium)).frame(width: 10)
                                            Image(systemName: "folder").font(.system(size: 11))
                                            Text(folder == "/" ? "Repository root" : folder).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            Text("\(folders[folder]?.count ?? 0)").fontDesign(.monospaced)
                                        }.font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
                                            .padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
                                    }.buttonStyle(InteractiveStyle()).help(folder)
                                    if !collapsedFolders.contains(key) || !fileQuery.isEmpty {
                                        VStack(spacing: 0) { ForEach(folders[folder] ?? []) { file in fileRow(file, staged: staged).overlay(alignment: .leading) { Rectangle().fill(Theme.muted.opacity(0.08)).frame(width: 10, height: 1).padding(.leading, 28).allowsHitTesting(false) } } }.overlay(alignment: .leading) { Rectangle().fill(Theme.muted.opacity(0.08)).frame(width: 1).padding(.leading, 28).allowsHitTesting(false) }
                                    }
                                }
                            } else {
                                ForEach(visible) { file in fileRow(file, staged: staged) }
                            }
                        }.padding(6).compactScrollbars()
                    }.frame(minHeight: 65, maxHeight: .infinity)
                }
            }
        }
    }

    private func fileRow(_ file: Change, staged: Bool) -> some View {
        let selected = model.selectedFile?.change.path == file.path && model.selectedFile?.staged == staged
        let status = staged ? file.index : file.worktree
        return HStack(spacing: 3) {
            Button { model.selectFile(file, staged: staged) } label: {
                HStack(spacing: 9) {
                    Image(systemName: "doc.text").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(URL(fileURLWithPath: file.path).lastPathComponent)
                            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(2).truncationMode(.middle)
                        if !groupByFolder && file.path.contains("/") {
                            Text(String(file.path.prefix(upTo: file.path.lastIndex(of: "/")!))).font(.system(size: 9)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    FileStatus(status: status)
                }.padding(.vertical, 7).padding(.leading, groupByFolder ? 46 : 10)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(InteractiveStyle()).help(file.path)
                .contextMenu {
                    Button(staged ? "Unstage file" : "Stage file") { model.run(staged ? .unstage([file.path]) : .stage([file.path])) }
                    Divider()
                    Button("Copy relative path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(file.path, forType: .string)
                        model.show("Relative path copied")
                    }
                    Button("Copy full path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(repo.path.appendingPathComponent(file.path).path, forType: .string)
                        model.show("File path copied")
                    }
                    Button("Reveal in Finder") {
                        let url = repo.path.appendingPathComponent(file.path)
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .disabled(!FileManager.default.fileExists(atPath: repo.path.appendingPathComponent(file.path).path))
                }
            Button { model.run(staged ? .unstage([file.path]) : .stage([file.path])) } label: {
                Image(systemName: staged ? "minus" : "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                    .frame(width: 30, height: 35).contentShape(Rectangle())
            }.buttonStyle(InteractiveStyle()).disabled(model.busy).help((staged ? "Unstage " : "Stage ") + file.path)
                .accessibilityLabel((staged ? "Unstage " : "Stage ") + file.path)
        }.background(selected ? Theme.panelRaised : .clear, in: RoundedRectangle(cornerRadius: 7))
            .overlay(alignment: .leading) { if selected { Capsule().fill(Theme.accent).frame(width: 2, height: 21).allowsHitTesting(false) } }
    }

    private var commitForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.15)) { composerExpanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: composerExpanded ? "chevron.down" : "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted)
                    Text("Commit changes").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    Spacer()
                    Text("\(repo.staged.count) staged").font(.system(size: 10)).foregroundStyle(Theme.muted)
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
            }.buttonStyle(InteractiveStyle()).accessibilityLabel(composerExpanded ? "Collapse commit composer" : "Expand commit composer")
            if composerExpanded {
            ZStack(alignment: .topLeading) {
                if model.message.isEmpty {
                    Text("Describe your changes…").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 8).padding(.vertical, 10).allowsHitTesting(false)
                }
                TextEditor(text: $model.message).font(.system(size: 12)).foregroundStyle(Theme.text)
                    .scrollContentBackground(.hidden).padding(5).frame(height: 64)
            }.background(Theme.canvas.opacity(0.68), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                .accessibilityLabel("Commit message")
            Button { model.run(.commit(model.message)) } label: {
                HStack {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
                    Text("Commit to \(repo.branch)").lineLimit(1)
                }.frame(maxWidth: .infinity)
            }.buttonStyle(AccentButton())
                .disabled(repo.staged.isEmpty || model.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy)
            HStack(spacing: 5) {
                Image(systemName: "lock").font(.system(size: 9))
                Text("Commits stay local until pushed.")
            }.font(.system(size: 10)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
            }
        }.padding(14)
            .background(Theme.panelRaised.opacity(0.55))
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 15, bottomTrailingRadius: 15))
            .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private func details(_ commit: Commit) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(text: "Commit details")
                    Text(commit.short).font(.system(size: 18, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.accent)
                }
                Spacer()
                GlyphButton(symbol: "doc.on.doc", label: "Copy commit hash") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(commit.id, forType: .string)
                    model.show("Commit hash copied")
                }
            }.padding(16)
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 15) {
                    Text(commit.subject).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 9) {
                        Avatar(commit: commit)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(commit.author).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(commit.email).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    Label(commit.date?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown date", systemImage: "clock")
                        .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    HStack(spacing: 5) {
                        Text("Parents").font(.system(size: 11)).foregroundStyle(Theme.muted)
                        ForEach(commit.parents, id: \.self) { parent in
                            Button(String(parent.prefix(7))) {
                                if let item = repo.commits.first(where: { $0.id == parent }) { model.select(item) }
                            }.buttonStyle(InteractiveStyle()).foregroundStyle(Theme.accent).font(.system(size: 11, design: .monospaced))
                        }
                    }
                    if !commit.refs.isEmpty {
                        HStack { ForEach(commit.refs, id: \.self) { RefPill(ref: $0) } }
                    }
                    HStack(spacing: 7) {
                        Button(action: model.newBranch) { Label("Branch", systemImage: "arrow.branch") }.buttonStyle(SoftButton(compact: true))
                        Button(action: model.newTag) { Label("Tag", systemImage: "tag") }.buttonStyle(SoftButton(compact: true))
                        Menu {
                            Button("Cherry-pick") { model.confirm("Cherry-pick commit", "Apply \(commit.short) to \(repo.branch).", action: .cherryPick(commit.id)) }
                            Button("Revert") { model.confirm("Revert commit", "Create a new commit reversing \(commit.short).", action: .revert(commit.id)) }
                        } label: { Image(systemName: "ellipsis").font(.system(size: 12)) }.menuStyle(.borderlessButton).fixedSize()
                    }
                    Rectangle().fill(Theme.border).frame(height: 1)
                    if let detail = model.commitDetail {
                        let visibleFiles = detail.files.filter { commitFileQuery.isEmpty || $0.path.localizedCaseInsensitiveContains(commitFileQuery) }
                        HStack {
                            Text("Changed files").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                            CountBadge(value: visibleFiles.count)
                            Spacer()
                        }
                        HStack(spacing: 7) { Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted); TextField("Filter changed files", text: $commitFileQuery).textFieldStyle(.plain).font(.system(size: 12)); if !commitFileQuery.isEmpty { GlyphButton(symbol: "xmark", label: "Clear file filter") { commitFileQuery = "" }.frame(width: 22, height: 22) }; GlyphButton(symbol: commitGroupByFolder ? "folder.fill" : "list.bullet", label: commitGroupByFolder ? "Show flat file list" : "Group files by folder") { commitGroupByFolder.toggle() } }.padding(.horizontal, 9).frame(height: 34).background(Theme.canvas.opacity(0.68), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border).allowsHitTesting(false))
                        if !commitFileQuery.isEmpty && visibleFiles.isEmpty { Text("No matching files").font(.system(size: 11)).foregroundStyle(Theme.muted) }
                        if commitGroupByFolder { commitFolderList(visibleFiles) } else { ForEach(visibleFiles) { file in commitFileRow(file, grouped: false) } }
                        if !detail.stats.isEmpty { Text(detail.stats).font(.system(size: 10)).foregroundStyle(Theme.muted) }
                    } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                }.padding(15).compactScrollbars()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func commitFolderList(_ files: [CommitFile]) -> some View {
        let folders = Dictionary(grouping: files) { file in let directory = (file.path as NSString).deletingLastPathComponent; return directory == "." || directory.isEmpty ? "/" : directory }
        return VStack(alignment: .leading, spacing: 3) { ForEach(folders.keys.sorted(), id: \.self) { folder in commitFolder(folder, files: folders[folder] ?? []) } }
    }
    private func commitFolder(_ folder: String, files: [CommitFile]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if commitCollapsedFolders.contains(folder) { commitCollapsedFolders.remove(folder) } else { commitCollapsedFolders.insert(folder) } } label: { HStack(spacing: 7) { Image(systemName: commitCollapsedFolders.contains(folder) && commitFileQuery.isEmpty ? "chevron.right" : "chevron.down"); Image(systemName: "folder"); Text(folder == "/" ? "Repository root" : folder).lineLimit(1).truncationMode(.middle); Spacer(); Text("\(files.count)").monospacedDigit() }.font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted).padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle()) }.buttonStyle(InteractiveStyle()).help(folder)
            if !commitCollapsedFolders.contains(folder) || !commitFileQuery.isEmpty { ForEach(files) { file in commitFileRow(file, grouped: true) } }
        }
    }
    private func commitFileRow(_ file: CommitFile, grouped: Bool) -> some View {
        Button { model.selectCommitFile(file) } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").foregroundStyle(Theme.muted)
                Text(grouped ? (file.path as NSString).lastPathComponent : file.path).font(.system(size: 11)).lineLimit(2).truncationMode(.middle).foregroundStyle(Theme.text)
                Spacer()
                FileStatus(status: file.status)
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted)
            }.padding(8).padding(.leading, grouped ? 18 : 0).frame(maxWidth: .infinity).contentShape(Rectangle()).background(model.commitFile == file ? Theme.soft : Theme.canvas, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(InteractiveStyle()).help(file.path)
    }
}

struct FileStatus: View {
    let status: String
    var body: some View {
        let added = ["A", "?"].contains(status)
        let color = added ? Theme.accent : status == "D" ? Theme.red : Theme.amber
        Text(status == "?" ? "U" : status).font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(color).padding(.horizontal, 5).padding(.vertical, 3)
            .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
    }
}
