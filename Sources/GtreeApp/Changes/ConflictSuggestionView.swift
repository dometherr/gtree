import GtreeCore
import SwiftUI

struct ConflictSuggestionView: View {
    let snapshot: ConflictSnapshot
    let input: AgentReviewInput
    let repository: URL
    let git: GitService
    @ObservedObject var connection: AgentConnectionStatus
    let isCurrent: @MainActor @Sendable () -> Bool
    let insert: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var transferApproved = false
    @State private var response: AgentReviewOutput?
    @State private var error: String?
    @State private var inserting = false

    var body: some View {
        Group {
            if !transferApproved {
                AgentTransferConsent(input: input, modelName: "ChatGPT", isLocal: true, confirmTitle: "Request Suggestion") {
                    transferApproved = true
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Conflict Suggestion").font(.title2.bold())
                    if let error {
                        Text(error).foregroundStyle(Theme.secondary)
                    } else if let response {
                        Text(verbatim: response.summary).textSelection(.enabled)
                        if let replacement = response.description {
                            ScrollView {
                                Text(verbatim: replacement).font(.body.monospaced()).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(minHeight: 180, idealHeight: 260)
                        }
                    } else {
                        ProgressView("Requesting a suggestion…")
                    }
                    HStack {
                        Spacer()
                        Button(response != nil || error != nil ? "Discard" : "Cancel") { dismiss() }
                            .buttonStyle(SoftButton()).keyboardShortcut(.cancelAction).disabled(inserting)
                        if response?.description != nil, error == nil {
                            Button("Copy to Result Editor") { inserting = true }
                                .buttonStyle(AccentButton()).disabled(inserting)
                        }
                    }
                }.padding(18).frame(width: 570).background(Theme.panel)
            }
        }
        .task(id: transferApproved) {
            guard transferApproved else { return }
            do {
                guard isCurrent() else { throw AgentReviewFailure.staleLocalSnapshot }
                let result = try await CodexReviewAgent().respond(to: input, model: nil) {
                    guard await isCurrent() else { throw AgentReviewFailure.staleLocalSnapshot }
                    try await git.validateConflictSuggestion(repository, snapshot: snapshot, input: input)
                    guard await isCurrent() else { throw AgentReviewFailure.staleLocalSnapshot }
                }
                try Task.checkCancellation()
                try await git.validateConflictSuggestion(repository, snapshot: snapshot, input: input)
                if let text = result.description, text.utf8.count > 60_000 || text.contains("\0") {
                    throw AgentReviewFailure.malformedResponse
                }
                response = result
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .onChange(of: connection.connected) { _, connected in if !connected { dismiss() } }
        .task(id: inserting) {
            guard inserting, let text = response?.description else { return }
            defer { inserting = false }
            do {
                try await git.validateConflictSuggestion(repository, snapshot: snapshot, input: input)
                try Task.checkCancellation()
                guard isCurrent() else { throw AgentReviewFailure.staleLocalSnapshot }
                insert(text)
                dismiss()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .interactiveDismissDisabled(inserting)
    }
}
