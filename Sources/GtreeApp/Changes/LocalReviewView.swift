import GtreeCore
import SwiftUI

struct LocalReviewButton: View {
    let model: WorkspaceModel
    let repository: Repository
    let busy: Bool
    @ObservedObject var connection: AgentConnectionStatus
    @State private var showing = false

    private var hasCandidates: Bool {
        repository.changes.contains(where: \.supportsLineActions)
    }

    private var unavailable: String? {
        if repository.changes.isEmpty { return "There are no local changes to review." }
        if !hasCandidates { return "There are no eligible local changes to review." }
        if !connection.connected { return "Connect ChatGPT to review local changes." }
        if busy { return "Wait for the current Git action to finish." }
        return nil
    }

    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if hasCandidates && !connection.connected {
                SetupSettingsButton(section: .agent) { Text("Connect ChatGPT") }
                    .buttonStyle(SoftButton(compact: true))
                    .accessibilityHint("Opens AI Agent settings")
            }
            Button { showing = true } label: { Label("AI Review", systemImage: "sparkles") }
                .buttonStyle(SoftButton(active: unavailable == nil))
                .disabled(unavailable != nil)
                .help(unavailable ?? "Review local changes with ChatGPT")
                .accessibilityHint(unavailable ?? "Previews the changes before sending them")
        }
        .sheet(isPresented: $showing) {
            LocalReviewView(repository: repository.path, git: model.git, connection: connection) {
                model.repo?.path == repository.path && model.tab == .changes && connection.connected
            }
        }
    }
}

private struct LocalReviewView: View {
    let repository: URL
    let git: GitService
    @ObservedObject var connection: AgentConnectionStatus
    let isCurrent: @MainActor @Sendable () -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var input: AgentReviewInput?
    @State private var error: String?
    @State private var output: AgentReviewOutput?
    @State private var startTransfer = false

    var body: some View {
        Group {
            if let input, !startTransfer && error == nil {
                AgentTransferConsent(input: input, modelName: "ChatGPT", isLocal: true, confirmTitle: "Send for Review") {
                    startTransfer = true
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Local AI Review").font(.title2.bold())
                    if let output, error == nil {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(verbatim: output.summary).textSelection(.enabled)
                                ForEach(Array(output.findings.enumerated()), id: \.offset) { _, finding in
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(verbatim: "\(finding.path):\(finding.line)").font(.caption.monospaced())
                                        Text(verbatim: finding.message).textSelection(.enabled)
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(minHeight: 180, idealHeight: 340)
                    } else if let error {
                        Text(error).foregroundStyle(Theme.secondary).textSelection(.enabled)
                    } else {
                        ProgressView(startTransfer ? "Reviewing the approved changes…" : "Preparing local changes…")
                    }
                    HStack {
                        Spacer()
                        Button(output != nil || error != nil ? "Close" : "Cancel") { dismiss() }
                            .buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
                    }
                }.padding(18).frame(width: 540).background(Theme.panel)
            }
        }
        .task {
            do {
                let context = try await git.localReviewContext(repository)
                try Task.checkCancellation()
                guard isCurrent() else { throw AgentReviewFailure.staleLocalSnapshot }
                input = try AgentReviewInput(purpose: .review, context: context,
                                             question: "Review only the supplied local changes. Paths are prefixed Staged, Unstaged, or Untracked to identify the source layer.")
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .task(id: startTransfer) {
            guard startTransfer, let input else { return }
            do {
                let result = try await CodexReviewAgent().respond(to: input, model: nil) {
                    try await validate(git: git, repository: repository, input: input, isCurrent: isCurrent)
                }
                try await validate(git: git, repository: repository, input: input, isCurrent: isCurrent)
                output = result
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(6))
                    try await validate(git: git, repository: repository, input: input, isCurrent: isCurrent)
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .onChange(of: connection.connected) { _, connected in if !connected { dismiss() } }
    }
}

private func validate(git: GitService, repository: URL, input: AgentReviewInput,
                      isCurrent: @MainActor @Sendable () -> Bool) async throws {
    guard await isCurrent(), let latest = try? await git.localReviewContext(repository), latest == input.context,
          await isCurrent() else { throw AgentReviewFailure.staleLocalSnapshot }
    try Task.checkCancellation()
}
