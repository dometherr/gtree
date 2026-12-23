import GtreeCore
import SwiftUI

/// Presentation-only data for the diff. Private AI findings never enter the
/// hosted discussion model or its reply, resolve and publication actions.
enum InlineReviewItem: Identifiable, Equatable {
    enum ID: Hashable { case discussion(String), finding(UUID), conversation(HostedLineAnchor) }
    case discussion(HostedDiscussion)
    case finding(PrivateFinding, HostedLineAnchor)
    case conversation(HostedLineAnchor, [AgentReviewMessage])

    var id: ID {
        switch self {
        case .discussion(let thread): .discussion(thread.id)
        case .finding(let finding, _): .finding(finding.id)
        case .conversation(let anchor, _): .conversation(anchor)
        }
    }

    var anchor: HostedLineAnchor? {
        switch self {
        case .discussion(let thread): thread.anchor
        case .finding(_, let anchor): anchor
        case .conversation(let anchor, _): anchor
        }
    }

    var isPrivate: Bool {
        if case .discussion = self { return false }
        return true
    }
    var footer: String { isPrivate ? "Private · Full details in AI Review" : "Full thread in Discussion" }

    var comments: [Comment] {
        switch self {
        case .discussion(let thread):
            let comments = thread.comments.count > 2 ? Array(thread.comments.prefix(1)) + Array(thread.comments.suffix(1)) : thread.comments
            return comments.map { Comment(id: $0.id, author: "@\($0.author)", body: $0.body) }
        case .finding(let finding, _):
            return [Comment(id: finding.id.uuidString, author: "ChatGPT · \(finding.finding.severity.capitalized)", body: finding.message)]
        case .conversation(_, let messages):
            return messages.suffix(2).enumerated().map { index, message in
                Comment(id: String(index), author: message.role == "user" ? "You" : "ChatGPT", body: message.text)
            }
        }
    }

    var title: String {
        let line = anchor.map { "\($0.side == .old ? "Before" : "After") · Line \($0.line)" } ?? "Discussion"
        switch self {
        case .discussion(let thread): return "\(line) · \(thread.comments.count) \(thread.comments.count == 1 ? "comment" : "comments")\(thread.resolved == true ? " · Resolved" : "")"
        case .finding: return "Private AI finding · \(line)"
        case .conversation: return "Private AI conversation · \(line)"
        }
    }

    struct Comment: Identifiable, Equatable { let id: String; let author: String; let body: String }
}

/// Compact context directly beside the affected code. The inspector retains every
/// comment and all reply and resolution controls.
struct InlineReviewDiscussion: View {
    let threads: [InlineReviewItem]
    @Environment(\.translucentWorkspace) private var translucent

    static func height(for threads: [InlineReviewItem]) -> CGFloat {
        threads.reduce(0) { $0 + 57 + CGFloat($1.comments.count) * 65 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(threads) { thread in
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                VStack(alignment: .leading, spacing: 5) {
                    Label(thread.title, systemImage: thread.isPrivate ? "sparkles" : "bubble.left.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                    ForEach(thread.comments) { comment in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(comment.author).font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.secondary).lineLimit(1)
                            Text(comment.body).font(.system(size: 13)).foregroundStyle(Theme.text)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }.frame(height: 60, alignment: .topLeading)
                    }
                    Text(thread.footer).font(.system(size: 10)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: 440, alignment: .leading)
                .frame(height: Self.height(for: [thread]) - 12, alignment: .topLeading)
                .background {
                    if translucent { shape.fill(.ultraThinMaterial) }
                    shape.fill(Theme.canvas.opacity(translucent ? 0.64 : 1))
                    shape.strokeBorder(Theme.accent.opacity(0.20), lineWidth: 1)
                }
                .overlay(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.accent.opacity(0.65))
                        .frame(width: 6, height: 6)
                        .rotationEffect(.degrees(45))
                        .offset(x: 16, y: -3)
                }
                .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
                .padding(.top, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.bottom, 5)
    }
}
