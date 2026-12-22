import SwiftUI
import AppKit
import GtreeCore

struct RecentRepositoryMenu: View {
    @ObservedObject var model: WorkspaceModel
    var compact = false

    var body: some View {
        Menu {
            RecentRepositoryMenuContents(model: model)
        } label: {
            if compact {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            } else {
                Label("Recent repositories", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .medium))
                    .padding(7)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointerTarget()
        .accessibilityLabel("Recent repositories")
        .help("Reopen a recent repository")
        .disabled(model.busy)
    }
}

struct RecentRepositoryMenuContents: View {
    @ObservedObject var model: WorkspaceModel

    var body: some View {
        if model.recentRepositories.entries.isEmpty {
            Text("No recent repositories")
        } else {
            ForEach(model.recentRepositories.entries) { entry in
                Button {
                    model.openRecent(entry)
                } label: {
                    Text("\(entry.name) · \(entry.path.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))")
                }
            }
            Divider()
            Button("Clear recent repositories") { model.clearRecentRepositories() }
            Divider()
        }
        Button("Open sample (Canopy)", action: model.openDemo)
    }
}
