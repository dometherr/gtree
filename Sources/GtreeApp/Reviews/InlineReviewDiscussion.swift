import GtreeCore
import SwiftUI

/// Compact context directly beside the affected code. The inspector retains every
/// comment and all reply and resolution controls.
struct InlineReviewDiscussion: View {
    let threads: [HostedDiscussion]

    static func comments(for thread: HostedDiscussion) -> [HostedReviewComment] {
        guard thread.comments.count > 2 else { return thread.comments }
        return Array(thread.comments.prefix(1)) + Array(thread.comments.suffix(1))
    }

    static func title(for thread: HostedDiscussion) -> String {
        let line = thread.anchor.map { "\($0.side == .old ? "Before" : "After") · Line \($0.line)" } ?? "Discussion"
        return "\(line) · \(thread.comments.count) \(thread.comments.count == 1 ? "comment" : "comments")\(thread.resolved == true ? " · Resolved" : "")"
    }

    static func height(for threads: [HostedDiscussion]) -> CGFloat {
        threads.reduce(0) { $0 + 43 + CGFloat(comments(for: $1).count) * 61 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(threads) { thread in
                VStack(alignment: .leading, spacing: 4) {
                    Label(Self.title(for: thread), systemImage: "bubble.left.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                    ForEach(Self.comments(for: thread)) { comment in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("@\(comment.author)").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.secondary).lineLimit(1)
                            Text(comment.body).font(.system(size: 12)).foregroundStyle(Theme.text)
                                .lineLimit(2).frame(maxWidth: .infinity, alignment: .topLeading)
                        }.frame(height: 57, alignment: .topLeading)
                    }
                    Text("Full thread in Discussion").font(.system(size: 10)).foregroundStyle(Theme.muted)
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Self.height(for: [thread]) - 5, alignment: .topLeading)
                .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .leading) {
                    Capsule().fill(Theme.accent.opacity(0.65)).frame(width: 2).padding(.vertical, 6)
                }
            }
        }
        .padding(.bottom, 5)
    }
}
