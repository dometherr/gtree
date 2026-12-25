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
    let remaining: [String]
    let selectFile: (String) -> Void
    let didResolve: (Int) -> Void

    @AppStorage("translucentWindow") private var translucentWindow = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var snapshot: ConflictSnapshot?
    @State private var side: Side = .current
    @State private var sourceLines: [Side: [DiffLine]] = [:]
    @State private var lineMatches = ConflictLineMatches(base: nil, current: nil, incoming: nil)
    @State private var scrollCache = DiffScrollCache()
    @State private var wrapVersions = true
    @State private var versionHeight = 266.0
    @AppStorage("conflictReferenceVisible") private var referenceVisible = true
    @State private var referenceWidth: Double?
    @State private var regions: [NSRange] = []
    @State private var caret = 0
    @State private var jump: ConflictRegionJump?
    @State private var result = ""
    @State private var resultHasMarkers: Bool?
    @State private var deferredMarkerCheck: UUID?
    @State private var deleteResult = false
    @State private var confirmingRemoval = false
    @State private var savedButUnstaged = false
    @State private var needsReopen = false
    @State private var suggestionInput: AgentReviewInput?
    @State private var error: String?
    @State private var suggestion: Suggestion?

    private let toolbarControlHeight: CGFloat = 32

    private var git: GitService { model.git }
    private var busy: Bool { session.busy }
    private var isReadingSnapshot: Bool { snapshot == nil && error == nil }
    private var translucent: Bool { translucentWindow && !reduceTransparency }
    private var isCurrent: Bool {
        guard path == session.path, model.repo?.path == repository, let live = model.repo?.operation else { return false }
        return live.isSameOperation(as: operation) && live.paths.contains(path) && !needsReopen
    }

    private var canResolve: Bool {
        snapshot != nil && isCurrent && !busy && !model.busy && (deleteResult || resultHasMarkers == false)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            divider
            if let snapshot {
                GeometryReader { geometry in
                    let compact = geometry.size.width < 850
                    let layout = compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                    let referenceHeight = min(max(versionHeight, 135), max(135, geometry.size.height - 185))
                    let minimumWidth = 295.0
                    let maximumWidth = max(minimumWidth, geometry.size.width - 420)
                    let defaultWidth = (geometry.size.width - 10) * 0.40
                    let width = min(max(referenceWidth ?? defaultWidth, minimumWidth), maximumWidth)
                    layout {
                        if referenceVisible {
                            versions(snapshot)
                                .frame(width: compact ? nil : width, height: compact ? referenceHeight : nil)
                            if compact {
                                PaneDivider(width: $versionHeight, renderedWidth: referenceHeight, direction: -1,
                                            minimum: 135, maximum: max(135, geometry.size.height - 185), defaultWidth: 266,
                                            axis: .vertical, accessibilityName: "Resize reference and result")
                            } else {
                                PaneDivider(width: Binding(get: { width }, set: { referenceWidth = $0 }),
                                            renderedWidth: width, direction: 1, minimum: minimumWidth,
                                            maximum: maximumWidth, defaultWidth: defaultWidth,
                                            accessibilityName: "Resize reference and result")
                            }
                        }
                        resolutionEditor(snapshot).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxHeight: .infinity)
            } else {
                if isReadingSnapshot {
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
        .ignoresSafeArea(.container, edges: .top)
        .background { WorkspaceBackdrop(translucent: translucent, opaqueFill: Theme.panel, translucentTitlebar: nil) }
        .environment(\.translucentWorkspace, translucent)
        .preferredColorScheme(.dark)
        .task { await load() }
        .task(id: deferredMarkerCheck) { [deferredMarkerCheck] in
            await checkLargeResult(deferredMarkerCheck)
        }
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
                updateDraft(suggested, markerSize: suggestion.snapshot.markerSize)
                deleteResult = false
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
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
                .layoutPriority(1)
                WindowDragRegion()
                    .frame(minWidth: 54, maxWidth: .infinity)
                    .frame(height: 44)
                    .accessibilityHidden(true)
                operationContext(operation)
                    .layoutPriority(1)
            }
            resolverControls
            if operation.kind == .rebase {
                Text("Current shows the history you are rebasing onto. Incoming shows the commit being replayed.")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .background(Theme.panelRaised.opacity(0.66))
    }

    private func operationContext(_ operation: GitOperationState) -> some View {
        let summary = operationSummary(operation)
        return VStack(alignment: .trailing, spacing: 5) {
            Text("\(operation.kind.rawValue) in progress")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.amber)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Theme.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                .fixedSize()
            if !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary)
                    .lineLimit(2).multilineTextAlignment(.trailing)
                    .truncationMode(.middle).help(summary)
            }
        }
        .frame(maxWidth: 300, alignment: .trailing)
    }

    private func operationSummary(_ operation: GitOperationState) -> String {
        var parts = [operation.originalBranch].filter { !$0.isEmpty }
        if let step = operation.step, let total = operation.total {
            parts.append("Commit \(step) of \(total)")
        }
        if let incoming = operation.incoming { parts.append("Incoming \(incoming.prefix(8))") }
        return parts.joined(separator: " · ")
    }

    private func fileNavigation(compact: Bool) -> some View {
        let index = remaining.firstIndex(of: path)
        let canNavigate = !busy && !isReadingSnapshot
        let position = index.map { "File \($0 + 1) of \(remaining.count)" } ?? "\(remaining.count) unresolved"
        let shortPosition = index.map { "\($0 + 1)/\(remaining.count)" } ?? "\(remaining.count)"
        return HStack(spacing: 6) {
            Button {
                referenceVisible.toggle()
            } label: {
                Label(referenceVisible ? "Hide Reference" : "Show Reference", systemImage: "sidebar.left")
            }
            .buttonStyle(SoftButton(compact: true, minimumHeight: toolbarControlHeight))
            .fixedSize()
            ReviewChooser(label: (path as NSString).lastPathComponent,
                          symbol: "doc.text", options: remaining, selection: index == nil ? nil : path,
                          action: selectFile, searchText: { $0 }, searchPlaceholder: "Search conflicted files",
                          minimumHeight: toolbarControlHeight) { file in
                Text(verbatim: file).font(.system(size: 12)).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: compact ? 132 : nil, alignment: .leading)
            .accessibilityLabel("Conflicted files")
            .accessibilityValue(Text(verbatim: path))
            .disabled(remaining.isEmpty || !canNavigate)
            GlyphButton(symbol: "chevron.left", label: "Previous Conflicted File", size: toolbarControlHeight) {
                if let index, index > 0 { selectFile(remaining[index - 1]) }
            }.disabled(!canNavigate || index == nil || index == 0)
            GlyphButton(symbol: "chevron.right", label: "Next Conflicted File", size: toolbarControlHeight) {
                if let index {
                    if index + 1 < remaining.count { selectFile(remaining[index + 1]) }
                } else if let first = remaining.first { selectFile(first) }
            }.disabled(!canNavigate || remaining.isEmpty || index == remaining.count - 1)
            Text(compact ? shortPosition : position)
                .font(.caption).foregroundStyle(Theme.secondary)
                .fixedSize()
                .accessibilityLabel(position)
        }
    }

    private func versions(_ snapshot: ConflictSnapshot) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                ReviewTabs(options: Side.allCases, selection: $side, title: { $0.rawValue })
                Spacer(minLength: 0)
                GlyphButton(symbol: wrapVersions ? "text.alignleft" : "arrow.left.and.right",
                            label: wrapVersions ? "Turn off reference line wrapping" : "Turn on reference line wrapping") {
                    wrapVersions.toggle()
                }
            }.padding(.horizontal, 4)
            versionPane(side, snapshot: snapshot)
        }
    }

    private var activeRegion: Int? {
        regions.firstIndex { NSLocationInRange(caret, $0) }
    }

    private var regionNavigation: some View {
        let previous = regions.lastIndex { NSMaxRange($0) <= caret }
        let next = regions.firstIndex { $0.location > caret }
        return HStack(spacing: 2) {
            Text(activeRegion.map { "Conflict \($0 + 1) of \(regions.count)" }
                 ?? (regions.isEmpty ? markerStatus : "\(regions.count) conflict regions"))
                .font(.caption).foregroundStyle(Theme.secondary)
            GlyphButton(symbol: "chevron.up", label: "Previous Conflict") {
                if let previous { jump = ConflictRegionJump(location: regions[previous].location) }
            }.disabled(previous == nil || deleteResult || busy)
            GlyphButton(symbol: "chevron.down", label: "Next Conflict") {
                if let next { jump = ConflictRegionJump(location: regions[next].location) }
            }.disabled(next == nil || deleteResult || busy)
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
                Spacer(minLength: 4)
                regionNavigation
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
                    updateDraft($0, markerSize: snapshot.markerSize)
                }), path: path, matches: lineMatches, editable: !busy && !deleteResult && isCurrent,
                    markerSize: snapshot.markerSize, jump: jump, regionUpdate: { regions = $0 },
                    caretUpdate: { caret = $0 })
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

    private var suggestionGuidance: String? {
        if !connection.connected { return "Connect ChatGPT to preview an AI suggestion." }
        if isReadingSnapshot || busy { return nil }
        if !isCurrent { return "The selected conflict must still be active." }
        if snapshot == nil { return "The conflict preview is unavailable." }
        if suggestionInput == nil { return "This conflict does not have eligible text for AI review." }
        return nil
    }

    private var canSuggest: Bool {
        !isReadingSnapshot && !busy && suggestionGuidance == nil
    }

    private var suggestionHint: String {
        if let suggestionGuidance { return suggestionGuidance }
        if isReadingSnapshot { return "The conflict preview is being prepared" }
        return canSuggest ? "Previews the exact text before sending" : "Wait for the resolver to finish"
    }

    private var resolverControls: some View {
        ViewThatFits(in: .horizontal) {
            resolverControls(compact: false)
            resolverControls(compact: true)
        }
    }

    private func resolverControls(compact: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 8) {
                fileNavigation(compact: compact)
                Spacer(minLength: 4)
                if !compact && !connection.connected { connectButton }
                suggestionButton(compact: compact)
            }
            HStack(spacing: 8) {
                if compact && !connection.connected { connectButton }
                Text(suggestionGuidance ?? "Preview the exact text before sending.")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var connectButton: some View {
        Button("Connect ChatGPT", action: openAgentSettings)
            .buttonStyle(SoftButton(compact: true, minimumHeight: toolbarControlHeight))
            .accessibilityHint("Opens AI Agent settings")
            .fixedSize()
    }

    private func suggestionButton(compact: Bool) -> some View {
        Button {
            if canSuggest, let snapshot, let suggestionInput {
                suggestion = Suggestion(snapshot: snapshot, input: suggestionInput)
            }
        } label: {
            Label(compact ? "Suggest with AI" : "Suggest Resolution with AI", systemImage: "sparkles")
        }
        .buttonStyle(SoftButton(active: canSuggest, minimumHeight: toolbarControlHeight))
        .disabled(!canSuggest)
        .accessibilityLabel("Suggest Resolution with AI")
        .accessibilityHint(suggestionHint)
        .fixedSize()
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
                    Text(resolutionHint)
                        .font(.system(size: 11))
                        .foregroundStyle(!deleteResult && resultHasMarkers == true ? Theme.amber : Theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button("Close", action: { session.requestClose() })
                    .buttonStyle(SoftButton(minimumHeight: 36)).keyboardShortcut(.cancelAction).disabled(busy)
                Button("Resolve Conflict") {
                    if let snapshot { resolve(snapshot) }
                }
                .buttonStyle(AccentButton(minimumHeight: 36))
                .disabled(!canResolve)
                .accessibilityHint(resolutionHint)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background(Theme.panelRaised.opacity(0.66))
    }

    private var markerStatus: String {
        switch resultHasMarkers {
        case true?: return "Conflict markers remain"
        case false?: return "No conflict markers"
        case nil: return "Checking for markers…"
        }
    }

    private var resolutionHint: String {
        if savedButUnstaged && !session.hasDraft && (deleteResult || resultHasMarkers == false) {
            return "Result saved. Resolve Conflict retries staging."
        }
        if deleteResult { return "Removes the file and stages the removal." }
        if resultHasMarkers == nil { return "Checking the result for conflict markers…" }
        if resultHasMarkers == true { return "Remove the remaining conflict markers to resolve this file." }
        return "Saves the result and stages this file."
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
        updateDraft(text, markerSize: snapshot.markerSize)
        deleteResult = false
    }

    private func updateDraft(_ text: String, markerSize: Int) {
        updateResult(text, markerSize: markerSize)
        regions = []
        session.hasDraft = true
    }

    private func updateResult(_ text: String, markerSize: Int) {
        result = text
        // Small edits update the button immediately. Debounce large previews
        // without letting the previous result's eligibility authorize a new one.
        if text.utf8.count <= 64_000 {
            deferredMarkerCheck = nil
            resultHasMarkers = ConflictMarkers.contains(in: text, markerSize: markerSize)
        } else {
            resultHasMarkers = nil
            deferredMarkerCheck = UUID()
        }
    }

    private func checkLargeResult(_ request: UUID?) async {
        guard let request, request == deferredMarkerCheck, let markerSize = snapshot?.markerSize else { return }
        let text = result
        do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
        guard request == deferredMarkerCheck else { return }
        let hasMarkers = await Task.detached(priority: .userInitiated) {
            ConflictMarkers.contains(in: text, markerSize: markerSize)
        }.value
        if !Task.isCancelled && request == deferredMarkerCheck { resultHasMarkers = hasMarkers }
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
            updateResult(loaded.working ?? "", markerSize: loaded.markerSize)
            regions = ConflictRegions.ranges(in: result, markerSize: loaded.markerSize)
            session.hasDraft = false
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func resolve(_ snapshot: ConflictSnapshot) {
        guard canResolve else { return }
        let text: String? = deleteResult ? nil : result
        let index = remaining.firstIndex(of: path) ?? 0
        session.busy = true
        error = nil
        Task {
            defer { session.busy = false }
            do {
                switch try await model.resolveConflict(in: repository, snapshot: snapshot, text: text) {
                case .resolved:
                    didResolve(index)
                case .savedButUnstaged(let saved, let reason):
                    self.snapshot = saved
                    if saved.markerSize != snapshot.markerSize {
                        updateResult(result, markerSize: saved.markerSize)
                    }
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
