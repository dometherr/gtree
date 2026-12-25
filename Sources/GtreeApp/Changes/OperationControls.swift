import GtreeCore
import SwiftUI

struct OperationControls: View {
    @ObservedObject var model: WorkspaceModel
    let repository: URL
    let state: GitOperationState
    let showsResolver: Bool
    @Environment(\.openSettings) private var openSettings
    @State private var confirmation: GitOperationAction?
    @State private var messagePrompt: Prompt?
    @FocusState private var recoveryFocus: RecoveryFocus?
    @AccessibilityFocusState private var statusFocused: Bool

    private enum RecoveryFocus: Hashable { case resolve, proceed }

    var body: some View {
        VStack(alignment: .leading, spacing: showsResolver ? 7 : 12) {
            operationHeader.accessibilityFocused($statusFocused)
            if !state.canManage {
                Text("Use Git in the terminal to complete this operation.").foregroundStyle(Theme.secondary)
            } else if state.isEditStop && state.paths.isEmpty {
                Text("Rebase paused for edits. Stage any changes in Changes, then continue.")
                    .foregroundStyle(Theme.secondary)
            } else if showsResolver && !state.paths.isEmpty {
                Text("Open the resolver to review the unresolved files.")
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
            if state.canManage {
                Group {
                    if showsResolver {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                conflictPicker
                                skipButton
                                abortButton
                                Spacer(minLength: 10)
                                continueButton
                            }
                            VStack(alignment: .trailing, spacing: 8) {
                                HStack(spacing: 8) {
                                    conflictPicker
                                    skipButton
                                    abortButton
                                    Spacer(minLength: 0)
                                }
                                continueButton
                            }
                        }
                    } else {
                        historyActions
                    }
                }.disabled(model.busy)
            }
        }
        .padding(showsResolver ? 10 : 13).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: showsResolver ? 9 : 13))
        .overlay {
            RoundedRectangle(cornerRadius: showsResolver ? 9 : 13).strokeBorder(Theme.border, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .sheet(item: $messagePrompt) { prompt in RebaseMessageView(prompt: prompt) }
        .onChange(of: model.operationReviewRequest, initial: true) { _, request in
            guard let request, model.consumeOperationReview(request, in: repository) else { return }
            statusFocused = true
            if state.canManage { recoveryFocus = state.paths.isEmpty ? .proceed : .resolve }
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

    private var operationHeader: some View {
        HStack(spacing: 9) {
            Image(systemName: state.kind == .merge ? "arrow.triangle.merge" : "arrow.triangle.branch")
                .font(.system(size: showsResolver ? 12 : 15, weight: .semibold)).foregroundStyle(statusTint)
                .frame(width: showsResolver ? 28 : 34, height: showsResolver ? 28 : 34)
                .background(statusTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(state.kind.rawValue) in progress")
                    .font(.system(size: showsResolver ? 13 : 15, weight: .semibold)).foregroundStyle(Theme.text)
                if showsResolver {
                    changesOperationDetail
                } else {
                    Text(operationDetail(incomingLimit: 12))
                        .font(.caption.monospaced()).foregroundStyle(Theme.secondary)
                        .lineLimit(2).truncationMode(.tail)
                }
            }
            Spacer(minLength: 5)
            Text(state.paths.isEmpty ? "No unresolved files" : "\(state.paths.count) unresolved")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(statusTint)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(statusTint.opacity(0.10), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var statusTint: Color { state.paths.isEmpty ? Theme.accent : Theme.amber }

    private var operationBranch: String { state.originalBranch.isEmpty ? "Detached HEAD" : state.originalBranch }

    private var changesOperationDetail: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                branchLabel.fixedSize()
                incomingLabel.fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                branchLabel
                incomingLabel
            }
        }
        .font(.caption.monospaced())
        .lineLimit(1)
        .help(operationDetail(incomingLimit: 64))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(operationDetail(incomingLimit: 64))
    }

    private var branchLabel: some View {
        Label(operationBranch, systemImage: "arrow.triangle.branch")
            .foregroundStyle(Theme.accent)
            .truncationMode(.middle)
    }

    private var incomingLabel: some View {
        HStack(spacing: 8) {
            if let incoming = state.incoming {
                Label(String(incoming.prefix(12)), systemImage: "number")
                    .foregroundStyle(Theme.secondary)
            }
            if let step = state.step, let total = state.total {
                Text("Commit \(step) of \(total)").foregroundStyle(Theme.secondary)
            }
        }
    }

    private func operationDetail(incomingLimit: Int) -> String {
        var details = [state.originalBranch.isEmpty ? operationBranch : "Branch \(operationBranch)"]
        if let step = state.step, let total = state.total { details.append("Commit \(step) of \(total)") }
        if let incoming = state.incoming {
            details.append((state.kind == .merge ? "Incoming " : "Replaying ") + incoming.prefix(incomingLimit))
        }
        return details.joined(separator: " · ")
    }

    @ViewBuilder private var historyActions: some View {
        if state.paths.isEmpty {
            historyEdgeActions
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    abortButton.frame(maxWidth: .infinity, alignment: .leading)
                    resolveInChanges
                    historyNextActions.frame(maxWidth: .infinity, alignment: .trailing)
                }
                VStack(spacing: 8) {
                    historyEdgeActions
                    resolveInChanges
                }
            }
        }
    }

    private var historyEdgeActions: some View {
        HStack(spacing: 8) {
            abortButton
            Spacer(minLength: 0)
            historyNextActions
        }
    }

    private var historyNextActions: some View {
        HStack(spacing: 8) {
            skipButton
            continueButton
        }.fixedSize(horizontal: true, vertical: false)
    }

    private var resolveInChanges: some View {
        Button { model.navigate(.changes) } label: {
            Label("Resolve in Changes", systemImage: "exclamationmark.triangle")
        }
        .buttonStyle(SoftButton(active: true, minimumHeight: 36, activeTint: Theme.amber))
        .fixedSize(horizontal: true, vertical: false)
        .focused($recoveryFocus, equals: .resolve)
    }

    private var abortButton: some View {
        Button("Abort", role: .destructive) { confirmation = .abort }
            .buttonStyle(SoftButton(active: true, minimumHeight: 36, activeTint: Theme.red))
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var skipButton: some View {
        if state.kind == .rebase {
            Button("Skip Commit") { confirmation = .skip }.buttonStyle(SoftButton(minimumHeight: 36))
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder private var conflictPicker: some View {
        if !state.paths.isEmpty {
            Button { openConflict() } label: {
                Label("Resolve Conflict", systemImage: "doc.text")
            }.buttonStyle(SoftButton(active: true, minimumHeight: 36, activeTint: Theme.amber))
                .focused($recoveryFocus, equals: .resolve)
        }
    }

    private var continueButton: some View {
        Button(state.messageEdit == nil ? "Continue" : "Edit Message…", action: proceed)
            .buttonStyle(AccentButton(minimumHeight: 36)).disabled(!state.paths.isEmpty)
            .focused($recoveryFocus, equals: .proceed)
    }

    private func openConflict() {
        Task {
            do {
                guard let current = try await model.git.operationState(repository), current.canManage,
                      current.isSameOperation(as: state), let first = current.paths.first else {
                    if model.repo?.path == repository { model.refresh() }
                    model.show("The conflict list changed. Review the refreshed Changes list.", error: true)
                    return
                }
                guard model.repo?.path == repository, model.tab == .changes, !model.busy else { return }
                let selected = model.selectedFile?.change.path
                let path = selected.flatMap { current.paths.contains($0) ? $0 : nil } ?? first
                model.conflictWindows.open(model: model, repository: repository, path: path, operation: current) {
                    UserDefaults.standard.set(SettingsSection.agent.rawValue, forKey: "gtreeSettingsSection")
                    openSettings()
                }
            } catch {
                if model.repo?.path == repository { model.refresh() }
                model.show(error.localizedDescription, error: true)
            }
        }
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
