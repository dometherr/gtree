import SwiftUI
import GtreeCore

/// The collapsed workspace keeps navigation and repository actions within
/// reach while the icon rail blends into the window's native material.
struct SidebarRail: View {
    @ObservedObject var model: WorkspaceModel
    let repo: Repository
    @State private var branchPopover: String?
    @State private var branchQuery = ""
    @State private var collapsedBranchFolders: Set<String> = []

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 5) {
                railButton("folder.badge.plus", label: "Open repository", action: model.chooseRepository)
                separator
                ForEach(WorkspaceTab.sidebarTabs, id: \.self) { tab in
                    railButton(tab.icon, label: tab == .changes ? "Changes, \(repo.changes.count)" : tab.rawValue,
                               active: model.navigationSelected(tab)) {
                        model.navigate(tab)
                    }
                    .overlay(alignment: .topTrailing) {
                        if tab == .changes && !repo.changes.isEmpty {
                            Circle().fill(Theme.accent).frame(width: 6, height: 6).offset(x: -3, y: 3)
                                .allowsHitTesting(false)
                        }
                    }
                }
                separator
                branchesPopover("Branches", symbol: "point.topleft.down.curvedto.point.bottomright.up", kind: "local")
                branchesPopover("Remotes", symbol: "network", kind: "remote")
                referencesMenu("Tags", symbol: "tag", kind: "tag")
                stashMenu
                worktreeMenu
            }
            .padding(.top, 11)
            .padding(.bottom, 9)
            .frame(maxWidth: .infinity)
        }
        .frame(width: 52, alignment: .center)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.border.opacity(0.8))
                .frame(width: 1).padding(.vertical, 8)
                .allowsHitTesting(false)
        }
    }

    private var separator: some View {
        Rectangle().fill(Theme.border)
            .frame(width: 27, height: 1).padding(.vertical, 4)
    }

    private func railButton(_ symbol: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(active ? Theme.accent : Theme.secondary)
                .frame(width: 36, height: 36)
                .background(active ? Theme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(InteractiveStyle(radius: 9))
        .iconAction(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func menuIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.muted)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
    }

    private func branchesPopover(_ title: String, symbol: String, kind: String) -> some View {
        let shown = Binding(get: { branchPopover == kind }, set: { branchPopover = $0 ? kind : nil })
        return railButton(symbol, label: "Show \(title.lowercased())") {
            branchQuery = ""
            branchPopover = kind
        }
        .popover(isPresented: shown, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionTitle(text: title)
                    Spacer()
                    if kind == "local" {
                        GlyphButton(symbol: "plus", label: "Create branch") {
                            branchPopover = nil
                            model.newBranch()
                        }
                    }
                }
                BranchSearchField(query: $branchQuery)
                ScrollView {
                    BranchReferenceList(references: repo.refs.filter { $0.kind == kind }, query: branchQuery,
                                        collapsed: $collapsedBranchFolders) { ref, label in
                        ReferenceRow(model: model, repository: repo, reference: ref, title: label, select: {
                            branchPopover = nil
                            model.navigate(.history)
                            model.filter(ref)
                        }, filtersHistory: true)
                    }
                }.compactScrollbars()
            }.padding(12).frame(width: 285, height: 360).background(Theme.panel)
        }
    }

    private func referencesMenu(_ title: String, symbol: String, kind: String) -> some View {
        let refs = repo.refs.filter { $0.kind == kind }
        return Menu {
            if refs.isEmpty { Text("None") }
            ForEach(refs) { reference in
                Menu(reference.name) {
                    Button("Filter history") { model.navigate(.history); model.filter(reference) }
                    Button("Browse files") { model.browseFiles(at: reference) }
                    if kind == "tag" {
                        Divider()
                        Button("Delete local tag…", role: .destructive) { model.confirmLocalTagDeletion(reference) }
                            .disabled(model.busy)
                    }
                }
            }
        } label: { menuIcon(symbol) }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 36, height: 36)
        .iconAction("Show \(title.lowercased())")
    }

    private var stashMenu: some View {
        Menu {
            Button("Stash changes…", action: model.newStash)
            if !repo.stashes.isEmpty { Divider() }
            ForEach(repo.stashes) { stash in
                Button(stash.message) {
                    model.confirm("Apply stash", "Restore \(stash.id) into your working tree.", action: .stashApply(stash.id))
                }
            }
        } label: { menuIcon("archivebox") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .frame(width: 36, height: 36)
        .iconAction("Show stashes")
    }

    private var worktreeMenu: some View {
        Menu {
            if repo.worktrees.isEmpty { Text("None") }
            ForEach(repo.worktrees, id: \.self) { path in
                Button(path.lastPathComponent) { model.open(path) }
            }
        } label: { menuIcon("square.on.square") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .frame(width: 36, height: 36)
        .iconAction("Show worktrees")
    }
}
