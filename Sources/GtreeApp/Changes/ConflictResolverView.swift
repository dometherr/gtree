import AppKit
import GtreeCore
import SwiftUI

struct ConflictResolverView: View {
    @ObservedObject var model: WorkspaceModel
    let repository: URL
    let path: String
    let operation: GitOperationState
    @ObservedObject var connection: AgentConnectionStatus
    @Bindable var session: ConflictResolverSession
    let openAgentSettings: () -> Void

    @AppStorage("translucentWindow") private var translucentWindow = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var snapshot: ConflictSnapshot?
    @State private var side: Side = .current
    @State private var sourceLines: [Side: [DiffLine]] = [:]
    @State private var lineMatches = ConflictLineMatches(base: nil, current: nil, incoming: nil)
    @State private var scrollCache = DiffScrollCache()
    @State private var wrapVersions = true
    @State private var versionHeight = 266.0
    @State private var baseWidth: Double?
    @State private var currentWidth: Double?
    @State private var result = ""
    @State private var deleteResult = false
    @State private var confirmingRemoval = false
    @State private var savedButUnstaged = false
    @State private var needsReopen = false
    @State private var suggestionInput: AgentReviewInput?
    @State private var error: String?
    @State private var suggestion: Suggestion?

    private var git: GitService { model.git }
    private var busy: Bool { session.busy }
    private var translucent: Bool { translucentWindow && !reduceTransparency }
    private var isCurrent: Bool {
        guard model.repo?.path == repository, let live = model.repo?.operation else { return false }
        return live.isSameOperation(as: operation) && live.paths.contains(path) && !needsReopen
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            divider
            if let snapshot {
                GeometryReader { geometry in
                    let lower = min(185, max(125, geometry.size.height * 0.34))
                    let upper = max(lower, geometry.size.height - 225)
                    let height = min(max(versionHeight, lower), upper)
                    VStack(spacing: 0) {
                        versions(snapshot).frame(height: height)
                        PaneDivider(width: $versionHeight, renderedWidth: height, direction: -1,
                                    minimum: lower, maximum: upper, defaultWidth: 266, axis: .vertical,
                                    accessibilityName: "Resize versions and result")
                        resolutionEditor(snapshot).frame(maxHeight: .infinity)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxHeight: .infinity)
            } else {
                if busy {
                    ProgressView("Reading conflict versions…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.badge.ellipsis").font(.system(size: 26)).foregroundStyle(Theme.accent)
                        Text("Conflict preview unavailable").font(.system(size: 15, weight: .semibold))
                        if let error { Text(error).foregroundStyle(Theme.secondary).textSelection(.enabled) }
                    }
                    .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            divider
            footer
        }
        .frame(minWidth: 620, idealWidth: 1320, maxWidth: .infinity,
               minHeight: 560, idealHeight: 860, maxHeight: .infinity)
        .background { WorkspaceBackdrop(translucent: translucent, opaqueFill: Theme.panel, translucentTitlebar: false) }
        .environment(\.translucentWorkspace, translucent)
        .preferredColorScheme(.dark)
        .task { await load() }
        .onChange(of: isCurrent) { _, current in
            if !current {
                suggestion = nil
                confirmingRemoval = false
            }
        }
        .confirmationDialog("Resolve by removing this file?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Use Removal for Result", role: .destructive) {
                deleteResult = true
                session.hasDraft = true
            }
        } message: {
            Text("Resolve Conflict will remove this file from the working tree and stage the removal.")
        }
        .alert("Discard the result draft?", isPresented: $session.confirmingClose) {
            Button("Keep Editing", role: .cancel) {}
            Button("Discard Draft", role: .destructive) { session.close() }
        } message: {
            Text("Closing will discard edits that have not been written to the working file.")
        }
        .sheet(item: $suggestion) { suggestion in
            ConflictSuggestionView(snapshot: suggestion.snapshot, input: suggestion.input,
                                   repository: repository, git: git, connection: connection,
                                   isCurrent: { isCurrent && connection.connected }) { suggested in
                result = suggested
                deleteResult = false
                session.hasDraft = true
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.amber)
                    .frame(width: 36, height: 36)
                    .background(Theme.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Resolve Conflict")
                        .font(.system(size: 19, weight: .semibold)).tracking(-0.5).foregroundStyle(Theme.text)
                    Text(verbatim: path)
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(path)
                }
                Spacer(minLength: 10)
                if let operation = snapshot?.operation {
                    VStack(alignment: .trailing, spacing: 5) {
                        Text("\(operation.kind.rawValue) in progress")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.amber)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(Theme.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                        Text(operationSummary(operation))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                }
            }
            suggestionActions
            if snapshot?.operation.kind == .rebase {
                Text("Current shows the history you are rebasing onto. Incoming shows the commit being replayed.")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .background(Theme.panelRaised.opacity(0.66))
    }

    private func operationSummary(_ operation: GitOperationState) -> String {
        var parts = [operation.originalBranch].filter { !$0.isEmpty }
        if let step = operation.step, let total = operation.total {
            parts.append("Commit \(step) of \(total)")
        }
        if let incoming = operation.incoming { parts.append("Incoming \(incoming.prefix(8))") }
        return parts.joined(separator: " · ")
    }

    private func versions(_ snapshot: ConflictSnapshot) -> some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 890
            VStack(spacing: 7) {
                HStack(spacing: 8) {
                    SectionTitle(text: "Versions")
                    Spacer(minLength: 8)
                    if !wide {
                        ReviewTabs(options: Side.allCases, selection: $side, title: { $0.rawValue })
                            .frame(width: 223)
                    }
                    GlyphButton(symbol: wrapVersions ? "text.alignleft" : "arrow.left.and.right",
                                label: wrapVersions ? "Turn off version line wrapping" : "Turn on version line wrapping") {
                        wrapVersions.toggle()
                    }
                }.padding(.horizontal, 5)
                if wide {
                    versionColumns(snapshot, width: geometry.size.width)
                } else {
                    versionPane(side, snapshot: snapshot)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func versionColumns(_ snapshot: ConflictSnapshot, width: CGFloat) -> some View {
        let available = width - 20
        let minimum = 220.0
        let equal = available / 3
        let base = min(max(baseWidth ?? equal, minimum), available - 2 * minimum)
        let current = min(max(currentWidth ?? equal, minimum), available - base - minimum)
        return HStack(spacing: 0) {
            versionPane(.base, snapshot: snapshot).frame(width: base)
            PaneDivider(width: Binding(get: { base }, set: { baseWidth = $0 }), renderedWidth: base,
                        direction: 1, minimum: minimum, maximum: available - current - minimum,
                        defaultWidth: equal, accessibilityName: "Resize Base version")
            versionPane(.current, snapshot: snapshot).frame(width: current)
            PaneDivider(width: Binding(get: { current }, set: { currentWidth = $0 }), renderedWidth: current,
                        direction: 1, minimum: minimum, maximum: available - base - minimum,
                        defaultWidth: equal, accessibilityName: "Resize Current and Incoming versions")
            versionPane(.incoming, snapshot: snapshot)
        }
    }

    private func versionPane(_ version: Side, snapshot: ConflictSnapshot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(version.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(versionDetail(version, snapshot: snapshot)).font(.system(size: 10))
                        .foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 2)
                if version != .base || snapshot.base != nil {
                    Button(sideText(version, from: snapshot) == nil ? "Use Removal…" : "Use \(version.rawValue)") {
                        useVersion(version, from: snapshot)
                    }
                    .buttonStyle(SoftButton(compact: true)).disabled(busy)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Theme.panelRaised)
            divider
            if let lines = sourceLines[version] {
                NativeDiffEditor(lines: lines, source: true, wrap: wrapVersions, scrollKey: version.rawValue,
                                 scrollCache: scrollCache, syntax: SourceSyntax(path: path),
                                 accessibilityName: "\(version.rawValue) file contents",
                                 sourceLineMatches: versionMatches(version), selection: .constant([]))
            } else {
                Label("File absent", systemImage: "doc.badge.minus")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .documentSurface()
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func versionDetail(_ version: Side, snapshot: ConflictSnapshot) -> String {
        switch version {
        case .base: "Common ancestor"
        case .current: snapshot.operation.kind == .rebase ? "History being rebased onto" : "HEAD before merge"
        case .incoming: snapshot.operation.kind == .rebase ? "Commit being replayed" : "Changes being merged"
        }
    }

    private func versionMatches(_ version: Side) -> [Int: ConflictLineMatch] {
        switch version {
        case .base: [:]
        case .current: Dictionary(uniqueKeysWithValues: lineMatches.current.map { ($0, .current) })
        case .incoming: Dictionary(uniqueKeysWithValues: lineMatches.incoming.map { ($0, .incoming) })
        }
    }

    private func resolutionEditor(_ snapshot: ConflictSnapshot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Result").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Working file resolution").font(.system(size: 10)).foregroundStyle(Theme.secondary)
                }
                Spacer()
                if deleteResult {
                    Button("Keep Text Result") {
                        deleteResult = false
                        session.hasDraft = true
                    }.buttonStyle(SoftButton(compact: true)).disabled(busy)
                } else if snapshot.base != nil && (snapshot.current == nil || snapshot.incoming == nil) {
                    Button("Resolve by Removing File…") { confirmingRemoval = true }
                        .buttonStyle(SoftButton(compact: true)).disabled(busy)
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(Theme.panelRaised)
            divider
            legend
            divider
            ZStack {
                ConflictResultEditor(text: Binding(get: { result }, set: {
                    result = $0
                    session.hasDraft = true
                }), path: path, matches: lineMatches, editable: !busy && !deleteResult && isCurrent)
                    .opacity(deleteResult ? 0 : 1)
                    .allowsHitTesting(!deleteResult).accessibilityHidden(deleteResult)
                if deleteResult {
                    Label("Resolve Conflict removes this file and stages the removal.",
                          systemImage: "doc.badge.minus")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .documentSurface()
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.accent.opacity(0.30)).allowsHitTesting(false) }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            matchKey("Matches Current change", match: .current)
            matchKey("Matches Incoming change", match: .incoming)
            Spacer(minLength: 0)
            Text(lineMatches.isLimited || !ConflictLineMatches.withinBudget(result)
                 ? "Result highlights limited for large files" : "Shared, unchanged and unmatched text has no highlight")
                .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
    }

    private func matchKey(_ title: String, match: ConflictLineMatch) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(match.tint.opacity(0.18))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(match.tint.opacity(0.65)) }
                .frame(width: 12, height: 10).accessibilityHidden(true)
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.text)
        }.fixedSize(horizontal: true, vertical: false)
    }

    private var aiUnavailable: String? {
        if busy { return "Wait for the resolver to finish." }
        if !isCurrent { return "The selected conflict must still be active." }
        if !connection.connected { return "Connect ChatGPT to preview an AI suggestion." }
        if suggestionInput == nil { return "This conflict does not have eligible text for AI review." }
        return nil
    }

    private var suggestionActions: some View {
        HStack(spacing: 8) {
            Button {
                if let snapshot, let suggestionInput {
                    suggestion = Suggestion(snapshot: snapshot, input: suggestionInput)
                }
            } label: {
                Label("Suggest Resolution with AI", systemImage: "sparkles")
            }
            .buttonStyle(SoftButton(active: aiUnavailable == nil, minimumHeight: 36))
            .disabled(aiUnavailable != nil)
            .accessibilityHint(aiUnavailable ?? "Previews the exact text before sending")
            if !connection.connected {
                Button("Connect ChatGPT", action: openAgentSettings)
                    .buttonStyle(SoftButton(compact: true))
                    .accessibilityHint("Opens AI Agent settings")
            }
            Text(aiUnavailable ?? "Review the exact text before sending.")
                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if snapshot != nil, let error {
                Text(error).font(.system(size: 11)).foregroundStyle(Theme.red)
                    .textSelection(.enabled).lineLimit(4)
            }
            if snapshot != nil && !isCurrent && !busy {
                Text(inactiveConflictMessage)
                    .font(.system(size: 11)).foregroundStyle(Theme.amber)
            }
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) }
                if snapshot != nil {
                    Text(savedButUnstaged && !session.hasDraft ? "Result saved. Resolve Conflict retries staging."
                         : deleteResult ? "Removes the file and stages the removal."
                         : "Saves the result and stages this file.")
                        .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
                Button("Close", action: { session.requestClose() })
                    .buttonStyle(SoftButton(minimumHeight: 36)).keyboardShortcut(.cancelAction).disabled(busy)
                Button("Resolve Conflict") {
                    if let snapshot { resolve(snapshot) }
                }
                .buttonStyle(AccentButton(minimumHeight: 36))
                .disabled(snapshot == nil || !isCurrent || busy || model.busy)
                .accessibilityHint(deleteResult ? "Removes the file and stages the removal" : "Saves and stages the result")
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background(Theme.panelRaised.opacity(0.66))
    }

    private var inactiveConflictMessage: String {
        guard let active = model.repo, active.path == repository else {
            return "Switch back to \(repository.lastPathComponent) to resolve this conflict."
        }
        if active.operation?.paths.contains(path) != true {
            return "Git no longer lists this file as unresolved."
        }
        return "This conflict changed. Close and reopen the resolver to review the current Git state."
    }

    private var divider: some View { Rectangle().fill(Theme.border).frame(height: 1) }

    private func useVersion(_ version: Side, from snapshot: ConflictSnapshot) {
        guard let text = sideText(version, from: snapshot) else {
            confirmingRemoval = true
            return
        }
        result = text
        deleteResult = false
        session.hasDraft = true
    }

    private struct Suggestion: Identifiable {
        let id = UUID()
        let snapshot: ConflictSnapshot
        let input: AgentReviewInput
    }

    private enum Side: String, CaseIterable {
        case base = "Base", current = "Current", incoming = "Incoming"
    }

    private func sideText(_ version: Side, from snapshot: ConflictSnapshot) -> String? {
        switch version {
        case .base: snapshot.base
        case .current: snapshot.current
        case .incoming: snapshot.incoming
        }
    }

    private func load() async {
        session.busy = true
        defer { session.busy = false }
        do {
            let loaded = try await git.conflictSnapshot(repository, path: path)
            guard loaded.operation.isSameOperation(as: operation) else {
                throw ConflictResolverError.inactiveWorktree
            }
            let (matches, input) = await Task.detached(priority: .userInitiated) {
                (ConflictLineMatches(base: loaded.base, current: loaded.current, incoming: loaded.incoming),
                 try? loaded.suggestionInput())
            }.value
            try Task.checkCancellation()
            sourceLines = Dictionary(uniqueKeysWithValues: Side.allCases.compactMap { version in
                guard let text = sideText(version, from: loaded) else { return nil }
                let lines = text.components(separatedBy: "\n").enumerated().map { index, line in
                    DiffLine(id: index, text: line, oldNumber: nil, newNumber: index + 1, kind: .context)
                }
                return (version, lines)
            })
            snapshot = loaded
            lineMatches = matches
            suggestionInput = input
            result = loaded.working ?? ""
            session.hasDraft = false
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func resolve(_ snapshot: ConflictSnapshot) {
        guard isCurrent, !busy, !model.busy else { return }
        let text: String? = deleteResult ? nil : result
        session.busy = true
        error = nil
        Task {
            defer { session.busy = false }
            do {
                switch try await model.resolveConflict(in: repository, snapshot: snapshot, text: text) {
                case .resolved:
                    session.close()
                case .savedButUnstaged(let saved, let reason):
                    self.snapshot = saved
                    savedButUnstaged = true
                    session.hasDraft = false
                    suggestionInput = await Task.detached { try? saved.suggestionInput() }.value
                    error = "The result was saved, but Git could not stage it. \(reason)"
                case .savedNeedsReview(let reason):
                    needsReopen = true
                    session.hasDraft = false
                    error = "The result was saved. Review the refreshed worktree and index before retrying. \(reason)"
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
