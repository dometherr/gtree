import SwiftUI
import GtreeCore
import AppKit

struct Inspector: View {
    @ObservedObject var model: WorkspaceModel
    let repo: Repository
    @State private var unstagedExpanded = true
    @State private var stagedExpanded = true
    @State private var composerExpanded = true
    @State private var amendRepository: URL?
    @State private var amendDraft: AmendDraft?
    @State private var amendError: String?
    @State private var fileQuery = ""
    @State private var commitFileQuery = ""
    @State private var commitShowsFileTree = true
    @State private var commitCollapsedFolders: Set<String> = []
    @State private var groupByFolder = true
    @State private var collapsedFolders: Set<String> = []
    var body: some View {
        Panel {
            if let commit = model.commit {
                details(commit)
            } else {
                GeometryReader { geometry in
                    let reviewHeight: CGFloat = model.tab == .changes && model.localReviewResult != nil ? 140 : 0
                    let minimumHeight: CGFloat = (isAmending && composerExpanded ? 680 : 530) + reviewHeight
                    if geometry.size.height < minimumHeight {
                        ScrollView {
                            workingTree.frame(height: minimumHeight, alignment: .top).compactScrollbars()
                        }
                    } else {
                        workingTree
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onChange(of: model.commit?.id) { commitFileQuery = ""; commitCollapsedFolders.removeAll() }
        .onChange(of: repo.path) { setAmending(false) }
        .task(id: amendRepository) { await loadAmendDraft() }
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
                if !repo.changes.isEmpty {
                    Button(action: model.newStash) { Label("Stash All", systemImage: "archivebox") }
                        .buttonStyle(SoftButton(compact: true)).disabled(model.busy || repo.operation != nil)
                }
                GlyphButton(symbol: "arrow.clockwise", label: "Refresh changes", action: model.refresh)
            }.padding(16)
            if model.tab == .changes {
                LocalReviewButton(model: model, repository: repo, busy: model.busy, connection: model.agentConnection)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 16).padding(.bottom, 12)
                if let result = model.localReviewResult, result.repository == repo.path {
                    LocalReviewSummary(result: result, select: model.openLocalFinding)
                        .id(result.id).padding(.horizontal, 13).padding(.bottom, 8)
                }
            }
            if repo.changes.isEmpty {
                Spacer(minLength: 0)
            } else {
                ChangedFileFilter(query: $fileQuery, showsFolders: $groupByFolder, usesNestedFolders: false)
                    .padding(.horizontal, 13).padding(.bottom, 12)

                VStack(spacing: 0) {
                    fileGroup("Unstaged", changes: repo.unstaged, staged: false, expanded: $unstagedExpanded)
                    Rectangle().fill(Theme.border).frame(height: 1)
                    fileGroup("Staged", changes: repo.staged, staged: true, expanded: $stagedExpanded)
                    if !unstagedExpanded && !stagedExpanded { Spacer() }
                }.frame(maxHeight: .infinity, alignment: .top)
            }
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
                if !staged {
                    Button("Discard All…", role: .destructive) {
                        model.requestDiscardAll()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.red).padding(5)
                    .buttonStyle(InteractiveStyle())
                    .disabled(changes.isEmpty || model.busy || repo.operation != nil)
                    .help("Discard all unstaged changes in this repository")
                }
                Button { model.run(staged ? .unstage(changes.map(\.path)) : .stageAll) } label: {
                    Text(staged ? "Unstage All" : "Stage All").font(.system(size: 11, weight: .medium))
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
        let findings = model.tab == .changes ? model.localReviewResult?.count(for: LocalReviewFile(file, staged: staged)) ?? 0 : 0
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
                    if findings > 0 {
                        Label("\(findings)", systemImage: "sparkles")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.violet)
                            .fixedSize().help("\(findings) private AI findings")
                            .accessibilityLabel("\(findings) private AI findings")
                    }
                    FileStatus(status: status)
                }.padding(.vertical, 7).padding(.leading, groupByFolder ? 46 : 10)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(InteractiveStyle()).help(file.path)
                .contextMenu {
                    Button(staged ? "Unstage file" : "Stage file") { model.run(staged ? .unstage([file.path]) : .stage([file.path])) }
                    Divider()
                    WorkingFileActions(model: model, change: file)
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
            }.buttonStyle(InteractiveStyle()).disabled(model.busy).iconAction((staged ? "Unstage " : "Stage ") + file.path)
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
                Toggle("Amend Last Commit", isOn: Binding(get: { isAmending }, set: { setAmending($0) }))
                    .toggleStyle(.checkbox).font(.system(size: 12)).foregroundStyle(Theme.text)
                    .disabled(model.busy || (!isAmending && !canStartAmend))
                if isAmending {
                    if let amendDraft {
                        AmendCommitFields(draft: amendDraft, isCurrent: isCurrent(amendDraft.plan))
                    } else if let amendError {
                        Text(amendError).font(.caption).foregroundStyle(Theme.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ProgressView("Reading the current commit…").controlSize(.small)
                    }
                } else {
                    CommitMessageEditor(message: $model.message, placeholder: "Describe your changes…")
                }
                Button(action: submitCommit) {
                    HStack {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
                        Text(isAmending ? "Amend Commit" : "Commit to \(repo.branch)").lineLimit(1)
                    }.frame(maxWidth: .infinity)
                }.buttonStyle(AccentButton()).disabled(!canSubmitCommit)
                if let operation = repo.operation {
                    Text(operation.canManage
                         ? "Use the \(operation.kind.rawValue.lowercased()) controls in Changes or History to continue."
                         : "Use Git in the terminal to continue the \(operation.kind.rawValue.lowercased()).")
                        .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "lock").font(.system(size: 9))
                        Text("Commits stay local until pushed.")
                    }.font(.system(size: 10)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
                }
            }
        }.padding(14)
            .background(Theme.panelRaised.opacity(0.55))
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 15, bottomTrailingRadius: 15))
            .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private var isAmending: Bool { amendRepository == repo.path }

    private var canStartAmend: Bool {
        repo.headCommit != nil && repo.operation == nil &&
            repo.refs.contains { $0.kind == "local" && $0.name == repo.branch }
    }

    private var canSubmitCommit: Bool {
        guard !model.busy, repo.operation == nil else { return false }
        if isAmending {
            guard let draft = amendDraft else { return false }
            return isCurrent(draft.plan) && draft.canSubmit
        }
        return !repo.staged.isEmpty && !model.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func isCurrent(_ plan: CommitAmendPlan) -> Bool {
        canStartAmend && plan.repository == repo.path && plan.branch == repo.branch && plan.head == repo.headCommit
    }

    private func setAmending(_ value: Bool) {
        amendDraft = nil
        amendError = nil
        amendRepository = value ? repo.path : nil
    }

    private func loadAmendDraft() async {
        guard let path = amendRepository else { return }
        do {
            let plan = try await model.git.amendPlan(path)
            guard !Task.isCancelled, amendRepository == path, model.repo?.path == path else { return }
            amendDraft = AmendDraft(plan: plan)
        } catch {
            guard !Task.isCancelled, amendRepository == path, model.repo?.path == path else { return }
            amendError = error.localizedDescription
        }
    }

    private func submitCommit() {
        guard canSubmitCommit else { return }
        if isAmending {
            guard let draft = amendDraft else { return }
            model.run(.amend(draft.plan, includeStaged: draft.includeStaged, message: draft.editedMessage),
                      in: repo.path, onSuccess: { setAmending(false) })
        } else {
            model.run(.commit(model.message), in: repo.path)
        }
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
                        } label: { Image(systemName: "ellipsis").font(.system(size: 12)) }.menuStyle(.borderlessButton).fixedSize().iconAction("More commit actions")
                    }
                    Rectangle().fill(Theme.border).frame(height: 1)
                    if let detail = model.commitDetail {
                        let visibleFiles = ChangedFileNavigation.filtered(detail.files, path: \.path, query: commitFileQuery)
                        HStack {
                            Text("Changed files").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                            CountBadge(value: visibleFiles.count)
                            Spacer()
                        }
                        ChangedFileFilter(query: $commitFileQuery, showsFolders: $commitShowsFileTree)
                        ChangedFileRows(files: visibleFiles, path: \.path, status: { $0.status },
                                        selectedID: model.commitFile?.id, showFileTree: commitShowsFileTree,
                                        query: commitFileQuery, collapsedFolders: $commitCollapsedFolders, compact: true,
                                        select: model.selectCommitFile)
                        if !detail.stats.isEmpty { Text(detail.stats).font(.system(size: 10)).foregroundStyle(Theme.muted) }
                    } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                }.padding(15).compactScrollbars()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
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
