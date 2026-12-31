import AppKit
import Combine
import GtreeCore
import SwiftUI

/// A line can contain both hosted discussion threads and private findings.
struct ReviewLineMarker: Equatable {
    enum Status: Equatable { case open, resolved, privateNote }
    let count: Int
    let status: Status
    static let width: CGFloat = 36
    static let height: CGFloat = 22
    static let radius: CGFloat = 6

    init(count: Int, status: Status = .open) {
        self.count = count
        self.status = status
    }

    init(items: [InlineReviewItem]) {
        count = items.count
        if items.contains(where: { !$0.isPrivate && !$0.isResolved }) { status = .open }
        else if items.contains(where: \.isPrivate) { status = .privateNote }
        else { status = .resolved }
    }

    var symbol: String {
        switch status {
        case .open: "bubble.left.fill"
        case .resolved: "checkmark.circle.fill"
        case .privateNote: "sparkles"
        }
    }

    var color: Color {
        status == .privateNote ? Color(red: 0.73, green: 0.64, blue: 0.98) : Theme.accent
    }

    var countText: String { count > 9 ? "9+" : String(count) }

    func actionTitle(expanded: Bool) -> String {
        "\(expanded ? "Hide" : "Show") \(status == .privateNote ? "private line notes" : "line discussions")"
    }

    func actionLabel(expanded: Bool, location: String) -> String {
        "\(actionTitle(expanded: expanded)) · \(location) · \(label)"
    }

    static func frame(x: CGFloat, rowY: CGFloat, rowHeight: CGFloat) -> CGRect {
        let height = min(Self.height, rowHeight)
        return CGRect(x: x, y: rowY + (rowHeight - height) / 2, width: width, height: height)
    }

    var label: String {
        switch status {
        case .open: "\(count) open \(count == 1 ? "discussion" : "discussions")"
        case .resolved: "\(count) resolved \(count == 1 ? "discussion" : "discussions")"
        case .privateNote: "\(count) private AI \(count == 1 ? "note" : "notes")"
        }
    }
}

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

        init(id: UUID, severity: String, message: String) {
            self.id = id
            self.severity = severity
            self.message = message
        }

        init(_ item: PrivateFinding) {
            self.init(id: item.id, severity: item.finding.severity, message: item.message)
        }
    }

    struct Comment: Identifiable, Equatable { let id: String; let author: String; let body: String }
}

@MainActor
final class InlineReviewReplyDrafts: ObservableObject {
    struct FocusRequest: Equatable {
        let threadID: String
        private let generation = UUID()
    }

    @Published private(set) var bodies: [String: String] = [:]
    private var pendingFocus: FocusRequest?

    func begin(_ id: String) {
        guard bodies[id] == nil else { return }
        pendingFocus = FocusRequest(threadID: id)
        bodies[id] = ""
    }

    func cancel(_ id: String) {
        if pendingFocus?.threadID == id { discardPendingFocus() }
        bodies.removeValue(forKey: id)
    }

    func clear() {
        discardPendingFocus()
        bodies.removeAll()
    }

    func focusRequest(for id: String) -> FocusRequest? {
        pendingFocus?.threadID == id ? pendingFocus : nil
    }

    func consumeFocus(_ request: FocusRequest) -> Bool {
        guard pendingFocus == request else { return false }
        discardPendingFocus()
        return true
    }

    func discardPendingFocus() { pendingFocus = nil }

    func discardFocus(forClosing ids: Set<InlineReviewItem.ID>) {
        if let pendingFocus, ids.contains(.discussion(pendingFocus.threadID)) { discardPendingFocus() }
    }

    func binding(for id: String) -> Binding<String> {
        Binding(get: { self.bodies[id] ?? "" }, set: {
            if self.bodies[id] != nil { self.bodies[id] = $0 }
        })
    }
}

struct InlineReviewActions {
    struct Presentation: Equatable {
        let scope: String
        let acceptsReplies: Bool
        var supportsResolution = false
        let enabled: Bool
        let sample: Bool
        let composing: Set<String>

        func canReply(to thread: HostedDiscussion) -> Bool { acceptsReplies && thread.canReply }
        func canResolve(_ thread: HostedDiscussion) -> Bool { supportsResolution && thread.resolved == false }
        func isComposing(_ thread: HostedDiscussion) -> Bool { canReply(to: thread) && composing.contains(thread.id) }
    }

    let presentation: Presentation
    let drafts: InlineReviewReplyDrafts
    let collapse: ([InlineReviewItem.ID]) -> Void
    let submit: (HostedDiscussion) -> Void
    let resolve: (HostedDiscussion) -> Void
}

/// The same section sits in the reserved row of either review diff layout.
struct InlineReviewDiscussion: View {
    let threads: [InlineReviewItem]
    let width: CGFloat
    let actions: InlineReviewActions
    var focusRequest: PassthroughSubject<Void, Never>? = nil
    var workspaceTranslucent: Bool? = nil
    @Environment(\.translucentWorkspace) private var translucent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @FocusState private var collapseFocused: Bool

    private static let sectionInset: CGFloat = 8
    private static let sectionSpacing: CGFloat = 5
    private static let replySpacing: CGFloat = 9
    private static let horizontalInset: CGFloat = 12
    private static let commentInset: CGFloat = 8

    private static func bodyHeight(_ body: String, width: CGFloat) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let bounds = ((body.isEmpty ? " " : body + (body.hasSuffix("\n") ? " " : "")) as NSString).boundingRect(
            with: NSSize(width: max(1, width - 2 * (sectionInset + horizontalInset + commentInset)), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 13), .paragraphStyle: paragraph])
        return max(18, ceil(bounds.height) + 3)
    }

    static func height(for threads: [InlineReviewItem], width: CGFloat,
                       presentation: InlineReviewActions.Presentation?) -> CGFloat {
        guard !threads.isEmpty else { return 0 }
        return threads.reduce(42 + 2 * sectionSpacing) { total, thread in
            let comments = thread.comments.reduce(CGFloat.zero) { $0 + 27 + bodyHeight($1.body, width: width) }
            var controls: CGFloat = 0
            if case .discussion(let discussion) = thread, let presentation,
               presentation.canReply(to: discussion) || presentation.canResolve(discussion) {
                controls = replySpacing + (presentation.isComposing(discussion) ? 97 : 28)
            }
            return total + (showsThreadTitle(thread, count: threads.count) ? 22 : 0) + comments + controls
        }
    }

    private static func showsThreadTitle(_ thread: InlineReviewItem, count: Int) -> Bool {
        count > 1 || thread.isPrivate || thread.isResolved
    }

    private var sectionTitle: String {
        let lines = threads.compactMap { item in
            item.anchor.map { "\($0.side == .old ? "Before" : "After") line \($0.line)" }
        }
        var anchors: [String] = []
        for line in lines where !anchors.contains(line) { anchors.append(line) }
        let hosted = threads.filter { !$0.isPrivate }
        let count = hosted.reduce(0) { $0 + $1.comments.count }
        let summary = hosted.isEmpty ? "Private AI notes" : "\(hosted.count) \(hosted.count == 1 ? "discussion" : "discussions") · \(count) \(count == 1 ? "comment" : "comments")"
        return (anchors + [summary]).joined(separator: " · ")
    }

    var body: some View {
        Panel(translucentOpacity: 0.72) { content }
            .environment(\.translucentWorkspace, (workspaceTranslucent ?? translucent) && !reduceTransparency)
            .padding(.horizontal, Self.sectionInset)
            .padding(.vertical, Self.sectionSpacing)
            .frame(width: width, alignment: .leading)
            .tint(Theme.accent)
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .contain)
            .onReceive(focusRequest?.eraseToAnyPublisher() ?? Empty<Void, Never>().eraseToAnyPublisher()) { _ in
                collapseFocused = true
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(sectionTitle, systemImage: threads.allSatisfy(\.isPrivate) ? "sparkles" : "bubble.left.and.text.bubble.right")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                    .lineLimit(1).help(sectionTitle)
                Spacer(minLength: 4)
                Button {
                    actions.collapse(threads.map(\.id))
                } label: {
                    Label("Collapse", systemImage: "chevron.up").lineLimit(1)
                }.buttonStyle(SoftButton(compact: true))
                    .focused($collapseFocused)
            }.frame(height: 26)
            ForEach(threads) { thread in
                if Self.showsThreadTitle(thread, count: threads.count) {
                    Text(thread.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(thread.isPrivate ? Theme.violet : Theme.secondary)
                        .lineLimit(1).frame(height: 22, alignment: .leading)
                }
                ForEach(thread.comments.indices, id: \.self) { index in
                    let comment = thread.comments[index]
                    VStack(alignment: .leading, spacing: 2) {
                        Text(comment.author).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.secondary).lineLimit(1)
                            .frame(height: 15, alignment: .leading)
                        Text(comment.body).font(.system(size: 13)).foregroundStyle(Theme.text)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading)
                            .frame(height: Self.bodyHeight(comment.body, width: width), alignment: .topLeading)
                    }
                    .padding(.horizontal, Self.commentInset).padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(!thread.isPrivate && !index.isMultiple(of: 2) ? Theme.soft.opacity(0.46) : .clear,
                                in: RoundedRectangle(cornerRadius: 4))
                    .clipped()
                }
                if case .discussion(let discussion) = thread,
                   actions.presentation.canReply(to: discussion) || actions.presentation.canResolve(discussion) {
                    InlineDiscussionControls(thread: discussion, actions: actions, drafts: actions.drafts)
                        .padding(.top, Self.replySpacing)
                }
            }
        }
        .padding(.horizontal, Self.horizontalInset).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InlineDiscussionControls: View {
    let thread: HostedDiscussion
    let actions: InlineReviewActions
    @ObservedObject var drafts: InlineReviewReplyDrafts

    var body: some View {
        if actions.presentation.canReply(to: thread), let body = drafts.bodies[thread.id] {
            VStack(alignment: .leading, spacing: 5) {
                InlineReplyEditor(threadID: thread.id, drafts: drafts, editable: actions.presentation.enabled)
                    .padding(4).frame(height: 60)
                    .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6))
                HStack(spacing: 8) {
                    Button("Cancel") { drafts.cancel(thread.id) }.buttonStyle(SoftButton(compact: true))
                    Button(actions.presentation.sample ? "Add Reply" : "Publish Reply") {
                        actions.submit(thread)
                    }.buttonStyle(SoftButton(active: true, compact: true))
                        .disabled(!actions.presentation.enabled || body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.frame(height: 26)
            }.padding(.vertical, 3)
        } else {
            HStack(spacing: 8) {
                if actions.presentation.canReply(to: thread) {
                    Button("Reply in Diff") { drafts.begin(thread.id) }.buttonStyle(SoftButton(compact: true))
                }
                if actions.presentation.canResolve(thread) {
                    Button("Resolve") { actions.resolve(thread) }.buttonStyle(AccentButton(compact: true))
                }
            }.disabled(!actions.presentation.enabled)
                .frame(height: 28)
        }
    }
}
