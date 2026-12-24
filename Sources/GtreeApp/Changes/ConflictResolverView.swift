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
    @State private var result = ""
    @State private var deleteResult = false
    @State private var busy = false
    @State private var readyToStage = false
    @State private var error: String?
    @State private var suggestion: Suggestion?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Resolve Conflict").font(.title2.bold())
            Text(verbatim: path).font(.subheadline.monospaced()).textSelection(.enabled)
            if let snapshot {
                if snapshot.operation.kind == .rebase {
                    Text("Current is the history you are rebasing onto. Incoming is the commit being replayed.")
                        .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Picker("Version", selection: $side) {
                        ForEach(Side.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Button("Use \(side.rawValue)") {
                        let text = sideText(snapshot)
                        result = text ?? ""
                        deleteResult = text == nil
                        readyToStage = false
                    }.buttonStyle(SoftButton())
                }.disabled(busy)
                ScrollView {
                    Text(verbatim: sideText(snapshot) ?? "File absent in this version")
                        .font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 64, idealHeight: 112, maxHeight: 145).compactScrollbars()
                SectionTitle(text: "Result")
                Toggle("Delete file in the result", isOn: $deleteResult).disabled(busy)
                    .onChange(of: deleteResult) { _, _ in readyToStage = false }
                if !deleteResult {
                    TextEditor(text: $result).font(.body.monospaced())
                        .frame(minHeight: 104, idealHeight: 145).accessibilityLabel("Resolved file text")
                        .disabled(busy)
                        .onChange(of: result) { _, _ in readyToStage = false }
                }
                if readyToStage {
                    Text("Result saved. Review it before marking the file resolved.").foregroundStyle(Theme.secondary)
                }
            }
            if let error { Text(error).foregroundStyle(Theme.red).textSelection(.enabled) }
            if busy { ProgressView().controlSize(.small) }
            HStack {
                if let snapshot, connection.connected {
                    Button("Suggest with AI") { prepareSuggestion(snapshot) }
                        .buttonStyle(SoftButton()).disabled(busy)
                }
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction).disabled(busy)
                if let snapshot {
                    Button("Save Result") { save(snapshot) }.buttonStyle(SoftButton()).disabled(busy || readyToStage)
                    Button("Mark Resolved") { stage(snapshot) }.buttonStyle(AccentButton()).disabled(busy || !readyToStage)
                }
            }
        }
        .padding(18).frame(width: 625).background(Theme.panel)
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

    private func sideText(_ snapshot: ConflictSnapshot) -> String? {
        switch side {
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
