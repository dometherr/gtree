import SwiftUI
import GtreeCore

struct WorkingFileActions: View {
    @ObservedObject var model: WorkspaceModel
    let change: Change

    var body: some View {
        if !change.isUnmerged && !change.path.hasSuffix("/") {
            if ["M", "T", "D"].contains(change.worktree) {
                Button("Discard Unstaged Changes…", role: .destructive) {
                    model.requestWorkingFileAction(.discard, change: change)
                }.disabled(model.busy)
            }
            if change.worktree != "D" && (change.index != "D" || change.isUnstaged) {
                Button("Remove Working File…", role: .destructive) {
                    model.requestWorkingFileAction(.remove, change: change)
                }.disabled(model.busy)
            }
            Button("Stash File") {
                model.requestWorkingFileAction(.stash, change: change)
            }.disabled(model.busy)
        }
    }
}
