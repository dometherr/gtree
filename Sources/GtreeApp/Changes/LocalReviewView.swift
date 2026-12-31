import AppKit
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
            Button { showing = true } label: { Label(model.localReviewResult == nil ? "AI Review" : "Run AI Review Again", systemImage: "sparkles") }
                .buttonStyle(SoftButton(active: unavailable == nil))
                .disabled(unavailable != nil)
                .help(unavailable ?? "Review local changes with ChatGPT")
                .accessibilityHint(unavailable ?? "Previews the changes before sending them")
        }
        .sheet(isPresented: $showing) {
            LocalReviewView(repository: repository.path, git: model.git, connection: connection, isCurrent: {
                model.repo?.path == repository.path && model.tab == .changes && connection.connected
            }, completed: model.acceptLocalReview)
        }
        .task(id: model.localReviewResult.flatMap { $0.stale ? nil : $0.id }) {
            guard let result = model.localReviewResult, !result.stale, result.repository == repository.path else { return }
            // The active diff is checked on every refresh. Rebuild the whole review
            // less often to catch same-status edits in files outside the active diff.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard NSApp.isActive, model.tab == .changes, !model.busy, !showing else { continue }
                let latest = try? await model.git.localReviewContext(repository.path)
                guard !Task.isCancelled else { return }
                if latest != result.context {
                    model.markLocalReviewStale(id: result.id)
                    return
                }
            }
        }
    }
}

private struct LocalReviewView: View {
    let repository: URL
    let git: GitService
    @ObservedObject var connection: AgentConnectionStatus
    let isCurrent: @MainActor @Sendable () -> Bool
    let completed: (LocalReviewResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var input: AgentReviewInput?
    @State private var error: String?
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
                    if let error {
                        Text(error).foregroundStyle(Theme.secondary).textSelection(.enabled)
                    } else {
                        ProgressView(startTransfer ? "Reviewing the approved changes…" : "Preparing local changes…")
                    }
                    HStack {
                        Spacer()
                        Button(error == nil ? "Cancel" : "Close") { dismiss() }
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
                input = try AgentReviewInput(purpose: .review, context: context, question: Self.reviewQuestion)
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
                let review = await Task.detached(priority: .userInitiated) {
                    LocalReviewResult(repository: repository, context: input.context, output: result)
                }.value
                try Task.checkCancellation()
                guard isCurrent() else { throw AgentReviewFailure.staleLocalSnapshot }
                completed(review)
                dismiss()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .onChange(of: connection.connected) { _, connected in if !connected { dismiss() } }
    }

    private static let reviewQuestion = """
    Review the developer's local changes in the supplied snapshot. Paths start with Staged, Unstaged, or Untracked. Preserve that prefix in every finding. Staged patches compare HEAD to the index. Unstaged patches compare the index to the working copy. Untracked entries contain new source. If a path appears in two layers, distinguish what was already staged from what changes in the working copy. Report a problem once and anchor it to the layer and changed line that introduce it. Use the old side for removed lines, the new side for added lines, and the new side for untracked source.

    Review for correctness including edge cases and state transitions, security and unsafe data handling, data integrity, performance including repeated work and scaling with input, and missing tests when a specific changed behavior is at risk. For each actionable finding, select the closest category, state the condition that triggers the issue and the user-visible impact, and suggest a focused fix when supported. Reserve critical and high severity for serious consequences supported by the supplied text. Skip style preferences and speculative issues. Return an empty findings array when evidence does not support a finding. State meaningful coverage limits in the summary, especially when context was omitted.
    """
}

private func validate(git: GitService, repository: URL, input: AgentReviewInput,
                      isCurrent: @MainActor @Sendable () -> Bool) async throws {
    guard await isCurrent(), let latest = try? await git.localReviewContext(repository), latest == input.context,
          await isCurrent() else { throw AgentReviewFailure.staleLocalSnapshot }
    try Task.checkCancellation()
}

struct LocalReviewSummary: View {
    let result: LocalReviewResult
    let select: (LocalReviewResult.Finding) -> Void
    @State private var expanded = true
    @State private var category: AgentReviewFinding.Category?
    @State private var severity: String?

    private var visible: [LocalReviewResult.Finding] {
        result.findings.filter {
            (category == nil || $0.finding.category == category) &&
            (severity == nil || $0.finding.severity == severity)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 8) {
                    if result.stale {
                        Label("Changes updated. Run AI Review again for current findings.", systemImage: "arrow.clockwise")
                            .foregroundStyle(Theme.amber)
                    } else {
                        summary
                        if !result.findings.isEmpty { filters; findingList }
                        else { Text("No actionable findings in the reviewed text.").foregroundStyle(Theme.secondary) }
                    }
                }.font(.system(size: 11)).padding(.top, 8)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.violet)
                    Text("Private AI Review").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                    if !result.stale { CountBadge(value: result.findings.count) }
                }
            }
        }.padding(9)
        .background(Theme.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border).allowsHitTesting(false))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(result.context.files.count) change entries reviewed · \(result.context.omittedFileCount) skipped")
                .foregroundStyle(Theme.muted)
                .help("A file with both staged and unstaged changes counts as two entries.")
            Text(verbatim: result.summary).foregroundStyle(Theme.secondary)
                .textSelection(.enabled).lineLimit(4).help(result.summary)
        }
    }

    private var filters: some View {
        HStack(spacing: 5) {
            Picker("Category", selection: $category) {
                Text("All categories").tag(nil as AgentReviewFinding.Category?)
                ForEach(AgentReviewFinding.Category.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            Picker("Severity", selection: $severity) {
                Text("All severities").tag(nil as String?)
                ForEach(["critical", "high", "medium", "low"], id: \.self) { Text($0.capitalized).tag(Optional($0)) }
            }
        }.labelsHidden().controlSize(.small)
    }

    private var findingList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if visible.isEmpty { Text("No findings match these filters.").foregroundStyle(Theme.muted) }
                ForEach(visible) { item in
                    Button { select(item) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.finding.message).foregroundStyle(Theme.text)
                                .lineLimit(2).multilineTextAlignment(.leading)
                            Text([item.finding.severity.capitalized, item.finding.category?.title,
                                  item.file.layer.rawValue, "\((item.file.path as NSString).lastPathComponent):\(item.finding.line)"]
                                .compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                        }.padding(6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(InteractiveStyle())
                        .help(item.file.path + "\n" + item.finding.message)
                }
            }
        }.frame(minHeight: 38, maxHeight: min(155, CGFloat(max(1, visible.count)) * 57)).compactScrollbars()
    }
}
