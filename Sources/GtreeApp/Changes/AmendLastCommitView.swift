import GtreeCore
import SwiftUI

struct AmendLastCommitView: View {
    let repository: URL
    let git: GitService
    let amend: (CommitAmendPlan, Bool, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var plan: CommitAmendPlan?
    @State private var message = ""
    @State private var includeStaged = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Amend Last Commit").font(.title2.bold())
            if let plan {
                Text("\(plan.branch) · \(plan.head.prefix(12))")
                    .font(.system(.subheadline, design: .monospaced))
                Text(plan.appearsPublished
                     ? "A remote-tracking branch contains this commit. Amending replaces it locally and can affect collaborators if you later rewrite the remote branch."
                     : "Amending replaces this commit locally. If it was published, the branch may diverge from the remote.")
                    .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                SectionTitle(text: "Commit message")
                TextEditor(text: $message).font(.body.monospaced())
                    .frame(height: 90).accessibilityLabel("Commit message")
                Toggle("Include staged changes", isOn: $includeStaged)
                    .disabled(!plan.hasStagedChanges)
                if plan.hasStagedChanges {
                    ScrollView {
                        Text(plan.stagedDiff).font(.caption.monospaced())
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(minHeight: 90, maxHeight: 230).compactScrollbars()
                    .accessibilityLabel("Staged diff")
                } else {
                    Text("No staged changes").foregroundStyle(Theme.secondary)
                }
            } else if let error {
                Text(error).foregroundStyle(Theme.red)
            } else {
                ProgressView("Reading the current commit…")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
                if let plan {
                    Button("Amend Commit") {
                        amend(plan, includeStaged, editedMessage(plan) ? message : nil)
                        dismiss()
                    }
                    .buttonStyle(AccentButton())
                    .disabled(editedMessage(plan)
                              ? message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              : !includeStaged)
                }
            }
        }
        .padding(20).frame(width: 560).background(Theme.panel)
        .task {
            do {
                let preview = try await git.amendPlan(repository)
                guard !Task.isCancelled else { return }
                message = preview.message
                includeStaged = preview.hasStagedChanges
                plan = preview
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }

    private func editedMessage(_ plan: CommitAmendPlan) -> Bool {
        message.trimmingCharacters(in: .whitespacesAndNewlines) !=
            plan.message.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
