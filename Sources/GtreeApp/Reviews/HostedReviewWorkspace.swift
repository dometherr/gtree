import AppKit
import GtreeCore
import SwiftUI

struct HostedReviewWorkspace: View {
    @ObservedObject var model: HostedReviewModel
    let repository: Repository
    @Binding var inspectorVisible: Bool
    let refreshLocal: (String) -> Void
    @State private var composer = false
    @State private var decisionSheet = false
    @State private var pendingMerge: HostedMergeMethod?
    @State private var compactDiscussion = false
    @State private var showAI = false
    @State private var localAgent = false
    @State private var split = false
    @State private var wrap = true
    @State private var selectedLines: Set<Int> = []
    @State private var lines: [DiffLine] = []
    @State private var pendingAnchor: HostedLineAnchor?
    @State private var reveal: DiffRevealRequest?
    @State private var scrollCache = DiffScrollCache()

    var body: some View {
        Panel {
            GeometryReader { geometry in
                let wide = geometry.size.width >= 1000
                VStack(spacing: 0) {
                    header
                    if let notice = model.notice {
                        Label(notice, systemImage: model.failed ? "exclamationmark.circle" : "checkmark.circle")
                            .font(.system(size: 11)).foregroundStyle(model.failed ? Theme.red : Theme.accent)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 8)
                    }
                    Divider().overlay(Theme.border)
                    if model.connected {
                        HStack(alignment: .top, spacing: 0) {
                            if wide { requestList.frame(width: 210); Divider().overlay(Theme.border.opacity(0.65)) }
                            VStack(spacing: 0) {
                                if !wide { compactRequests }
                                if let request = model.request {
                                    requestHeader(request)
                                    if !wide && inspectorVisible { compactViewToggle }
                                    if !wide && compactDiscussion && inspectorVisible { reviewInspector }
                                    else { filePanel }
                                } else { empty("No review request selected", "Choose a request or create one to get started.", "arrow.triangle.branch") }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                            if wide && inspectorVisible {
                                Divider().overlay(Theme.border.opacity(0.65))
                                reviewInspector.frame(width: 294)
                            }
                        }
                    } else { connectionEmpty }
                }
            }
        }
        .onAppear(perform: model.start)
        .onDisappear(perform: model.cancelRead)
        .onChange(of: model.selectedFile, initial: true) { _, file in
            lines = file?.lines ?? []; selectedLines = []; reveal = nil
            if let anchor = pendingAnchor, file?.path == anchor.path { revealAnchor(anchor); pendingAnchor = nil }
        }
        .sheet(isPresented: $composer) { HostedRequestComposer(model: model, agent: model.agentReview, branch: repository.branch) }
        .sheet(isPresented: $decisionSheet) { HostedDecisionComposer(model: model) }
        .sheet(isPresented: $localAgent) {
            AgentReviewPanel(model: model, agent: model.agentReview, localRevision: repository.headCommit)
                .frame(width: 510, height: 620).background(Theme.panel).preferredColorScheme(.dark)
        }
        .confirmationDialog("Merge \(model.requestName.lowercased())?", isPresented: Binding(get: { pendingMerge != nil }, set: { if !$0 { pendingMerge = nil } }), titleVisibility: .visible) {
            if let method = pendingMerge {
                Button("Confirm \(method.rawValue) merge", role: .destructive) { model.merge(method, refreshLocal: refreshLocal); pendingMerge = nil }
            }
        } message: {
            Text(model.sample ? "Apply the merge to the local Canopy simulation." : "Merge into \(model.request?.targetBranch ?? "the target branch") as @\(model.account?.username ?? ""). The provider will check the reviewed commit and repository rules.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.remote == nil ? "Reviews" : "\(model.requestName)s").font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
                Text(model.sample ? "Canopy · Local simulation" : model.remote?.path ?? "GitHub and GitLab").font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if model.sample {
                Button("Exit sample", action: model.exitSample).buttonStyle(SoftButton(compact: true))
            } else if !model.remotes.isEmpty {
                Menu {
                    ForEach(model.remotes, id: \.self) { remote in Button("\(remote.provider.title) · \(remote.remote)") { model.chooseRemote(remote) } }
                } label: { Text(model.remote?.remote ?? "Remote").lineLimit(1) }.fixedSize().disabled(model.writing)
                Menu {
                    ForEach(model.accounts.filter { $0.provider == model.remote?.provider }) { account in Button("@\(account.username)") { model.chooseAccount(account) } }
                    Divider()
                    SettingsLink { Text("Manage accounts…") }
                } label: { Text(model.account.map { "@\($0.username)" } ?? "Connect").lineLimit(1) }.fixedSize().disabled(model.writing)
            }
            if model.loading || model.writing { ProgressView().controlSize(.small) }
            GlyphButton(symbol: "arrow.clockwise", label: "Refresh reviews", action: model.refreshConnections).disabled(model.writing)
            if model.connected {
                Button { composer = true } label: { Label("New", systemImage: "plus") }.buttonStyle(AccentButton()).disabled(model.writing || model.loading)
            }
        }.padding(13)
    }

    private var connectionEmpty: some View {
        VStack(spacing: 13) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 37, weight: .light)).foregroundStyle(Theme.accent)
                .frame(width: 88, height: 88).background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 24))
            Text("Review changes in Gtree").font(.system(size: 23, weight: .semibold)).foregroundStyle(Theme.text)
            Text(model.remotes.isEmpty ? "Add a GitHub or GitLab remote, or explore a fictional Canopy review." : "Connect an authorized \(model.providerTitle) account to browse requests and review code.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 370)
            HStack(spacing: 10) {
                SettingsLink { Label("Connect account", systemImage: "person.crop.circle.badge.plus") }.buttonStyle(AccentButton())
                Button("Explore sample", action: model.startSample).buttonStyle(SoftButton())
            }.padding(.top, 5)
            Button("Review local repository with AI") { localAgent = true }.buttonStyle(SoftButton()).disabled(repository.headCommit == nil)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statePicker: some View {
        Picker("Request state", selection: Binding<HostedRequestState>(get: { model.state }, set: { model.chooseState($0) })) {
            ForEach(HostedRequestState.allCases, id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().disabled(model.writing)
    }

    private var requestList: some View {
        VStack(alignment: .leading, spacing: 9) {
            statePicker.padding(.horizontal, 9).padding(.top, 12)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(model.requests) { item in
                        Button { model.select(item) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack { Text("#\(item.id)").font(.system(size: 10, design: .monospaced)); Spacer(); Text(item.state.title).font(.system(size: 10)) }
                                    .foregroundStyle(item.state == .open ? Theme.accent : Theme.muted)
                                Text(item.title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text).lineLimit(3)
                                Text(item.author).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                            }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                .background(model.request?.id == item.id ? Theme.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(InteractiveStyle()).disabled(model.writing)
                    }
                    if model.hasMore { Button("Load more", action: model.more).buttonStyle(SoftButton(compact: true)).disabled(model.loading) }
                }.padding(.horizontal, 7)
            }.compactScrollbars()
        }
    }

    private var compactRequests: some View {
        HStack(spacing: 10) {
            statePicker.frame(maxWidth: 240)
            Menu {
                ForEach(model.requests) { item in Button("#\(item.id) \(item.title)") { model.select(item) } }
                if model.hasMore { Button("Load more", action: model.more) }
            } label: { Text(model.request.map { "#\($0.id) \($0.title)" } ?? "Choose request").lineLimit(1) }
                .disabled(model.writing)
            Spacer(minLength: 0)
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func requestHeader(_ request: HostedReviewRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.title).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                    Text("\(request.sourceBranch)  →  \(request.targetBranch)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(1)
                    Text("\(request.state.title) · @\(request.author) · \(request.mergeStatus.replacingOccurrences(of: "_", with: " "))")
                        .font(.system(size: 11)).foregroundStyle(request.state == .open ? Theme.accent : Theme.muted)
                }
                Spacer(minLength: 4)
                if request.state == .open {
                Button { showAI = true; inspectorVisible = true; compactDiscussion = true } label: { Label("AI review", systemImage: "sparkles") }.buttonStyle(SoftButton(active: showAI)).disabled(request.revision == nil)
                Button("Review") { decisionSheet = true }.buttonStyle(SoftButton()).disabled(model.loading || model.writing || request.revision == nil)
                    Menu {
                        ForEach(HostedMergeMethod.allCases.filter { model.capabilities?.mergeMethods.contains($0) == true }, id: \.self) { method in
                            Button(method.rawValue.capitalized) { pendingMerge = method }
                        }
                    } label: { Text("Merge").foregroundStyle(request.mergeable ? Theme.accent : Theme.muted) }.fixedSize()
                        .disabled(model.loading || model.writing || !request.mergeable || request.draft || request.revision == nil)
                }
            }
            if !request.description.isEmpty { Text(request.description).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(3).textSelection(.enabled) }
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compactViewToggle: some View {
        Picker("Review panel", selection: $compactDiscussion) { Text("Changed files").tag(false); Text("Review inspector").tag(true) }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 12).padding(.bottom, 9)
    }

    private var reviewInspector: some View {
        VStack(spacing: 0) {
            Picker("Review inspector", selection: $showAI) { Text("Discussion").tag(false); Text("AI Review").tag(true) }
                .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 12).padding(.top, 11)
            if showAI { AgentReviewPanel(model: model, agent: model.agentReview, localRevision: nil) }
            else { discussionPanel }
        }
    }

    private var filePanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(model.files) { file in Button("\(file.status.capitalized) · \(file.path)") { model.selectedFile = file } }
                } label: { Label(model.selectedFile?.path ?? "Choose changed file", systemImage: "doc.text").lineLimit(1) }
                Text("\(model.files.count) files").font(.system(size: 10)).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Button(split ? "Split" : "Unified") { split.toggle() }.buttonStyle(SoftButton(compact: true)).help("Toggle diff layout")
                GlyphButton(symbol: "text.alignleft", label: "Toggle line wrapping") { wrap.toggle() }.frame(width: 25)
                GlyphButton(symbol: "doc.on.doc", label: "Copy diff") {
                    if let patch = model.selectedFile?.patch { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(patch, forType: .string) }
                }.frame(width: 25).disabled(model.selectedFile?.patch == nil)
            }.padding(9).background(Theme.canvas.opacity(0.5))
            if let file = model.selectedFile, !lines.isEmpty, file.patch != nil {
                HStack {
                    Text(selectedLines.isEmpty ? "Select a line number to comment" : "\(selectedLines.count) selected").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    Spacer()
                    Button("Comment on line") {
                        if let anchor = selectionAnchor(file) { model.anchor = anchor; model.replyingTo = nil; inspectorVisible = true; compactDiscussion = true; showAI = false }
                    }.buttonStyle(SoftButton(compact: true)).disabled(selectionAnchor(file) == nil || model.request?.state != .open || model.writing)
                }.padding(.horizontal, 10).padding(.vertical, 5)
                if split { SplitDiffView(lines: lines, wrap: wrap, selection: $selectedLines) }
                else {
                    NativeDiffEditor(lines: lines, source: false, wrap: wrap, scrollKey: "review|\(model.request?.revision?.head ?? "")|\(file.path)",
                                     scrollCache: scrollCache, reveal: reveal, selection: $selectedLines)
                }
            } else { empty("Diff preview unavailable", "Select a changed file with an available text patch.", "doc.text.magnifyingglass") }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(7)
    }

    private var discussionPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { SectionTitle(text: "Discussion"); Spacer(); CountBadge(value: model.discussions.count) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(model.discussions) { thread in
                        VStack(alignment: .leading, spacing: 8) {
                            if let anchor = thread.anchor {
                                Button { if !thread.outdated { navigateToAnchor(anchor) } } label: {
                                    Text("\(anchor.path):\(anchor.line)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.accent).lineLimit(2)
                                }.buttonStyle(.plain).disabled(thread.outdated)
                            }
                            if thread.outdated { Text("Outdated revision").font(.system(size: 10)).foregroundStyle(Theme.amber) }
                            ForEach(thread.comments) { comment in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("@\(comment.author)\(comment.kind.map { " · \($0)" } ?? "")").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                                    if !comment.body.isEmpty { Text(comment.body).font(.system(size: 12)).foregroundStyle(Theme.text).textSelection(.enabled) }
                                }
                            }
                            HStack {
                                if thread.canReply { Button("Reply") { model.replyingTo = thread; model.anchor = nil }.buttonStyle(SoftButton(compact: true)) }
                                if let resolved = thread.resolved {
                                    Button(resolved ? "Reopen" : "Resolve") { model.resolve(thread, resolved: !resolved) }.buttonStyle(SoftButton(compact: true))
                                }
                            }.disabled(model.request?.state != .open || model.writing || model.loading)
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
                    }
                    if model.discussions.isEmpty { Text("No discussions yet").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(8) }
                }
            }.compactScrollbars()
            if model.request?.state == .open {
                if model.anchor != nil || model.replyingTo != nil {
                    HStack {
                        Text(model.anchor.map { "Line \($0.line) · \($0.path)" } ?? "Replying to discussion").font(.system(size: 10)).foregroundStyle(Theme.accent).lineLimit(1)
                        Spacer(); GlyphButton(symbol: "xmark", label: "Clear comment target") { model.anchor = nil; model.replyingTo = nil }
                    }
                }
                TextEditor(text: $model.comment).font(.system(size: 12)).scrollContentBackground(.hidden)
                    .frame(minHeight: 60, maxHeight: 100).padding(7).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityLabel("Review comment")
                HStack {
                    Text(model.sample ? "Local sample" : "@\(model.account?.username ?? "")").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button(model.sample ? "Add comment" : "Publish comment", action: model.publishComment).buttonStyle(AccentButton())
                        .disabled(model.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.writing || model.loading)
                }
            }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func selectionAnchor(_ file: HostedReviewFile) -> HostedLineAnchor? {
        guard selectedLines.count == 1, let selected = selectedLines.first, let line = lines.first(where: { $0.id == selected }) else { return nil }
        if let new = line.newNumber { return HostedLineAnchor(path: file.path, side: .new, line: new) }
        if let old = line.oldNumber { return HostedLineAnchor(path: file.path, side: .old, line: old) }
        return nil
    }

    private func navigateToAnchor(_ anchor: HostedLineAnchor) {
        guard let file = model.files.first(where: { $0.path == anchor.path }) else { return }
        split = false; compactDiscussion = false
        if model.selectedFile?.id == file.id { revealAnchor(anchor) }
        else { pendingAnchor = anchor; model.selectedFile = file }
    }

    private func revealAnchor(_ anchor: HostedLineAnchor) {
        guard let line = lines.first(where: { anchor.side == .old ? $0.oldNumber == anchor.line : $0.newNumber == anchor.line }) else { return }
        selectedLines = [line.id]
        reveal = DiffRevealRequest(lineID: line.id)
    }

    private func empty(_ title: String, _ description: String, _ icon: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 28, weight: .light)).foregroundStyle(Theme.muted)
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text)
            Text(description).font(.system(size: 12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HostedRequestComposer: View {
    @ObservedObject var model: HostedReviewModel
    @ObservedObject var agent: PrivateAgentReview
    let branch: String
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var target = "main"
    @State private var preparingDraft = false
    @State private var draftContext: AgentReviewContext?
    @State private var draftError: String?
    @State private var generatingDraft = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("New \(model.requestName.lowercased())").font(.system(size: 21, weight: .semibold))
            Text("\(model.remote?.path ?? "") · @\(model.account?.username ?? "")").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            HStack { TextField("Source branch", text: $source); Image(systemName: "arrow.right"); TextField("Target branch", text: $target) }.disabled(agent.running)
            TextField("Title", text: $model.draftTitle).disabled(agent.running)
            TextEditor(text: $model.draftDescription).font(.system(size: 13)).scrollContentBackground(.hidden).frame(height: 145)
                .padding(8).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Description").disabled(agent.running)
            if let revision = model.draftRevision { Label("Verified source \(revision.head.prefix(8)) and target \(revision.base.prefix(8))", systemImage: "checkmark.seal").font(.system(size: 11)).foregroundStyle(Theme.accent) }
            if let notice = model.notice { Text(notice).font(.system(size: 11)).foregroundStyle(model.failed ? Theme.red : Theme.accent) }
            if let draftError { Text(draftError).font(.system(size: 11)).foregroundStyle(Theme.red) }
            if let notice = agent.notice { Text(notice).font(.system(size: 11)).foregroundStyle(agent.failed ? Theme.red : Theme.secondary) }
            if preparingDraft || agent.running {
                HStack { ProgressView().controlSize(.small); Text(preparingDraft ? "Preparing changed files…" : "Generating request draft…").font(.system(size: 11)).foregroundStyle(Theme.secondary) }
            }
            HStack {
                Button("Verify branches") { model.prepareDraft(source: source, target: target) }.buttonStyle(SoftButton()).disabled(model.loading || agent.running || source.isEmpty || target.isEmpty)
                Button { prepareAI() } label: { Label("Generate with ChatGPT", systemImage: "sparkles") }.buttonStyle(SoftButton(active: true))
                    .disabled(model.draftRevision == nil || model.loading || preparingDraft || agent.running)
                Spacer()
                Button("Cancel") { if generatingDraft { agent.cancel() }; dismiss() }.buttonStyle(SoftButton())
                Button("Create") { model.createDraft(); dismiss() }.buttonStyle(AccentButton())
                    .disabled(model.draftRevision == nil || model.draftSource != source || model.draftTarget != target || model.loading || model.writing || agent.running || model.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 530).background(Theme.panel).preferredColorScheme(.dark)
            .onAppear { source = model.sample ? "feature/navigation" : branch; model.invalidateDraft() }
            .onChange(of: source) { _, _ in model.invalidateDraft() }
            .onChange(of: target) { _, _ in model.invalidateDraft() }
            .confirmationDialog("Send branch changes to ChatGPT?", isPresented: Binding(get: { draftContext != nil }, set: { if !$0 { draftContext = nil } }), titleVisibility: .visible) {
                if let context = draftContext, let revision = model.draftRevision {
                    Button("Generate private draft") {
                        generatingDraft = true
                        agent.generateDraft(context: context) { result in
                            generatingDraft = false
                            guard model.draftRevision == revision else { return }
                            model.draftTitle = result.title ?? model.draftTitle
                            model.draftDescription = result.description ?? model.draftDescription
                        }
                        draftContext = nil
                    }
                }
            } message: { if let context = draftContext { Text("Send \(context.files.count) changed text files and omit \(context.omittedFileCount) files. The generated title and description stay editable before creation.") } }
    }

    private func prepareAI() {
        guard !preparingDraft else { return }
        preparingDraft = true; draftError = nil
        let revision = model.draftRevision
        Task {
            defer { preparingDraft = false }
            do { let context = try await model.draftContext(); if revision == model.draftRevision { draftContext = context } }
            catch { draftError = error.localizedDescription }
        }
    }
}

private struct HostedDecisionComposer: View {
    @ObservedObject var model: HostedReviewModel
    @Environment(\.dismiss) private var dismiss
    @State private var decision = HostedReviewDecision.approve
    @State private var bodyText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Submit review").font(.system(size: 21, weight: .semibold))
            Text("\(model.request?.title ?? "") · @\(model.account?.username ?? "")").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Picker("Decision", selection: $decision) {
                Text("Approve").tag(HostedReviewDecision.approve)
                if model.capabilities?.requestChanges == true { Text("Request changes").tag(HostedReviewDecision.requestChanges) }
                Text("Comment").tag(HostedReviewDecision.comment)
            }.pickerStyle(.segmented)
            TextEditor(text: $bodyText).font(.system(size: 13)).scrollContentBackground(.hidden).frame(height: 110)
                .padding(8).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Review summary")
            HStack {
                Spacer(); Button("Cancel") { dismiss() }.buttonStyle(SoftButton())
                Button("Submit review") { model.submitReview(decision, body: bodyText); dismiss() }.buttonStyle(AccentButton())
                    .disabled(decision != .approve && bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 470).background(Theme.panel).preferredColorScheme(.dark)
    }
}
