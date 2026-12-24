import GtreeCore
import SwiftUI

struct OperationControls: View {
    @ObservedObject var model: WorkspaceModel
    let repository: URL
    let state: GitOperationState
    let showsResolver: Bool
    @State private var conflict: ConflictSelection?
    @State private var confirmation: GitOperationAction?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(state.kind.rawValue + " in progress").font(.subheadline.bold())
                Text(state.originalBranch).lineLimit(1).foregroundStyle(Theme.secondary)
                if let step = state.step, let total = state.total { Text("\(step) of \(total)") }
                Spacer()
                if !state.paths.isEmpty { Text("\(state.paths.count) unresolved").foregroundStyle(Theme.amber) }
            }
            if let incoming = state.incoming {
                Text(state.kind == .merge ? "Incoming \(incoming.prefix(12))" : "Replaying \(incoming.prefix(12))")
                    .font(.caption.monospaced()).foregroundStyle(Theme.secondary).textSelection(.enabled)
            }
            if !state.canManage {
                Text("Use Git in the terminal to complete this operation.").foregroundStyle(Theme.secondary)
            } else if !state.paths.isEmpty && !showsResolver {
                Button("Resolve in Changes") { model.navigate(.changes) }.buttonStyle(SoftButton(compact: true))
            }
            if state.canManage {
                ViewThatFits(in: .horizontal) {
                    HStack { controls }
                    VStack(alignment: .leading) { controls }
                }
                .disabled(model.busy)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 9))
        .sheet(item: $conflict) { selection in
            ConflictResolverView(git: model.git, repository: repository, path: selection.path, refresh: model.refresh)
        }
        .confirmationDialog("Confirm Git operation", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible) {
            if let action = confirmation {
                Button(action == .abort ? "Abort \(state.kind.rawValue)" : "Skip Current Commit", role: .destructive) {
                    model.run(.operation(state, action), in: repository)
                    confirmation = nil
                }
            }
        } message: {
            Text(confirmation == .abort
                 ? "Git will try to restore the state before this operation. Any conflict resolutions made during the operation can be lost."
                 : "Git will omit the current commit and discard its unresolved changes.")
        }
    }

    @ViewBuilder private var controls: some View {
        if showsResolver && !state.paths.isEmpty {
            Menu("Resolve Conflict") {
                ForEach(state.paths, id: \.self) { path in
                    Button { conflict = ConflictSelection(path: path) } label: { Text(verbatim: path) }
                }
            }
        }
        Button("Continue") { model.run(.operation(state, .proceed), in: repository) }
            .buttonStyle(AccentButton()).disabled(!state.paths.isEmpty)
        if state.kind == .rebase {
            Button("Skip Commit") { confirmation = .skip }.buttonStyle(SoftButton(compact: true))
        }
        Button("Abort") { confirmation = .abort }.buttonStyle(SoftButton(compact: true))
    }

    private struct ConflictSelection: Identifiable {
        let path: String
        var id: String { path }
    }
}
