import GtreeCore
import SwiftUI

/// Compact context directly beside the affected code. The inspector retains every
/// comment and all reply and resolution controls.
struct InlineReviewDiscussion: View {
    let threads: [HostedDiscussion]
    @Environment(\.translucentWorkspace) private var translucent

    static func comments(for thread: HostedDiscussion) -> [HostedReviewComment] {
        guard thread.comments.count > 2 else { return thread.comments }
        return Array(thread.comments.prefix(1)) + Array(thread.comments.suffix(1))
    }

    static func title(for thread: HostedDiscussion) -> String {
        let line = thread.anchor.map { "\($0.side == .old ? "Before" : "After") · Line \($0.line)" } ?? "Discussion"
        return "\(line) · \(thread.comments.count) \(thread.comments.count == 1 ? "comment" : "comments")\(thread.resolved == true ? " · Resolved" : "")"
    }

    static func height(for threads: [HostedDiscussion]) -> CGFloat {
        threads.reduce(0) { $0 + 57 + CGFloat(comments(for: $1).count) * 65 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(threads) { thread in
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                VStack(alignment: .leading, spacing: 5) {
                    Label(Self.title(for: thread), systemImage: "bubble.left.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                    ForEach(Self.comments(for: thread)) { comment in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("@\(comment.author)").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.secondary).lineLimit(1)
                            Text(comment.body).font(.system(size: 13)).foregroundStyle(Theme.text)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }.frame(height: 60, alignment: .topLeading)
                    }
                    Text("Full thread in Discussion").font(.system(size: 10)).foregroundStyle(Theme.muted)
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
