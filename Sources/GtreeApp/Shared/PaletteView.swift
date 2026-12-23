import SwiftUI
import AppKit
import GtreeCore

struct PaletteItem: Identifiable {
    var id: String { title }
    let title: String
    let subtitle: String
    let symbol: String
    let action: () -> Void
}

struct PaletteView: View {
    @ObservedObject var model: WorkspaceModel
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    @FocusState private var focused: Bool
    var items: [PaletteItem] {
        [
            PaletteItem(title: "Open repository", subtitle: "Choose a local Git folder", symbol: "folder", action: model.chooseRepository),
            PaletteItem(title: "Open sample", subtitle: "Explore Canopy", symbol: "square.stack.3d.up", action: model.openDemo),
            PaletteItem(title: "Commit history", subtitle: "Browse commits and branches", symbol: "point.3.connected.trianglepath.dotted", action: { model.navigate(.history) }),
            PaletteItem(title: "Branch files", subtitle: "Browse the selected branch’s committed files", symbol: "folder", action: { model.navigate(.files) }),
            PaletteItem(title: "Working changes", subtitle: "Review staged and unstaged files", symbol: "square.stack", action: { model.navigate(.changes) }),
            PaletteItem(title: "Fetch all", subtitle: "git fetch --all", symbol: "arrow.clockwise", action: { model.run(.fetch) }),
            PaletteItem(title: "Pull", subtitle: "git pull --ff-only", symbol: "arrow.down.to.line", action: { model.run(.pull) }),
            PaletteItem(title: "Push", subtitle: "git push", symbol: "arrow.up.to.line", action: { model.confirm("Push changes", "Push to the configured upstream remote.", action: .push) }),
            PaletteItem(title: "Create branch", subtitle: "git switch -c", symbol: "arrow.branch", action: model.newBranch),
            PaletteItem(title: "Merge branch", subtitle: "git merge", symbol: "arrow.triangle.merge", action: model.mergeBranch),
            PaletteItem(title: "Stash changes", subtitle: "git stash push -u", symbol: "archivebox", action: model.newStash),
            PaletteItem(title: "Compare branches", subtitle: "Inspect committed differences", symbol: "arrow.left.arrow.right", action: { model.navigate(.compare) }),
            PaletteItem(title: "Git activity", subtitle: "Review command output", symbol: "terminal", action: { model.navigate(.activity) })
        ].filter { query.isEmpty || ($0.title + " " + $0.subtitle).localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(Theme.muted)
                TextField("Find an action…", text: $query).textFieldStyle(.plain).font(.system(size: 17)).focused($focused)
                GlyphButton(symbol: "xmark", label: "Close palette") { dismiss() }
            }.padding(13).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 10))
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(items) { item in
                        Button { dismiss(); DispatchQueue.main.async { item.action() } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.symbol).font(.system(size: 15)).foregroundStyle(Theme.accent).frame(width: 20)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                                    Text(item.subtitle).font(.system(size: 10)).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(Theme.muted)
                            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(InteractiveStyle())
                    }
                }.compactScrollbars()
            }.frame(height: 350)
        }.padding(16).frame(width: 480).background(Theme.panel)
            .preferredColorScheme(.dark).onAppear { focused = true }
            .onExitCommand { dismiss() }
    }
}
