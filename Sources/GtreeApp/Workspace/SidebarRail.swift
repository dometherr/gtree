import SwiftUI
import GtreeCore

/// The collapsed workspace keeps navigation and repository actions within
/// reach while the icon rail blends into the window's native material.
struct SidebarRail: View {
    @ObservedObject var model: WorkspaceModel
    let repo: Repository

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 5) {
                railButton("folder.badge.plus", label: "Open repository", action: model.chooseRepository)
                separator
                ForEach(WorkspaceTab.allCases, id: \.self) { tab in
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
                if model.tab == .changes && !repo.changes.isEmpty {
                    LocalReviewButton(model: model, repository: repo.path, compact: true, connection: model.agentConnection)
                }
                separator
                referencesMenu("Branches", symbol: "point.topleft.down.curvedto.point.bottomright.up", kind: "local")
                referencesMenu("Remotes", symbol: "network", kind: "remote")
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
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(label)
    }

    private func menuIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.muted)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
    }

    private func referencesMenu(_ title: String, symbol: String, kind: String) -> some View {
        let refs = repo.refs.filter { $0.kind == kind }
        return Menu {
            if kind == "local" {
                Button("Create branch…", action: model.newBranch)
                Divider()
            }
            if refs.isEmpty { Text("None") }
            ForEach(refs) { reference in
                let current = reference.kind == "local" && reference.name == repo.branch
                Menu {
                    Button("Filter history") { model.navigate(.history); model.filter(reference) }
                    Button("Browse files") { model.browseFiles(at: reference) }
                    if reference.kind == "local" && !current {
                        Button("Switch branch…") {
                            model.confirm("Switch branch", "Switch your working tree to \(reference.name).", action: .switchBranch(reference.name))
                        }
                    }
                    if reference.kind == "local" || reference.kind == "remote" {
                        Divider()
                        Button(reference.kind == "local" ? "Delete local branch…" : "Delete remote branch…", role: .destructive) {
                            model.prepareBranchDeletion(reference)
                        }.disabled(current || model.busy)
                    }
                } label: {
                    if current { Label(reference.name, systemImage: "checkmark") }
                    else { Text(reference.name) }
                }
            }
        } label: { menuIcon(symbol) }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 36, height: 36)
        .pointerTarget()
        .accessibilityLabel(title)
        .help("\(title) · \(refs.count)")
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
        .pointerTarget().accessibilityLabel("Stashes").help("Stashes · \(repo.stashes.count)")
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
        .pointerTarget().accessibilityLabel("Worktrees").help("Worktrees · \(repo.worktrees.count)")
    }
}
