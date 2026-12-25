import GtreeCore
import SwiftUI

@Observable
final class AmendDraft {
    let plan: CommitAmendPlan
    var message: String
    var includeStaged: Bool

    init(plan: CommitAmendPlan) {
        self.plan = plan
        message = plan.message
        includeStaged = plan.hasStagedChanges
    }

    var editedMessage: String? {
        message.trimmingCharacters(in: .whitespacesAndNewlines) !=
            plan.message.trimmingCharacters(in: .whitespacesAndNewlines) ? message : nil
    }

    var canSubmit: Bool {
        if let editedMessage {
            return !editedMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !editedMessage.contains("\0") && editedMessage.utf8.count <= 64_000
        }
        return includeStaged
    }
}

struct AmendCommitFields: View {
    @Bindable var draft: AmendDraft
    let isCurrent: Bool

    var body: some View {
        let plan = draft.plan
        Text("\(plan.branch) · \(plan.head.prefix(12))")
            .font(.caption.monospaced()).foregroundStyle(Theme.secondary)
        Text(plan.appearsPublished
             ? "A remote-tracking branch contains this commit. Rewriting it on the remote later can affect collaborators."
             : "Amending replaces this commit locally. Published history may diverge.")
            .font(.caption).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        if !isCurrent {
            Text("The commit or Git operation changed. Turn Amend off and on to refresh the preview.")
                .font(.caption).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
        }
        CommitMessageEditor(message: $draft.message, placeholder: "Enter the replacement message…")
        if plan.hasStagedChanges {
            Toggle("Include staged changes", isOn: $draft.includeStaged)
                .toggleStyle(.checkbox).font(.system(size: 12)).foregroundStyle(Theme.text)
            ScrollView {
                Text(verbatim: plan.stagedDiff).font(.caption.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(7)
            }.frame(height: 76).background(Theme.canvas.opacity(0.68), in: RoundedRectangle(cornerRadius: 8))
                .compactScrollbars().accessibilityLabel("Staged diff")
        } else {
            Text("No staged changes").font(.caption).foregroundStyle(Theme.secondary)
        }
    }
}

struct CommitMessageEditor: View {
    @Binding var message: String
    let placeholder: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            if message.isEmpty {
                Text(placeholder).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 8).padding(.vertical, 10).allowsHitTesting(false)
            }
            TextEditor(text: $message).font(.system(size: 12)).foregroundStyle(Theme.text)
                .scrollContentBackground(.hidden).padding(5).frame(height: 64)
        }.background(Theme.canvas.opacity(0.68), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
            .accessibilityLabel("Commit message")
    }
}
