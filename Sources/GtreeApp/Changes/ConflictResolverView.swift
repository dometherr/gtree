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
    @State private var snapshot: ConflictSnapshot?
    @State private var side: Side = .current
    @State private var sourceLines: [Side: [DiffLine]] = [:]
    @State private var scrollCache = DiffScrollCache()
    @State private var wrapVersions = true
    @State private var result = ""
    @State private var deleteResult = false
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
                    let comparisonMinimum = min(220, max(150, geometry.size.height * 0.34))
                    VSplitView {
                        versions(snapshot).frame(minHeight: comparisonMinimum, idealHeight: comparisonMinimum + 28)
                        resolutionEditor.frame(minHeight: 230, idealHeight: 390, maxHeight: .infinity)
                            .layoutPriority(1)
                    }
                }
                .padding(10)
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
        .frame(minWidth: 600, idealWidth: 1160, maxWidth: .infinity,
               minHeight: 540, idealHeight: 750, maxHeight: .infinity)
        .background(Theme.panel)
        .background(ResizableSheet(minimum: NSSize(width: 600, height: 540),
                                   initial: NSSize(width: 1160, height: 750)))
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(busy)
        .task { await load() }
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
                    HStack(spacing: 8) {
                        ForEach(Side.allCases, id: \.self) { version in versionPane(version, snapshot: snapshot) }
                    }
                } else {
                    versionPane(side, snapshot: snapshot)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func versionPane(_ version: Side, snapshot: ConflictSnapshot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Text(version.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer(minLength: 2)
                Button("Use \(version.rawValue)") { useVersion(version, from: snapshot) }
                    .buttonStyle(SoftButton(compact: true)).disabled(busy)
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Theme.panelRaised)
            divider
            if let lines = sourceLines[version] {
                NativeDiffEditor(lines: lines, source: true, wrap: wrapVersions, scrollKey: version.rawValue,
                                 scrollCache: scrollCache, syntax: SourceSyntax(path: path),
                                 accessibilityName: "\(version.rawValue) file contents", selection: .constant([]))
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

    private var resolutionEditor: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil").foregroundStyle(Theme.accent)
                Text("Result").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Toggle("Delete file in the result", isOn: $deleteResult).toggleStyle(.checkbox)
                    .font(.system(size: 11)).disabled(busy)
                    .onChange(of: deleteResult) { _, _ in readyToStage = false }
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(Theme.panelRaised)
            divider
            if deleteResult {
                Label("This resolution removes the file.", systemImage: "doc.badge.minus")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TextEditor(text: $result)
                    .font(.system(size: 12, design: .monospaced)).lineSpacing(5)
                    .foregroundStyle(Theme.text).scrollContentBackground(.hidden)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Resolved file text").disabled(busy)
                    .onChange(of: result) { _, _ in readyToStage = false }
            }
        }
        .documentSurface()
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.accent.opacity(0.30)).allowsHitTesting(false) }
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
                    }.buttonStyle(SoftButton(compact: true)).disabled(busy)
                }
                if busy { ProgressView().controlSize(.small) }
                if readyToStage {
                    Label("Saved to working file", systemImage: "checkmark.circle")
                        .font(.system(size: 11)).foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 0)
                Button("Close") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction).disabled(busy)
                if let snapshot {
                    Button("Save Result") { save(snapshot) }.buttonStyle(SoftButton()).disabled(busy || readyToStage)
                    Button("Stage Resolution") { stage(snapshot) }
                        .buttonStyle(AccentButton()).disabled(busy || !readyToStage)
                }
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background(Theme.panelRaised.opacity(0.66))
    }

    private var divider: some View { Rectangle().fill(Theme.border).frame(height: 1) }

    private func useVersion(_ version: Side, from snapshot: ConflictSnapshot) {
        let text = sideText(version, from: snapshot)
        result = text ?? ""
        deleteResult = text == nil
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
            try Task.checkCancellation()
            sourceLines = Dictionary(uniqueKeysWithValues: Side.allCases.compactMap { version in
                guard let text = sideText(version, from: loaded) else { return nil }
                let lines = text.components(separatedBy: "\n").enumerated().map { index, line in
                    DiffLine(id: index, text: line, oldNumber: nil, newNumber: index + 1, kind: .context)
                }
                return (version, lines)
            })
            snapshot = loaded
            result = loaded.working ?? ""
            deleteResult = loaded.working == nil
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
