import SwiftUI
import AppKit
import GtreeCore

struct Sidebar: View {
    @ObservedObject var model: WorkspaceModel
    let repo: Repository
    @State private var branchQuery = ""
    @State private var collapsedBranchFolders: Set<String> = []
    @State private var hiddenGroups: Set<String> = ["Remotes", "Stashes", "Worktrees"]
    var body: some View {
        Panel(translucentOpacity: 0.34) {
            GeometryReader { geometry in
                if geometry.size.height < 450 {
                    ScrollView {
                        sidebarContent(compact: true).compactScrollbars()
                    }
                } else {
                    sidebarContent(compact: false)
                }
            }
        }
    }

    private func sidebarContent(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                SectionTitle(text: "Workspace")
                Spacer()
                GlyphButton(symbol: "plus", label: "Open repository", action: model.chooseRepository)
            }.padding(.horizontal, 5)
            Button(action: model.chooseRepository) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9).fill(Theme.soft).frame(width: 37, height: 37)
                        Image(systemName: "folder.fill").font(.system(size: 15)).foregroundStyle(Theme.accent)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(repo.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(repo.path.path.contains("/.gtree/") || repo.name == "Canopy" ? "Sample repository" : "Local repository")
                            .font(.system(size: 10)).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Theme.muted)
                }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.canvas.opacity(0.56), in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Theme.border))
            }.buttonStyle(InteractiveStyle())
            VStack(spacing: 4) {
                ForEach(WorkspaceTab.sidebarTabs, id: \.self) { tab in
                    nav(tab, count: tab == .changes ? repo.changes.count : nil)
                }
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            HStack {
                SectionTitle(text: "References")
                Spacer()
                GlyphButton(symbol: "plus", label: "Create branch", action: model.newBranch)
            }.padding(.horizontal, 5)
            BranchSearchField(query: $branchQuery)
            if compact {
                referenceGroups
            } else {
                ScrollView(showsIndicators: false) { referenceGroups }
            }
            HStack(spacing: 7) {
                Image(systemName: "lock.shield").foregroundStyle(Theme.muted)
                Text("Local workspace").font(.system(size: 10)).foregroundStyle(Theme.muted)
                Spacer()
                EmeraldDot()
            }.padding(7)
        }
        .padding(12).frame(maxHeight: .infinity, alignment: .top)
    }

    private var referenceGroups: some View {
        VStack(alignment: .leading, spacing: 11) {
            refsGroup("Branches", "point.topleft.down.curvedto.point.bottomright.up", repo.refs.filter { $0.kind == "local" })
            refsGroup("Remotes", "network", repo.refs.filter { $0.kind == "remote" })
            refsGroup("Tags", "tag", repo.refs.filter { $0.kind == "tag" })
            groupHeader("Stashes", "archivebox", repo.stashes.count)
            if !hiddenGroups.contains("Stashes") {
                ForEach(repo.stashes) { stash in
                    Button { model.confirm("Apply stash", "Restore \(stash.id) into your working tree.", action: .stashApply(stash.id)) } label: {
                        Text(stash.message).lineLimit(1).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 13).padding(.vertical, 3)
                    }.buttonStyle(InteractiveStyle())
                }
            }
            groupHeader("Worktrees", "square.on.square", repo.worktrees.count)
            if !hiddenGroups.contains("Worktrees") {
                ForEach(repo.worktrees, id: \.self) { path in
                    Button { model.open(path) } label: {
                        Label(path.lastPathComponent, systemImage: "folder").lineLimit(1).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 13).padding(.vertical, 3)
                    }.buttonStyle(InteractiveStyle())
                }
            }
        }.padding(.bottom, 5)
    }

    private func nav(_ tab: WorkspaceTab, count: Int?) -> some View {
        let selected = model.navigationSelected(tab)
        return Button { model.navigate(tab) } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.icon).font(.system(size: 13, weight: .medium)).frame(width: 17)
                Text(tab.rawValue).lineLimit(1)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                Spacer(minLength: 0)
                if let count { CountBadge(value: count, accent: selected) }
            }
            .foregroundStyle(selected ? Theme.accent : Theme.secondary)
            .padding(9).frame(maxWidth: .infinity).contentShape(Rectangle())
            .background(selected ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay(alignment: .leading) {
                if selected { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 2, height: 19).padding(.leading, 1) }
            }
        }.buttonStyle(InteractiveStyle())
    }

    private func groupHeader(_ name: String, _ symbol: String, _ count: Int) -> some View {
        Button {
            if hiddenGroups.contains(name) { hiddenGroups.remove(name) } else { hiddenGroups.insert(name) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 11)).frame(width: 15)
                Text(name).font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("\(count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                Image(systemName: hiddenGroups.contains(name) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 8, weight: .medium)).frame(width: 11)
            }.foregroundStyle(Theme.secondary).padding(.horizontal, 5).padding(.vertical, 6).frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(InteractiveStyle())
    }

    private func refsGroup(_ name: String, _ symbol: String, _ refs: [Ref]) -> some View {
        VStack(spacing: 5) {
            groupHeader(name, symbol, refs.count)
            let isBranchGroup = name == "Branches" || name == "Remotes"
            let searching = !branchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isBranchGroup, !hiddenGroups.contains(name) || searching {
                BranchReferenceList(references: refs, query: branchQuery, collapsed: $collapsedBranchFolders) { ref, label in
                    ReferenceRow(model: model, repository: repo, reference: ref, title: label) { model.filter(ref) }
                }
            } else if !isBranchGroup, !hiddenGroups.contains(name) {
                ForEach(refs) { ref in
                    ReferenceRow(model: model, repository: repo, reference: ref, title: ref.name) { model.filter(ref) }
                }
                if refs.isEmpty { Text("None").font(.system(size: 10)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 15) }
            }
        }
    }
}

struct ReferenceRow: View {
    @ObservedObject var model: WorkspaceModel
    let repository: Repository
    let reference: Ref
    let title: String
    let select: () -> Void
    var filtersHistory = false

    var body: some View {
        let ref = reference
        let current = ref.kind == "local" && ref.name == repository.branch
        let actionName = !filtersHistory && model.tab == .files ? "Browse files on \(ref.name)" : "Filter history by \(ref.name)"
        return HStack(spacing: 2) {
            Button(action: select) {
                HStack(spacing: 8) {
                    Image(systemName: ref.kind == "tag" ? "tag" : "arrow.branch").font(.system(size: 10))
                    Text(title).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if current { EmeraldDot() }
                }.foregroundStyle(current || model.ref?.id == ref.id ? Theme.accent : Theme.secondary)
                    .padding(.vertical, 6).padding(.leading, 11).padding(.trailing, 6)
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
            }.buttonStyle(InteractiveStyle())
                .help(actionName).accessibilityLabel(actionName)
                .contextMenu {
                    Button("Browse files") { model.browseFiles(at: ref) }
                    if ref.kind == "local" || ref.kind == "remote" {
                        Button("Compare branch…") { model.compareBranch(ref) }
                        Divider()
                        Button(ref.kind == "local" ? "Delete local branch…" : "Delete remote branch…", role: .destructive) {
                            model.prepareBranchDeletion(ref)
                        }.disabled(current || model.busy)
                    } else if ref.kind == "tag" {
                        Divider()
                        Button("Delete local tag…", role: .destructive) { model.confirmLocalTagDeletion(ref) }
                            .disabled(model.busy)
                    }
                }
            if ref.kind == "local" && !current {
                Button { model.confirm("Switch branch", "Switch your working tree to \(ref.name).", action: .switchBranch(ref.name)) } label: {
                    Text("Switch").font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.muted)
                        .frame(width: 42, height: 23)
                }.buttonStyle(InteractiveStyle()).help("Switch to \(ref.name)").accessibilityLabel("Switch to branch \(ref.name)")
            }
        }.background(model.ref?.id == ref.id ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

extension WorkspaceModel {
    func navigationSelected(_ tab: WorkspaceTab) -> Bool {
        let historical = self.tab == .branchGraph || (self.tab == .changes && commitFile != nil)
        return historical ? tab == .history : self.tab == tab && (tab != .history || ref == nil)
    }
}
