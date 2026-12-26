import GtreeCore
import SwiftUI

extension HostedDiscussion {
    /// GitHub records an empty COMMENTED review when inline comments are published.
    /// Its actual comments are already represented by their individual threads.
    var isEmptyCommentActivity: Bool {
        anchor == nil && resolved == nil && !canReply && !comments.isEmpty && comments.allSatisfy {
            $0.kind?.lowercased() == "commented" && $0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

private extension HostedReviewComment {
    var decision: (title: String, symbol: String, color: Color)? {
        switch kind?.lowercased() {
        case "approve", "approved": ("Approved", "checkmark.circle.fill", Theme.accent)
        case "requestchanges", "changes_requested", "request_changes": ("Changes requested", "exclamationmark.circle.fill", Theme.amber)
        case "dismissed": ("Review dismissed", "minus.circle", Theme.secondary)
        default: nil
        }
    }
}

struct ReviewDiscussionCard: View {
    let thread: HostedDiscussion
    let focused: Bool
    let navigationEnabled: Bool
    let actionsEnabled: Bool
    let resolutionAvailable: Bool
    let navigate: (HostedLineAnchor) -> Void
    let reply: () -> Void
    let resolve: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedResolved = false

    private var isResolved: Bool { thread.resolved == true }
    private var expanded: Bool { !isResolved || expandedResolved }
    private var commentCount: String { "\(thread.comments.count) \(thread.comments.count == 1 ? "comment" : "comments")" }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if isResolved { resolvedSummary }
            if expanded { details }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.canvas.opacity(isResolved ? 0.48 : 0.65), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(
            focused ? Theme.accent.opacity(0.5) : isResolved ? Theme.accent.opacity(0.20) : .clear, lineWidth: 1))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: expanded)
        .onChange(of: thread.resolved) { _, _ in expandedResolved = false }
        .onChange(of: focused, initial: true) { _, value in
            if value && isResolved { expandedResolved = true }
        }
    }

    private var resolvedSummary: some View {
        Button { expandedResolved.toggle() } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Resolved").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                    Text(thread.anchor.map { "\(($0.path as NSString).lastPathComponent):\($0.line)" } ?? thread.comments.first.map { "@\($0.author)" } ?? "Conversation")
                        .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(commentCount).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
                Image(systemName: expandedResolved ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(InteractiveStyle(radius: 8))
        .accessibilityLabel(expandedResolved ? "Collapse resolved discussion" : "Expand resolved discussion")
        .accessibilityValue(commentCount)
        .help(expandedResolved ? "Collapse resolved discussion" : "Read the resolved conversation and reopen if needed")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let anchor = thread.anchor {
                HStack(alignment: .top, spacing: 6) {
                    Button { navigate(anchor) } label: {
                        Text("\(anchor.path):\(anchor.line)").font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(thread.outdated ? Theme.muted : Theme.accent).lineLimit(2)
                    }.buttonStyle(InteractiveStyle()).disabled(thread.outdated || !navigationEnabled)
                        .help(navigationEnabled ? "View the discussion line" : "Changed files are still loading")
                    Spacer(minLength: 4)
                    if thread.resolved == false {
                        Label("Open", systemImage: "bubble.left").font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.secondary).fixedSize()
                    }
                }
            }
            if thread.outdated {
                Label("Outdated revision", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 10)).foregroundStyle(Theme.amber)
            }
            ForEach(thread.comments) { comment in
                VStack(alignment: .leading, spacing: 5) {
                    if let decision = comment.decision {
                        HStack(spacing: 7) {
                            Label(decision.title, systemImage: decision.symbol)
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(decision.color)
                            Text("@\(comment.author)").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        }
                    } else {
                        Text("@\(comment.author)\(comment.kind.map { " · \($0)" } ?? "")")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                    }
                    if !comment.body.isEmpty {
                        Text(comment.body).font(.system(size: 13)).foregroundStyle(Theme.text).textSelection(.enabled)
                    }
                }
            }
            HStack {
                if thread.canReply { Button("Reply", action: reply).buttonStyle(SoftButton(compact: true)) }
                if resolutionAvailable, let resolved = thread.resolved {
                    if resolved {
                        Button("Reopen") { resolve(false) }.buttonStyle(SoftButton(compact: true))
                    } else {
                        Button("Resolve") { resolve(true) }.buttonStyle(AccentButton(compact: true))
                    }
                }
            }.disabled(!actionsEnabled)
        }
    }
}
