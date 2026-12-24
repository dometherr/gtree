import GtreeCore
import SwiftUI

struct OperationControls: View {
    @ObservedObject var model: WorkspaceModel
    let repository: URL
    let state: GitOperationState
    let showsResolver: Bool
    @State private var conflict: ConflictSelection?
    @State private var confirmation: GitOperationAction?
    @State private var messagePrompt: Prompt?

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
            } else if state.isEditStop && state.paths.isEmpty {
                Text("Rebase paused for edits. Stage any changes in Changes, then continue.")
                    .foregroundStyle(Theme.secondary)
            } else if !state.paths.isEmpty && !showsResolver {
                Button("Resolve in Changes") { model.navigate(.changes) }
                    .buttonStyle(SoftButton(minimumHeight: 36)).disabled(model.busy)
            }
            if state.canManage {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        secondaryActions
                        Spacer(minLength: 10)
                        continueButton
                    }
                    VStack(alignment: .trailing, spacing: 8) {
                        HStack(spacing: 8) {
                            secondaryActions
                            Spacer()
                        }
                        continueButton
                    }
                }
                .disabled(model.busy)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 9))
        .sheet(item: $conflict) { selection in
            ConflictResolverView(git: model.git, repository: repository, path: selection.path,
                                 connection: model.agentConnection, refresh: model.refresh)
        }
        .sheet(item: $messagePrompt) { prompt in RebaseMessageView(prompt: prompt) }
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

    @ViewBuilder private var secondaryActions: some View {
        if showsResolver && !state.paths.isEmpty {
            Menu("Resolve Conflict") {
                ForEach(state.paths, id: \.self) { path in
                    Button { conflict = ConflictSelection(path: path) } label: { Text(verbatim: path) }
                }
            }
        }
        if state.kind == .rebase {
            Button("Skip Commit") { confirmation = .skip }.buttonStyle(SoftButton(minimumHeight: 36))
        }
        Button("Abort") { confirmation = .abort }.buttonStyle(SoftButton(minimumHeight: 36))
    }

    private var continueButton: some View {
        Button(state.messageEdit == nil ? "Continue" : "Edit Message…", action: proceed)
            .buttonStyle(AccentButton(minimumHeight: 36)).disabled(!state.paths.isEmpty)
    }

    private struct ConflictSelection: Identifiable {
        let path: String
        var id: String { path }
    }

    private func proceed() {
        guard let edit = state.messageEdit else {
            model.run(.operation(state, .proceed), in: repository)
            return
        }
        let message: String
        switch edit {
        case .reword(let original), .squash(let original): message = original
        }
        messagePrompt = Prompt(title: "Rebase Commit Message", description: "Review the commit message before continuing.",
                               placeholder: message, button: "Continue") { edited in
            model.run(.operation(state, .proceed, message: edited), in: repository)
        }
    }
}

private struct RebaseMessageView: View {
    let prompt: Prompt
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt.title).font(.title2.bold())
            Text(prompt.description).foregroundStyle(Theme.secondary)
            TextEditor(text: $message).font(.body.monospaced())
                .frame(minHeight: 180).accessibilityLabel("Commit message")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
                Button(prompt.button) { prompt.execute(message); dismiss() }
                    .buttonStyle(AccentButton()).disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18).frame(width: 520).background(Theme.panel)
        .onAppear { message = prompt.placeholder }
    }
}
