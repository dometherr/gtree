import AppKit
import GtreeCore
import SwiftUI

struct ConflictResolverView: View {
    let git: GitService
    let repository: URL
    let path: String
    @ObservedObject var connection: AgentConnectionStatus
    let refresh: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.translucentWorkspace) private var translucent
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
    @State private var busy = false
    @State private var readyToStage = false
    @State private var error: String?
    @State private var suggestion: Suggestion?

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
        .background { WorkspaceBackdrop(translucent: translucent && !reduceTransparency, opaqueFill: Theme.panel) }
        .background(ResizableSheet(minimum: NSSize(width: 620, height: 560),
                                   initial: NSSize(width: 1320, height: 860)))
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(busy)
        .task { await load() }
        .confirmationDialog("Resolve by removing this file?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Use Removal for Result", role: .destructive) {
                deleteResult = true
                readyToStage = false
            }
        } message: {
            Text("Saving this result removes the file from the working tree. Stage Removal then records the deletion as the conflict resolution.")
        }
        .sheet(item: $suggestion) { suggestion in
            ConflictSuggestionView(snapshot: suggestion.snapshot, input: suggestion.input,
                                   repository: repository, git: git, connection: connection) { suggested in
                result = suggested
                deleteResult = false
                readyToStage = false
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
                        readyToStage = false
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
                    readyToStage = false
                }), path: path, matches: lineMatches, editable: !busy && !deleteResult)
                    .opacity(deleteResult ? 0 : 1)
                    .allowsHitTesting(!deleteResult).accessibilityHidden(deleteResult)
                if deleteResult {
                    Label("The saved result will remove this file. Stage Removal records that resolution.",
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

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if snapshot != nil, let error {
                Text(error).font(.system(size: 11)).foregroundStyle(Theme.red)
                    .textSelection(.enabled).lineLimit(3)
            }
            HStack(spacing: 8) {
                if let snapshot, connection.connected {
                    Button { prepareSuggestion(snapshot) } label: {
                        Label("Suggest with AI", systemImage: "sparkles")
                    }.buttonStyle(SoftButton(active: true, minimumHeight: 36)).disabled(busy)
                }
                if busy { ProgressView().controlSize(.small) }
                if readyToStage {
                    Label("Saved to working file", systemImage: "checkmark.circle")
                        .font(.system(size: 11)).foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 0)
                Button("Close") { dismiss() }.buttonStyle(SoftButton(minimumHeight: 36)).keyboardShortcut(.cancelAction).disabled(busy)
                if let snapshot {
                    Button("Save Result") { save(snapshot) }
                        .buttonStyle(SoftButton(minimumHeight: 36)).disabled(busy || readyToStage)
                    Button(deleteResult ? "Stage Removal" : "Stage Resolution") { stage(snapshot) }
                        .buttonStyle(AccentButton(minimumHeight: 36)).disabled(busy || !readyToStage)
                }
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background(Theme.panelRaised.opacity(0.66))
    }

    private var divider: some View { Rectangle().fill(Theme.border).frame(height: 1) }

    private func useVersion(_ version: Side, from snapshot: ConflictSnapshot) {
        guard let text = sideText(version, from: snapshot) else {
            confirmingRemoval = true
            return
        }
        result = text
        deleteResult = false
        readyToStage = false
    }

    private struct Suggestion: Identifiable {
        let id = UUID()
        let snapshot: ConflictSnapshot
        let input: AgentReviewInput
    }

    private func prepareSuggestion(_ snapshot: ConflictSnapshot) {
        do {
            suggestion = Suggestion(snapshot: snapshot, input: try snapshot.suggestionInput())
            error = nil
        } catch { self.error = error.localizedDescription }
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
        busy = true
        defer { busy = false }
        do {
            let loaded = try await git.conflictSnapshot(repository, path: path)
            let matches = await Task.detached(priority: .userInitiated) {
                ConflictLineMatches(base: loaded.base, current: loaded.current, incoming: loaded.incoming)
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
            result = loaded.working ?? ""
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func save(_ snapshot: ConflictSnapshot) {
        let text: String? = deleteResult ? nil : result
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await git.saveConflict(repository, snapshot: snapshot, text: text)
                refresh()
                let saved = try await git.conflictSnapshot(repository, path: path)
                guard saved.working.map({ Data($0.utf8) }) == text.map({ Data($0.utf8) }) else {
                    error = "The working file changed. Close and reopen the resolver."
                    return
                }
                self.snapshot = saved
                readyToStage = true
            } catch { self.error = error.localizedDescription }
        }
    }

    private func stage(_ snapshot: ConflictSnapshot) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await git.stageConflict(repository, snapshot: snapshot)
                refresh()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
