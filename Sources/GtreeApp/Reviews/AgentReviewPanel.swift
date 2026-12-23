import GtreeCore
import SwiftUI

struct AgentReviewPanel: View {
    @ObservedObject var model: HostedReviewModel
    @ObservedObject var agent: PrivateAgentReview
    var selectedLineIDs: Set<Int> = []
    var selectionRequest: UUID? = nil
    var selectedAnchor: HostedLineAnchor? = nil
    var onNavigateFinding: (PrivateFinding) -> Void
    @State private var expandedFindings: Set<UUID> = []
    @State private var scope = AgentScope.changedFiles
    @AppStorage("agentReviewModel") private var selectedModelID = ""
    @State private var preparing = false
    @State private var localError: String?
    @State private var pending: Pending?
    @State private var confirmPublication = false

    private struct Pending {
        let context: AgentReviewContext
        let purpose: AgentReviewPurpose
        let question: String
        let key: String
        let scope: AgentScope
        let fileID: String?
        let lineIDs: Set<Int>
        let anchor: HostedLineAnchor?
        let reviewModel: AgentReviewModel
    }

    private var contextKey: String { model.privateReviewKey }
    private var canReview: Bool { model.canRunAIReview && !contextKey.isEmpty && agent.key == contextKey }
    private var conversation: [AgentReviewMessage] {
        if scope == .selectedLines, let selectedAnchor { return agent.lineConversations[selectedAnchor] ?? [] }
        return agent.messages
    }
    private var selected: [PrivateFinding] { agent.findings.filter { $0.selected && $0.publication == .privateDraft } }

    private var reviewModel: AgentReviewModel? {
        agent.models.first { $0.model == selectedModelID }
            ?? agent.models.first { $0.isDefault }
            ?? agent.models.first
    }

    private var modelSelector: some View {
        HStack(spacing: 8) {
            SectionTitle(text: "Model")
            Spacer()
            if agent.loadingModels { ProgressView().controlSize(.small) }
            else if let reviewModel {
                ReviewChooser(label: reviewModel.displayName, symbol: "cpu", options: agent.models, selection: reviewModel, action: { selectedModelID = $0.model }) { option in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(option.displayName).font(.system(size: 12)).foregroundStyle(Theme.text)
                        if let effort = option.defaultReasoningEffort {
                            Text("\(effort.capitalized) reasoning\(option.isDefault ? " · Default" : "")").font(.system(size: 10)).foregroundStyle(Theme.muted)
                        }
                    }
                }.accessibilityLabel("Review model: \(reviewModel.displayName)").disabled(agent.running || preparing)
            } else {
                Button("Load models", action: agent.loadModels).buttonStyle(SoftButton(compact: true)).disabled(!agent.connected)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Image(systemName: "sparkle.magnifyingglass").foregroundStyle(Theme.accent)
                Text("ChatGPT").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                if model.request?.state == .open {
                    if agent.connected { Label("Connected", systemImage: "circle.fill").font(.system(size: 9)).foregroundStyle(Theme.accent) }
                    else { Button("Connect", action: agent.connect).buttonStyle(SoftButton(compact: true)).disabled(agent.running) }
                    SetupSettingsButton(section: .agent) { Image(systemName: "gearshape").font(.system(size: 12)) }.buttonStyle(SoftButton(compact: true)).help("Configure ChatGPT")
                }
            }
            Text(model.request?.state == .open ? "Private review · Uses your local Codex sign-in" : "Private review history").font(.system(size: 10)).foregroundStyle(Theme.muted)
            if agent.running || preparing {
                HStack { ProgressView().controlSize(.small); Text(preparing ? "Preparing review scope…" : "Waiting for ChatGPT…").font(.system(size: 11)); Spacer(); if agent.running { Button("Cancel", action: agent.cancel).buttonStyle(SoftButton(compact: true)) } }
                    .foregroundStyle(Theme.secondary)
            }
            if model.request?.state == .open {
                HStack(spacing: 8) {
                    SectionTitle(text: "Scope")
                    Spacer()
                    ReviewChooser(label: scope.rawValue, symbol: "scope", options: AgentScope.allCases.filter { $0 != .selectedLines || !selectedLineIDs.isEmpty }, selection: scope, action: { scope = $0 }) { option in
                        Text(option.rawValue).font(.system(size: 12)).foregroundStyle(Theme.text)
                    }.accessibilityLabel("Review scope").disabled(agent.running || preparing)
                }
                modelSelector
                if let error = agent.modelCatalogError, agent.models.isEmpty { Text(error).font(.system(size: 11)).foregroundStyle(Theme.red) }
                Button { prepare(.review) } label: { Label("Run automated review", systemImage: "sparkles").frame(maxWidth: .infinity) }
                    .buttonStyle(AccentButton()).disabled(!canReview || !agent.connected || reviewModel == nil || agent.running || preparing)
            } else {
                Text("Automated reviews are available for open requests.").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            if let localError { Text(localError).font(.system(size: 11)).foregroundStyle(Theme.red) }
            if let notice = agent.notice { Text(notice).font(.system(size: 11)).foregroundStyle(agent.failed ? Theme.red : Theme.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if !agent.summary.isEmpty {
                        SectionTitle(text: "Summary")
                        Text(agent.summary).font(.system(size: 12)).foregroundStyle(Theme.text).textSelection(.enabled)
                    }
                    if !agent.findings.isEmpty {
                        HStack { SectionTitle(text: "Private findings"); Spacer(); CountBadge(value: agent.findings.count) }
                        ForEach($agent.findings) { $item in findingCard($item) }
                    }
                    if !conversation.isEmpty {
                        SectionTitle(text: "Conversation")
                        ForEach(Array(conversation.enumerated()), id: \.offset) { _, message in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(message.role == "user" ? "You" : "ChatGPT").font(.system(size: 10, weight: .medium)).foregroundStyle(message.role == "user" ? Theme.secondary : Theme.accent)
                                Text(message.text).font(.system(size: 12)).foregroundStyle(Theme.text).textSelection(.enabled)
                            }.padding(9).frame(maxWidth: .infinity, alignment: .leading).background(Theme.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                    if agent.findings.isEmpty && agent.summary.isEmpty && conversation.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "sparkle.magnifyingglass").font(.system(size: 26, weight: .light)).foregroundStyle(Theme.accent.opacity(0.7))
                            Text(model.request?.state == .open ? "Review the selected changes or ask a question." : "No private review history for this request.").font(.system(size: 12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity).padding(20)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.compactScrollbars()
            if model.request?.state == .open && !selected.isEmpty {
                Button(model.sample ? "Add \(selected.count) selected to sample" : "Publish \(selected.count) selected findings") { confirmPublication = true }
                    .buttonStyle(AccentButton()).disabled(model.writing || model.loading || agent.running || model.request?.state != .open)
            }
            AgentQuestionComposer(draft: agent.questionDraft, open: model.request?.state == .open,
                                  canReview: canReview, canSend: canReview && agent.connected && reviewModel != nil && !agent.running && !preparing,
                                  running: agent.running, clear: agent.clear, send: { prepare(.question) })
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).tint(Theme.accent)
        .task(id: agent.connected) { if agent.connected { agent.loadModels() } }
        .onChange(of: selectedLineIDs) { _, ids in if ids.isEmpty && scope == .selectedLines { scope = .currentFile } }
        .onChange(of: selectionRequest, initial: true) { _, request in if request != nil && !selectedLineIDs.isEmpty { scope = .selectedLines } }
        .onChange(of: canReview) { _, allowed in if !allowed { pending = nil; confirmPublication = false } }
        .confirmationDialog("Send review context to ChatGPT?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            if let pending {
                Button("Send to ChatGPT") {
                    self.pending = nil
                    send(pending)
                }
            }
        } message: {
            if let pending {
                let description = pending.scope == .selectedLines ? "Selected lines from \(pending.context.files.first?.path ?? "the selected file")" : "\(pending.context.files.count) selected text files"
                Text("Use \(pending.reviewModel.displayName)\(pending.reviewModel.defaultReasoningEffort.map { " (\($0) reasoning)" } ?? ""). Send \(description) and omit \(pending.context.omittedFileCount) unavailable, sensitive or oversized files. Follow-up questions include previous conversation for the same review scope. Responses remain in your private review session.")
            }
        }
        .confirmationDialog("Publish selected review comments?", isPresented: $confirmPublication, titleVisibility: .visible) {
            Button(model.sample ? "Add selected comments" : "Publish selected comments") { model.publishSelectedFindings(selected, expectedKey: contextKey) }
        } message: { Text(model.sample ? "Add the selected findings to the local Canopy simulation." : "Publish \(selected.count) comments on the reviewed revision as @\(model.account?.username ?? "").") }
    }

    private func findingCard(_ binding: Binding<PrivateFinding>) -> some View {
        let item = binding.wrappedValue
        let valid = model.reviewAnchor(for: item.finding) != nil
        let expanded = expandedFindings.contains(item.id)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(item.finding.severity.uppercased()).font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(["high", "critical"].contains(item.finding.severity) ? Theme.red : Theme.amber)
                Spacer()
                GlyphButton(symbol: expanded ? "chevron.up" : "chevron.down", label: expanded ? "Collapse finding" : "Expand finding") {
                    if expanded { expandedFindings.remove(item.id) } else { expandedFindings.insert(item.id) }
                }.frame(width: 24, height: 24)
                if valid && item.publication == .privateDraft && canReview {
                    Button { binding.selected.wrappedValue.toggle() } label: {
                        Image(systemName: item.selected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 15)).foregroundStyle(item.selected ? Theme.accent : Theme.muted).frame(width: 26, height: 24)
                    }.buttonStyle(InteractiveStyle()).accessibilityLabel("Select finding").accessibilityAddTraits(item.selected ? .isSelected : [])
                }
                else if item.publication == .published { Label(model.sample ? "Added" : "Published", systemImage: "checkmark").font(.system(size: 10)).foregroundStyle(Theme.accent) }
                else if item.publication == .uncertain { Text("Check discussion").font(.system(size: 9)).foregroundStyle(Theme.amber) }
            }
            Text("\(item.finding.path):\(item.finding.line)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(2)
            if expanded && valid && item.publication == .privateDraft && canReview {
                TextEditor(text: binding.message).font(.system(size: 12)).scrollContentBackground(.hidden).compactScrollbars().frame(minHeight: 80, maxHeight: 160)
                    .accessibilityLabel("Edit finding")
            } else {
                Text(item.message).font(.system(size: 12)).foregroundStyle(Theme.text)
                    .lineLimit(expanded ? nil : 2).textSelection(.enabled)
            }
            if valid {
                Button { expandedFindings.insert(item.id); onNavigateFinding(item) } label: {
                    Label("View in diff", systemImage: "arrow.up.right.square")
                }.buttonStyle(SoftButton(compact: true))
            } else {
                Text("No matching diff line · Private only").font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
        }.padding(9).frame(maxWidth: .infinity, alignment: .leading).background(Theme.canvas.opacity(0.62), in: RoundedRectangle(cornerRadius: 9))
    }

    private func selectionMatches(scope: AgentScope, fileID: String?, lineIDs: Set<Int>, anchor: HostedLineAnchor?) -> Bool {
        guard scope == .currentFile || scope == .selectedLines else { return true }
        return model.selectedFile?.id == fileID && (scope != .selectedLines || (selectedLineIDs == lineIDs && selectedAnchor == anchor))
    }

    private func send(_ pending: Pending) {
        guard canReview, pending.key == contextKey, pending.reviewModel == reviewModel,
              selectionMatches(scope: pending.scope, fileID: pending.fileID, lineIDs: pending.lineIDs, anchor: pending.anchor) else {
            localError = "The selection changed. Prepare the review again."
            return
        }
        preparing = true
        Task {
            defer { preparing = false }
            do {
                try await model.validateAIReview(expectedKey: pending.key)
                guard canReview, pending.key == contextKey, pending.reviewModel == reviewModel,
                      selectionMatches(scope: pending.scope, fileID: pending.fileID, lineIDs: pending.lineIDs, anchor: pending.anchor) else { return }
                agent.run(context: pending.context, purpose: pending.purpose, question: pending.question, model: pending.reviewModel, lineAnchor: pending.anchor)
            } catch {
                localError = "The request could not be verified as open at the reviewed revision. Refresh and try again."
            }
        }
    }

    private func prepare(_ purpose: AgentReviewPurpose) {
        guard canReview, !preparing, !agent.running, let reviewModel else { return }
        let key = contextKey, question = agent.question, selectedScope = scope, lineIDs = selectedLineIDs, fileID = model.selectedFile?.id
        let anchor = selectedScope == .selectedLines ? selectedAnchor : nil
        preparing = true; localError = nil
        Task {
            defer { preparing = false }
            do {
                guard selectionMatches(scope: selectedScope, fileID: fileID, lineIDs: lineIDs, anchor: anchor) else { return }
                let context = try await model.reviewContext(scope: selectedScope, selectedLineIDs: lineIDs)
                guard canReview, contextKey == key, agent.key == key, selectionMatches(scope: selectedScope, fileID: fileID, lineIDs: lineIDs, anchor: anchor) else { return }
                pending = Pending(context: context, purpose: purpose, question: purpose == .question ? question : "", key: key, scope: selectedScope, fileID: fileID, lineIDs: lineIDs, anchor: anchor, reviewModel: reviewModel)
            } catch { localError = error.localizedDescription }
        }
    }
}

/// Keep composer keystrokes local so existing findings and the diff do not relayout.
private struct AgentQuestionComposer: View {
    @ObservedObject var draft: AgentQuestionDraft
    let open: Bool
    let canReview: Bool
    let canSend: Bool
    let running: Bool
    let clear: () -> Void
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if open {
                TextEditor(text: $draft.text).font(.system(size: 12)).scrollContentBackground(.hidden).compactScrollbars().frame(height: 55)
                    .padding(6).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9)).accessibilityLabel("Ask ChatGPT")
                    .disabled(!canReview)
            }
            HStack {
                Button("Clear private review", action: clear).buttonStyle(SoftButton(compact: true)).disabled(running)
                Spacer()
                if open {
                    Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)) }
                        .buttonStyle(AccentButton()).accessibilityLabel("Ask ChatGPT")
                        .disabled(!canSend || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
