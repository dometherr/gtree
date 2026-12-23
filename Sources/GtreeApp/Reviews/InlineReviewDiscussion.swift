import AppKit
import GtreeCore
import SwiftUI

/// Presentation-only data for the diff. Private AI findings never enter the
/// hosted discussion model or its reply, resolve and publication actions.
enum InlineReviewItem: Identifiable, Equatable {
    enum ID: Hashable { case discussion(String), finding(UUID), conversation(HostedLineAnchor) }
    case discussion(HostedDiscussion)
    case finding(Finding, HostedLineAnchor)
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
    var isResolved: Bool {
        if case .discussion(let thread) = self { return thread.resolved == true }
        return false
    }

    var footer: String { "Click line badge to collapse" }

    var comments: [Comment] {
        switch self {
        case .discussion(let thread):
            return thread.comments.map { Comment(id: $0.id, author: "@\($0.author)", body: $0.body) }
        case .finding(let finding, _):
            return [Comment(id: finding.id.uuidString, author: "ChatGPT · \(finding.severity.capitalized)", body: finding.message)]
        case .conversation(_, let messages):
            return messages.enumerated().map { index, message in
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

    struct Finding: Equatable {
        let id: UUID
        let severity: String
        let message: String

        init(_ item: PrivateFinding) {
            id = item.id
            severity = item.finding.severity
            message = item.message
        }
    }

    struct Comment: Identifiable, Equatable { let id: String; let author: String; let body: String }
}

/// A bounded, expandable thread beside its code. The inspector provides reply
/// and resolution controls while the diff displays the complete conversation.
struct InlineReviewDiscussion: View {
    let threads: [InlineReviewItem]
    let width: CGFloat
    @Environment(\.translucentWorkspace) private var translucent

    static let maximumWidth: CGFloat = 440

    static func cardWidth(availableWidth: CGFloat) -> CGFloat {
        max(1, min(maximumWidth, availableWidth - min(20, availableWidth / 8) - 6))
    }

    private static func bodyHeight(_ body: String, width: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let bounds = ((body.isEmpty ? " " : body) as NSString).boundingRect(
            with: NSSize(width: max(1, width - 24), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: paragraph])
        return max(17, ceil(bounds.height) + 4)
    }

    static func height(for threads: [InlineReviewItem], availableWidth: CGFloat) -> CGFloat {
        let width = cardWidth(availableWidth: availableWidth)
        return threads.reduce(CGFloat.zero) { total, thread in
            total + 60 + thread.comments.reduce(CGFloat.zero) { $0 + 23 + bodyHeight($1.body, width: width) }
        }
    }

    var body: some View {
        let cardWidth = Self.cardWidth(availableWidth: width)
        VStack(alignment: .leading, spacing: 5) {
            ForEach(threads) { thread in
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                VStack(alignment: .leading, spacing: 5) {
                    Label(thread.title, systemImage: thread.isResolved ? "checkmark.circle.fill" : thread.isPrivate ? "sparkles" : "bubble.left.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .frame(height: 14, alignment: .leading)
                    ForEach(thread.comments) { comment in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(comment.author).font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.secondary).lineLimit(1)
                                .frame(height: 14, alignment: .leading)
                            Text(comment.body).font(.system(size: 13)).foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .frame(height: Self.bodyHeight(comment.body, width: cardWidth), alignment: .topLeading)
                        }
                    }
                    Text(thread.footer).font(.system(size: 10)).foregroundStyle(Theme.muted)
                        .lineLimit(1).frame(height: 13, alignment: .leading)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(width: cardWidth, alignment: .leading)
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
            }
        }
        .padding(.bottom, 5)
    }
}
