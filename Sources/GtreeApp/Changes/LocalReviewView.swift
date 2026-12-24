import GtreeCore
import SwiftUI

struct LocalReviewButton: View {
    let model: WorkspaceModel
    let repository: URL
    let compact: Bool
    @ObservedObject var connection: AgentConnectionStatus
    @State private var showing = false

    var body: some View {
        Group {
            if connection.connected {
                if compact {
                    GlyphButton(symbol: "sparkle.magnifyingglass", label: "AI Review") { showing = true }
                } else {
                    Button { showing = true } label: { Label("AI Review", systemImage: "sparkle.magnifyingglass") }
                        .buttonStyle(SoftButton(compact: true))
                }
            } else {
                SetupSettingsButton(section: .agent) {
                    if compact {
                        Image(systemName: "sparkle.magnifyingglass").frame(width: 20, height: 23)
                    } else {
                        Label("AI Review · Connect", systemImage: "sparkle.magnifyingglass")
                    }
                }
                .buttonStyle(SoftButton(compact: true))
                .help("Connect ChatGPT for AI Review")
                .accessibilityLabel("Connect ChatGPT for AI Review")
            }
        }
        .sheet(isPresented: $showing) {
            LocalReviewView(repository: repository, git: model.git, connection: connection) {
                model.repo?.path == repository && model.tab == .changes && connection.connected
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
