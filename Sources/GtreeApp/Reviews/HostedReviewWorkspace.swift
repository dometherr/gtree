import AppKit
import GtreeCore
import SwiftUI

struct HostedReviewWorkspace: View {
    @ObservedObject var model: HostedReviewModel
    private let agent: PrivateAgentReview
    let repository: Repository
    @Binding var inspectorVisible: Bool
    let refreshLocal: (String) -> Void
    @State private var composer = false
    @State private var showingRequestDetails = false
    @State private var decisionSheet = false
    @State private var pendingApproval: HostedReviewRequest?
    @State private var pendingMerge: HostedMergeMethod?
    @State private var paneSelection = ReviewPaneSelection()
    @State private var inspectorMode = ReviewInspectorMode()
    @State private var split = false
    @State private var wrap = true
    @State private var selectedLines: Set<Int> = []
    @State private var selectedSide: HostedLineAnchor.Side?
    @State private var inlineThreadIDs: Set<InlineReviewItem.ID> = []
    @StateObject private var inlineReplyDrafts = InlineReviewReplyDrafts()
    @State private var selectedLineReview: UUID?
    @State private var lines: [DiffLine] = []
    @State private var parsedFile: HostedReviewFile?
    @State private var lineItems: [InlineReviewItem] = []
    @State private var cachedLineMarkers: LineMarkers = ([:], [:])
    @State private var oldMarkerStyles: [Int: ReviewLineMarker] = [:]
    @State private var newMarkerStyles: [Int: ReviewLineMarker] = [:]
    @State private var unifiedMarkerStyles: [Int: ReviewLineMarker] = [:]
    @State private var pendingLineNavigation: PendingLineNavigation?
    @State private var reveal: DiffRevealRequest?
    @State private var scrollCache = DiffScrollCache()
    @State private var navigationWidth = UserDefaults.standard.object(forKey: "reviewNavigationWidth") as? Double ?? 228.0
    @State private var discussionWidth = UserDefaults.standard.object(forKey: "reviewDiscussionWidthV2") as? Double ?? 370.0
    @State private var focusedDiscussionID: String?
    @AppStorage("reviewNavigationVisible") private var navigationVisible = true
    @State private var requestsExpanded = true
    @State private var filesExpanded = true
    @State private var fileSearch = ""
    @State private var groupFilesByFolder = true
    @State private var collapsedFileFolders: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias ReviewPane = ReviewPaneSelection.Pane

    private var reviewPane: ReviewPane {
        get { paneSelection.pane(for: model.request?.id) }
        nonmutating set { paneSelection.select(newValue, for: model.request?.id) }
    }

    private struct PendingLineNavigation {
        let anchor: HostedLineAnchor
        let id: InlineReviewItem.ID
    }

    init(model: HostedReviewModel, repository: Repository, inspectorVisible: Binding<Bool>, refreshLocal: @escaping (String) -> Void) {
        self.model = model
        self.agent = model.agentReview
        self.repository = repository
        self._inspectorVisible = inspectorVisible
        self.refreshLocal = refreshLocal
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let wide = width >= 870
            let shortLayout = geometry.size.height < 470
            let showNavigation = wide && navigationVisible
            let showInspector = wide && inspectorVisible
            let left = showNavigation ? min(max(180, navigationWidth), width * 0.29) : 0
            let right = showInspector ? min(max(300, discussionWidth), max(300, width - left - 310)) : 0
            let centerWidth = max(0, width - left - right - (showNavigation ? 10 : 0) - (showInspector ? 10 : 0))
            VStack(spacing: 9) {
                Panel { header(wide: wide) }
                if model.connected {
                    HStack(alignment: .top, spacing: 0) {
                        if showNavigation {
                            Panel { navigationPanel }.frame(width: left)
                            PaneDivider(width: $navigationWidth, renderedWidth: left, direction: 1, minimum: 180, maximum: max(180, min(390, width * 0.29)), defaultWidth: 228, onCommit: { UserDefaults.standard.set($0, forKey: "reviewNavigationWidth") })
                        }
                        Panel {
                            VStack(spacing: 0) {
                                if !showNavigation { compactRequests }
                                if let request = model.request {
                                    if !shortLayout { requestHeader(request) }
                                    requestContent(request, compactInspector: !wide && inspectorVisible,
                                                   inlineFileChooser: !showNavigation || !filesExpanded,
                                                   compactActions: centerWidth < 500 || shortLayout,
                                                   shortLayout: shortLayout)
                                } else if model.loading {
                                    ReviewLoadingSkeleton(kind: .preview).padding(14)
                                } else if model.failed && !model.sample && model.remote?.provider == .github {
                                    VStack(spacing: 8) {
                                        empty("GitHub reviews unavailable", "Check whether Gtree Desktop has access to this repository, then refresh.", "lock.shield")
                                        Link("Manage GitHub repository access", destination: GitHubAppRegistration.installationURL)
                                            .buttonStyle(SoftButton()).padding(.bottom, 16)
                                    }
                                } else { empty("No review request selected", "Choose a request or create one to get started.", "arrow.triangle.branch") }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        if showInspector {
                            PaneDivider(width: $discussionWidth, renderedWidth: right, direction: -1, minimum: 300, maximum: max(300, min(540, width - left - 310)), defaultWidth: 370, onCommit: { UserDefaults.standard.set($0, forKey: "reviewDiscussionWidthV2") })
                            Panel { reviewInspector }.frame(width: right)
                        }
                    }
                } else { Panel { connectionEmpty } }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: navigationVisible)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: inspectorVisible)
        }
        .overlay(alignment: .bottomTrailing) {
            if let notice = model.notice {
                WorkspaceNoticeContent(message: notice, failed: model.failed, dismissLabel: "Dismiss review notification") {
                    model.notice = nil
                }
                .background(Theme.canvas.opacity(0.96), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border, lineWidth: 1).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 3)
                .frame(maxWidth: 420, alignment: .trailing)
                .padding(12)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.notice)
        .task(id: model.notice) {
            guard let notice = model.notice, !model.failed else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if model.notice == notice, !model.failed { model.notice = nil }
        }
        .tint(Theme.accent)
        .onAppear(perform: model.start)
        .onDisappear {
            inlineReplyDrafts.discardPendingFocus()
            model.cancelRead()
        }
        .onChange(of: model.request?.id, initial: true) { _, id in
            paneSelection.open(id)
            showingRequestDetails = false
        }
        .onChange(of: model.draftConnectionKey) { _, _ in paneSelection = ReviewPaneSelection() }
        .onChange(of: model.privateReviewKey) { _, _ in
            pendingLineNavigation = nil; inlineThreadIDs = []; selectedLineReview = nil; reveal = nil
            inlineReplyDrafts.clear()
            selectedLines = []; selectedSide = nil; focusedDiscussionID = nil
            updateLineItems(forceMarkers: true)
        }
        .onReceive(agent.$findings) { findings in
            updateLineItems(findings: findings)
        }
        .onReceive(agent.$lineConversations) { conversations in
            if let file = model.selectedFile, let anchor = selectionAnchor(file), let messages = conversations[anchor] {
                let previous = lineItems.first { $0.id == .conversation(anchor) }
                if previous != .conversation(anchor, messages) { inlineThreadIDs.insert(.conversation(anchor)) }
            }
            updateLineItems(conversations: conversations)
        }
        .onReceive(model.$discussions) { discussions in
            updateLineItems(discussions: discussions)
        }
        .task(id: model.selectedFile) {
            inlineReplyDrafts.discardPendingFocus()
            let file = model.selectedFile
            lines = []; parsedFile = nil; selectedLines = []; reveal = nil
            selectedSide = nil; inlineThreadIDs = []; selectedLineReview = nil; focusedDiscussionID = nil
            guard let file else { updateLineItems(forceMarkers: true); return }
            let parser = Task.detached(priority: .userInitiated) { file.lines }
            let parsed = await withTaskCancellationHandler { await parser.value } onCancel: { parser.cancel() }
            guard !Task.isCancelled, model.selectedFile == file else { return }
            lines = parsed
            parsedFile = file
            updateLineItems(forceMarkers: true)
            if let pending = pendingLineNavigation, file.path == pending.anchor.path {
                openLineItem(pending.id, anchor: pending.anchor)
                pendingLineNavigation = nil
            }
        }
        .sheet(isPresented: $composer) { HostedRequestComposer(model: model, agent: model.agentReview, branch: repository.branch) }
        .sheet(isPresented: $decisionSheet) { HostedDecisionComposer(model: model) }
        .sheet(item: $pendingApproval) { request in
            VStack(alignment: .leading, spacing: 14) {
                Text("Approve \(model.requestName.lowercased())?").font(.system(size: 21, weight: .semibold))
                Text(request.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text)
                Text("Approve the reviewed revision as @\(model.account?.username ?? ""). The hosting provider verifies approval permissions.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                HStack {
                    Spacer()
                    Button("Cancel") { pendingApproval = nil }.buttonStyle(SoftButton())
                    Button("Approve") { model.approve(expected: request); pendingApproval = nil }.buttonStyle(AccentButton())
                        .disabled(!model.canApprove || model.request?.revision != request.revision || model.request?.id != request.id)
                }
            }.padding(24).frame(width: 430).background(Theme.panel).preferredColorScheme(.dark).tint(Theme.accent)
        }
        .confirmationDialog("Merge \(model.requestName.lowercased())?", isPresented: Binding(get: { pendingMerge != nil }, set: { if !$0 { pendingMerge = nil } }), titleVisibility: .visible) {
            if let method = pendingMerge {
                Button("Confirm \(method.rawValue) merge", role: .destructive) { model.merge(method, refreshLocal: refreshLocal); pendingMerge = nil }
            }
        } message: {
            Text(model.sample ? "Apply the merge to the local Canopy simulation." : "Merge into \(model.request?.targetBranch ?? "the target branch") as @\(model.account?.username ?? ""). The provider will check the reviewed commit and repository rules.")
        }
    }

    private func header(wide: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.remote == nil ? "Reviews" : "\(model.requestName)s").font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
                Text(model.sample ? "Canopy · Local simulation" : model.remote?.path ?? "GitHub and GitLab").font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if model.connected {
                if wide { GlyphButton(symbol: "sidebar.left", label: navigationVisible ? "Collapse request and file panel" : "Expand request and file panel") { navigationVisible.toggle() } }
                GlyphButton(symbol: "sidebar.right", label: inspectorVisible ? "Collapse review inspector" : "Expand review inspector") { inspectorVisible.toggle() }
            }
            if model.sample {
                Button("Exit sample", action: model.exitSample).buttonStyle(SoftButton(compact: true))
            } else if !model.remotes.isEmpty {
                ReviewChooser(label: model.remote?.remote ?? "Remote", symbol: "network", options: model.remotes, selection: model.remote, action: model.chooseRemote) { remote in
                    Text("\(remote.provider.title) · \(remote.remote)").font(.system(size: 12)).foregroundStyle(Theme.text)
                }.disabled(model.writing)
                let available = model.accounts.filter { $0.provider == model.remote?.provider }
                if available.isEmpty {
                    SetupSettingsButton(section: .hosting, provider: model.remote?.provider) { Label("Connect", systemImage: "person.crop.circle") }.buttonStyle(SoftButton(compact: true))
                } else {
                    ReviewChooser(label: model.account.map { "@\($0.username)" } ?? "Account", symbol: "person.crop.circle", options: available, selection: model.account, action: model.chooseAccount) { account in
                        Text("@\(account.username)").font(.system(size: 12)).foregroundStyle(Theme.text)
                    }.disabled(model.writing)
                    SetupSettingsButton(section: .hosting, provider: model.remote?.provider) { Image(systemName: "gearshape").font(.system(size: 12)) }.buttonStyle(SoftButton(compact: true)).iconAction("Manage hosting accounts")
                }
            }
            if model.loading || model.writing { ProgressView().controlSize(.small) }
            GlyphButton(symbol: "arrow.clockwise", label: "Refresh reviews", action: { model.refreshConnections() }).disabled(model.writing)
            if model.connected {
                Button { composer = true } label: { Label("New", systemImage: "plus") }.buttonStyle(SoftButton(active: true, compact: true)).disabled(model.writing || model.loading)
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
                SetupSettingsButton(section: .hosting, provider: model.remote?.provider) { Label("Connect account", systemImage: "person.crop.circle.badge.plus") }.buttonStyle(AccentButton())
                Button("Explore sample", action: model.startSample).buttonStyle(SoftButton())
            }.padding(.top, 5)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statePicker: some View {
        ReviewTabs(options: HostedRequestState.allCases, selection: Binding(get: { model.state }, set: { model.chooseState($0) })) { $0.title }
            .disabled(model.writing)
    }

    private var navigationPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Requests", count: model.requests.count, expanded: $requestsExpanded)
            if requestsExpanded {
                statePicker.padding(.horizontal, 9)
                requestList.frame(maxHeight: filesExpanded ? min(220, CGFloat(max(1, model.requests.count)) * 92 + (model.hasMore ? 32 : 0)) : .infinity)
            }
            Rectangle().fill(Theme.border.opacity(0.65)).frame(height: 1).padding(.horizontal, 10)
            sectionHeader("Changed files", count: filteredFiles.count, expanded: $filesExpanded)
            if filesExpanded {
                ChangedFileFilter(query: $fileSearch, groupByFolder: $groupFilesByFolder).padding(.horizontal, 9)
                ScrollView {
                    if model.loading && !model.filesReady {
                        ReviewLoadingSkeleton(kind: .files).padding(.horizontal, 9)
                    } else {
                        let discussedPaths = Set(model.discussions.filter { !$0.outdated }.compactMap { $0.anchor?.path })
                        ChangedFileRows(files: filteredFiles, path: \.path,
                                    status: { ChangedFileNavigation.hostedStatus($0.status) },
                                    selectedID: model.selectedFile?.id, groupByFolder: groupFilesByFolder,
                                    query: fileSearch, collapsedFolders: $collapsedFileFolders,
                                    hasDiscussion: { discussedPaths.contains($0.path) }) { file in
                            reviewPane = .diff
                            model.selectedFile = file
                        }
                            .padding(.horizontal, 9)
                    }
                }.compactScrollbars()
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 10).frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var filteredFiles: [HostedReviewFile] {
        ChangedFileNavigation.filtered(model.files, path: \.path, query: fileSearch)
    }

    private func sectionHeader(_ title: String, count: Int, expanded: Binding<Bool>) -> some View {
        Button { expanded.wrappedValue.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
                SectionTitle(text: title)
                Spacer()
                CountBadge(value: count)
            }.padding(.horizontal, 10).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(InteractiveStyle()).accessibilityLabel("\(expanded.wrappedValue ? "Collapse" : "Expand") \(title)")
    }

    private var requestList: some View {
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
                if model.requests.isEmpty {
                    if model.loading && !model.catalogReady { ReviewLoadingSkeleton(kind: .requests) }
                    else { Text("No \(model.state.rawValue) requests").font(.system(size: 11)).foregroundStyle(Theme.muted).padding(10) }
                }
            }.padding(.horizontal, 7)
        }.compactScrollbars()
    }

    private var compactRequests: some View {
        HStack(spacing: 8) {
            statePicker.frame(maxWidth: 220)
            ReviewChooser(label: model.request.map { "#\($0.id) \($0.title)" } ?? "Choose request", symbol: "arrow.triangle.branch", options: model.requests.map(\.id), selection: model.request?.id, action: { id in
                if let request = model.requests.first(where: { $0.id == id }) { model.select(request) }
            }) { id in
                Text(model.requests.first(where: { $0.id == id }).map { "#\($0.id) \($0.title)" } ?? "").font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(2)
            }.disabled(model.writing)
            if model.hasMore { GlyphButton(symbol: "ellipsis", label: "Load more requests", action: model.more).disabled(model.loading) }
            Spacer(minLength: 0)
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func requestHeader(_ request: HostedReviewRequest) -> some View {
        let title = VStack(alignment: .leading, spacing: 4) {
            Text(request.title).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
            Text("\(request.sourceBranch)  →  \(request.targetBranch)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(1)
            HStack(spacing: 5) {
                Text("\(request.state.title) · @\(request.author)")
                    .foregroundStyle(request.state == .open ? Theme.accent : Theme.muted)
                if request.state == .open {
                    if model.remote?.provider == .github, ["unknown", "pending"].contains(request.mergeStatus) {
                        Text("· Mergeability pending").foregroundStyle(Theme.secondary)
                            .help("GitHub is still determining whether this pull request can merge. Refresh to check again.")
                    } else if !request.mergeStatus.isEmpty {
                        Text("· " + request.mergeStatus.replacingOccurrences(of: "_", with: " "))
                            .foregroundStyle(Theme.secondary)
                    }
                }
            }.font(.system(size: 11))
        }
        let githubURL = model.sample ? nil : model.remote?.githubPullRequestURL(request)
        return Group {
            if request.state == .open || githubURL != nil {
                ReviewRequestHeaderLayout {
                    title
                    ReviewActionLayout {
                        if request.state == .open { requestActions(request) }
                        if let githubURL {
                            Link(destination: githubURL) {
                                Label("Open on GitHub", systemImage: "arrow.up.right")
                            }.buttonStyle(AccentButton())
                        }
                    }
                }
            } else {
                title
            }
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func requestActions(_ request: HostedReviewRequest) -> some View {
        let ai = ReviewInspectorAIButton(mode: inspectorMode) {
            showingRequestDetails = false
            inspectorVisible = true; reviewPane = .inspector
        }.disabled(!model.canRunAIReview)
        let approve = Button { showingRequestDetails = false; pendingApproval = request } label: {
            Label("Approve", systemImage: "checkmark.circle")
        }.buttonStyle(SoftButton()).disabled(!model.canApprove)
            .help(model.canApprove ? "Approve the reviewed revision" : "Approval is unavailable for the current account or request")
        let review = Button("Review") { showingRequestDetails = false; decisionSheet = true }.buttonStyle(SoftButton())
            .help("Submit a change request, review summary or approval")
            .disabled(!model.reviewReady || model.loading || model.writing || request.revision == nil)
        let merge = ReviewChooser(label: "Merge", symbol: "arrow.triangle.merge", options: HostedMergeMethod.allCases.filter { model.capabilities?.mergeMethods.contains($0) == true }, selection: nil, action: { showingRequestDetails = false; pendingMerge = $0 }, compact: false) { method in
            Text(method == .merge ? "Merge commit" : method == .squash ? "Squash and merge" : "Rebase and merge").font(.system(size: 12)).foregroundStyle(Theme.text)
        }.disabled(!model.reviewReady || model.loading || model.writing || !request.mergeable || request.draft || request.revision == nil)
        return Group {
            ai
            approve
            review
            merge
        }
    }

    private func requestContent(_ request: HostedReviewRequest, compactInspector: Bool,
                                inlineFileChooser: Bool, compactActions: Bool, shortLayout: Bool) -> some View {
        let pane = reviewPane == .inspector && !compactInspector ? .diff : reviewPane
        let options: [ReviewPane] = compactInspector ? [.description, .diff, .inspector] : [.description, .diff]
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                ReviewTabs(options: options, selection: Binding(get: { pane }, set: { reviewPane = $0 })) { $0.rawValue }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Review content")
                    .frame(maxWidth: 420)
                Spacer(minLength: 0)
                if shortLayout {
                    GlyphButton(symbol: "info.circle", label: "Request details") { showingRequestDetails.toggle() }
                        .popover(isPresented: $showingRequestDetails, arrowEdge: .bottom) {
                            requestHeader(request).frame(width: 350).background(Theme.panel)
                        }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 5)

            ZStack {
                // Keep both diff layouts mounted across a reader visit so native scroll and inline editors retain state.
                filePanel(inlineFileChooser: inlineFileChooser, compactActions: compactActions, shortLayout: shortLayout)
                    .opacity(pane == .diff ? 1 : 0)
                    .disabled(pane != .diff)
                    .allowsHitTesting(pane == .diff)
                    .accessibilityHidden(pane != .diff)
                if pane == .description {
                    descriptionPanel(request).id(request.id)
                } else if pane == .inspector {
                    reviewInspector
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func descriptionPanel(_ request: HostedReviewRequest) -> some View {
        Group {
            if request.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                empty("No description", "This request has no description.", "doc.text")
            } else {
                MarkdownDocumentView(text: request.description, failureRecovery: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .documentSurface()
        .padding(7)
        .onExitCommand { reviewPane = .diff }
    }

    private var reviewInspector: some View {
        ReviewInspectorSwitch(mode: inspectorMode, discussion: discussionPanel,
                              ai: AgentReviewPanel(model: model, agent: agent, selectedLineIDs: selectedLines,
                                                   selectionRequest: selectedLineReview, selectedAnchor: model.selectedFile.flatMap(selectionAnchor),
                                                   onNavigateFinding: navigateToFinding))
            .id(model.privateReviewKey)
    }

    private func filePanel(inlineFileChooser: Bool, compactActions: Bool, shortLayout: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if inlineFileChooser {
                    ReviewChooser(label: model.selectedFile?.path ?? "Choose changed file", symbol: "doc.text", options: model.files.map(\.id), selection: model.selectedFile?.id, action: { id in model.selectedFile = model.files.first { $0.id == id } },
                                  searchText: { $0 }, searchPlaceholder: "Search files") { id in
                        if let file = model.files.first(where: { $0.id == id }) {
                            ChangedFileRowContent(path: file.path, status: ChangedFileNavigation.hostedStatus(file.status),
                                                  hasDiscussion: model.discussions.contains { !$0.outdated && $0.anchor?.path == file.path })
                        }
                    }
                } else {
                    Label(model.selectedFile?.path ?? "Choose changed file", systemImage: "doc.text").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                }
                if !shortLayout { Text("\(model.files.count) files").font(.system(size: 10)).foregroundStyle(Theme.muted) }
                Spacer(minLength: 0)
                Button(split ? "Split" : "Unified") { split.toggle(); selectedSide = nil }.buttonStyle(SoftButton(compact: true)).help("Toggle diff layout")
                GlyphButton(symbol: "text.alignleft", label: wrap ? "Turn off line wrapping" : "Turn on line wrapping") { wrap.toggle() }.frame(width: 25)
                GlyphButton(symbol: "doc.on.doc", label: "Copy diff") {
                    if let patch = model.selectedFile?.patch { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(patch, forType: .string) }
                }.frame(width: 25).disabled(model.selectedFile?.patch == nil)
                if shortLayout, let file = model.selectedFile, parsedFile == file, !lines.isEmpty, file.patch != nil {
                    if !selectedLines.isEmpty {
                        Text("\(selectedLines.count) selected").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                    fileReviewActions(file, compact: true)
                }
            }.padding(9).background(Theme.canvas.opacity(0.5))
            if let file = model.selectedFile, parsedFile == file, !lines.isEmpty, file.patch != nil {
                let items = lineItems
                if !shortLayout {
                    HStack {
                        Text(selectedLines.isEmpty ? (compactActions ? "Select lines" : "Select line numbers to review") : "\(selectedLines.count) selected")
                            .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                        Spacer(minLength: 3)
                        fileReviewActions(file, compact: compactActions)
                    }.padding(.horizontal, 10).padding(.vertical, 5)
                }
                let markers = cachedLineMarkers
                let oldThreads = openedThreads(markers.old, items: items)
                let newThreads = openedThreads(markers.new, items: items)
                let discussionActions = inlineDiscussionActions
                if split {
                    SplitDiffView(lines: lines, wrap: wrap, selection: $selectedLines,
                                  oldReviewMarkers: markers.old.mapValues(\.count), newReviewMarkers: markers.new.mapValues(\.count),
                                  oldMarkerStyles: oldMarkerStyles, newMarkerStyles: newMarkerStyles,
                                  oldReviewThreads: oldThreads, newReviewThreads: newThreads, discussionActions: discussionActions,
                                  onReviewMarker: { id, old in showLineDiscussion(id, side: old ? .old : .new, markers: markers, items: items) },
                                  onSelectSide: { selectedSide = $0 ? .old : .new })
                } else {
                    NativeDiffEditor(lines: lines, source: false, wrap: wrap, scrollKey: "review|\(model.privateReviewKey)|\(file.path)",
                                     scrollCache: scrollCache, reveal: reveal,
                                     reviewMarkers: markers.old.merging(markers.new, uniquingKeysWith: +).mapValues(\.count),
                                     markerStyles: unifiedMarkerStyles,
                                     reviewThreads: oldThreads.merging(newThreads, uniquingKeysWith: +), discussionActions: discussionActions,
                                     onReviewMarker: { id in showLineDiscussion(id, side: nil, markers: markers, items: items) }, selection: $selectedLines)
                }
            } else if (model.loading && !model.filesReady) || (model.selectedFile?.patch != nil && parsedFile != model.selectedFile) {
                ReviewLoadingSkeleton(kind: .preview).padding(9)
            }
            else { empty("Diff preview unavailable", "Select a changed file with an available text patch.", "doc.text.magnifyingglass") }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(7)
    }

    @ViewBuilder private func fileReviewActions(_ file: HostedReviewFile, compact: Bool) -> some View {
        let items = lineItems
        if !items.isEmpty {
            let hasAI = items.contains(where: \.isPrivate)
            let description = "\(items.count) \(hasAI ? "line notes" : items.count == 1 ? "discussion" : "discussions")"
            ReviewChooser(label: compact ? "\(items.count)" : description,
                          symbol: "bubble.left", options: items.map(\.id), selection: nil, action: { id in
                if let item = items.first(where: { $0.id == id }), let anchor = item.anchor {
                    navigateToLine(anchor, id: id)
                }
            }) { id in
                if let item = items.first(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                        Text(item.comments.first?.body ?? "Discussion").font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }
            }.iconAction("Show line discussions", accessibilityLabel: description)
        }
        Button {
            selectedLineReview = UUID(); inspectorMode.showAI = true; inspectorVisible = true; reviewPane = .inspector
        } label: {
            if compact { Image(systemName: "sparkles") }
            else { Label("Review selection", systemImage: "sparkles").lineLimit(1) }
        }
        .buttonStyle(SoftButton(compact: true)).iconAction("Review selection")
        .disabled(!hasReviewableSelection || !model.canRunAIReview)
        Button {
            if let anchor = selectionAnchor(file) { model.anchor = anchor; model.replyingTo = nil; inspectorVisible = true; reviewPane = .inspector; inspectorMode.showAI = false }
        } label: {
            if compact { Image(systemName: "bubble.left.and.text.bubble.right").frame(minWidth: 18) }
            else { Label("Comment on line", systemImage: "bubble.left").lineLimit(1) }
        }
        .buttonStyle(SoftButton(active: selectionAnchor(file) != nil, compact: compact, minimumHeight: 30))
        .iconAction("Comment on line")
        .disabled(selectionAnchor(file) == nil || model.request?.state != .open || model.writing)
    }

    private var hasReviewableSelection: Bool {
        lines.contains { selectedLines.contains($0.id) && ($0.oldNumber != nil || $0.newNumber != nil) }
    }

    /// Only annotation changes invalidate the native diff. Typing questions,
    /// selecting findings for publication and model catalog updates stay in the AI inspector.
    private func updateLineItems(findings: [PrivateFinding]? = nil,
                                 conversations: [HostedLineAnchor: [AgentReviewMessage]]? = nil,
                                 discussions: [HostedDiscussion]? = nil, forceMarkers: Bool = false) {
        var items: [InlineReviewItem] = []
        if let file = model.selectedFile {
            items = (discussions ?? model.discussions).filter { !$0.outdated && $0.anchor?.path == file.path }
                .map(InlineReviewItem.discussion)
            if agent.key == model.privateReviewKey, !agent.key.isEmpty {
                items += (findings ?? agent.findings).compactMap { item -> InlineReviewItem? in
                    guard item.publication == .privateDraft, item.finding.path == file.path,
                          let anchor = model.reviewAnchor(for: item.finding) else { return nil }
                    return .finding(InlineReviewItem.Finding(item), anchor)
                }
                items += (conversations ?? agent.lineConversations).compactMap { anchor, messages -> InlineReviewItem? in
                    guard anchor.path == file.path, !messages.isEmpty,
                          lines.contains(where: { anchor.side == .old ? $0.oldNumber == anchor.line : $0.newNumber == anchor.line }) else { return nil }
                    return .conversation(anchor, messages)
                }.sorted { ($0.anchor?.line ?? 0) < ($1.anchor?.line ?? 0) }
            }
        }
        guard forceMarkers || lineItems != items else { return }
        if lineItems != items { lineItems = items }
        let markers = lineMarkers(items)
        cachedLineMarkers = markers
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        func styles(_ markers: [Int: [InlineReviewItem.ID]]) -> [Int: ReviewLineMarker] {
            markers.mapValues { ReviewLineMarker(items: $0.compactMap { byID[$0] }) }
        }
        oldMarkerStyles = styles(markers.old)
        newMarkerStyles = styles(markers.new)
        unifiedMarkerStyles = styles(markers.old.merging(markers.new, uniquingKeysWith: +))
    }

    private typealias LineMarkers = (old: [Int: [InlineReviewItem.ID]], new: [Int: [InlineReviewItem.ID]])

    private func lineMarkers(_ discussions: [InlineReviewItem]) -> LineMarkers {
        guard !discussions.isEmpty else { return ([:], [:]) }
        var oldIDs: [Int: Int] = [:], newIDs: [Int: Int] = [:]
        for line in lines {
            if let number = line.oldNumber { oldIDs[number] = line.id }
            if let number = line.newNumber { newIDs[number] = line.id }
        }
        var old: [Int: [InlineReviewItem.ID]] = [:], new: [Int: [InlineReviewItem.ID]] = [:]
        for thread in discussions {
            guard let anchor = thread.anchor else { continue }
            if anchor.side == .old, let id = oldIDs[anchor.line] { old[id, default: []].append(thread.id) }
            if anchor.side == .new, let id = newIDs[anchor.line] { new[id, default: []].append(thread.id) }
        }
        return (old, new)
    }

    private func showLineDiscussion(_ id: Int, side: HostedLineAnchor.Side?, markers: LineMarkers, items: [InlineReviewItem]) {
        selectedLines = [id]
        selectedSide = side
        let ids = Set((side == .new ? [] : markers.old[id] ?? []) + (side == .old ? [] : markers.new[id] ?? []))
        if ids.isSubset(of: inlineThreadIDs) {
            collapseInlineDiscussions(ids)
        } else {
            inlineThreadIDs.formUnion(ids)
            if let privateItem = items.first(where: { $0.isPrivate && ids.contains($0.id) }) {
                selectedSide = side ?? privateItem.anchor?.side
                inspectorMode.showAI = true
                selectedLineReview = UUID()
                inspectorVisible = true
            } else {
                focusedDiscussionID = ids.compactMap { if case .discussion(let id) = $0 { return id }; return nil }.sorted().first
                inspectorMode.showAI = false
            }
        }
    }

    private func collapseInlineDiscussions(_ ids: Set<InlineReviewItem.ID>) {
        inlineReplyDrafts.discardFocus(forClosing: ids)
        inlineThreadIDs.subtract(ids)
    }

    private var inlineDiscussionActions: InlineReviewActions {
        let scope = model.privateReviewKey
        let request = model.request
        let open = !scope.isEmpty && request?.state == .open
        let presentation = InlineReviewActions.Presentation(
            scope: scope, acceptsReplies: open, supportsResolution: open && model.capabilities?.canResolveDiscussions == true,
            enabled: model.reviewReady && !model.loading && !model.writing,
            sample: model.sample, composing: Set(inlineReplyDrafts.bodies.keys))
        return InlineReviewActions(presentation: presentation, drafts: inlineReplyDrafts,
            collapse: { collapseInlineDiscussions(Set($0)) },
            submit: { thread in
                guard scope == model.privateReviewKey, let request,
                      let body = inlineReplyDrafts.bodies[thread.id] else { return }
                model.publishInlineReply(body, to: thread, in: request) {
                    if scope == model.privateReviewKey { inlineReplyDrafts.cancel(thread.id) }
                }
            },
            resolve: { thread in
                guard scope == model.privateReviewKey, let request else { return }
                model.resolve(thread, resolved: true, in: request)
            })
    }

    private func openedThreads(_ markers: [Int: [InlineReviewItem.ID]], items: [InlineReviewItem]) -> [Int: [InlineReviewItem]] {
        let threads = Dictionary(uniqueKeysWithValues: items.filter { inlineThreadIDs.contains($0.id) }.map { ($0.id, $0) })
        return markers.compactMapValues { ids in
            let opened = ids.compactMap { threads[$0] }
            return opened.isEmpty ? nil : opened
        }
    }

    private var discussionPanel: some View {
        let visibleDiscussions = model.discussions.filter { !$0.isEmptyCommentActivity }
        let request = model.request
        let scope = model.privateReviewKey
        return VStack(alignment: .leading, spacing: 10) {
            HStack { SectionTitle(text: "Discussion"); Spacer(); CountBadge(value: visibleDiscussions.count) }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(visibleDiscussions) { thread in
                            ReviewDiscussionCard(thread: thread, focused: focusedDiscussionID == thread.id,
                                                 navigationEnabled: model.filesReady,
                                                 actionsEnabled: model.reviewReady && model.request?.state == .open && !model.writing && !model.loading,
                                                 resolutionAvailable: model.capabilities?.canResolveDiscussions == true,
                                                 navigate: { navigateToAnchor($0, discussionID: thread.id) },
                                                 reply: { model.replyingTo = thread; model.anchor = nil },
                                                 resolve: { resolved in
                                                     guard let request, scope == model.privateReviewKey else { return }
                                                     model.resolve(thread, resolved: resolved, in: request)
                                                 })
                                .id(thread.id)
                        }
                        if visibleDiscussions.isEmpty {
                            if model.loading && !model.discussionsReady { ReviewLoadingSkeleton(kind: .discussions) }
                            else { Text("No discussions yet").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(8) }
                        }
                    }
                }.compactScrollbars()
                    .onChange(of: focusedDiscussionID, initial: true) { _, id in
                        if let id { reader.scrollTo(id, anchor: .center) }
                    }
            }
            if model.request?.state == .open {
                if model.anchor != nil || model.replyingTo != nil {
                    HStack {
                        Text(model.anchor.map { "Line \($0.line) · \($0.path)" } ?? "Replying to discussion").font(.system(size: 10)).foregroundStyle(Theme.accent).lineLimit(1)
                        Spacer(); GlyphButton(symbol: "xmark", label: "Clear comment target") { model.anchor = nil; model.replyingTo = nil }
                    }
                }
                TextEditor(text: $model.comment).font(.system(size: 13)).scrollContentBackground(.hidden).compactScrollbars()
                    .frame(minHeight: 85, maxHeight: 135).padding(7).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityLabel("Review comment")
                HStack {
                    Text(model.sample ? "Local sample" : "@\(model.account?.username ?? "")").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button(model.sample ? "Add comment" : "Publish comment", action: model.publishComment).buttonStyle(AccentButton())
                        .disabled(!model.reviewReady || model.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.writing || model.loading)
                }
            }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func selectionAnchor(_ file: HostedReviewFile) -> HostedLineAnchor? {
        guard selectedLines.count == 1, let selected = selectedLines.first, let line = lines.first(where: { $0.id == selected }) else { return nil }
        if selectedSide == .old, let old = line.oldNumber { return HostedLineAnchor(path: file.path, side: .old, line: old) }
        if let new = line.newNumber { return HostedLineAnchor(path: file.path, side: .new, line: new) }
        if let old = line.oldNumber { return HostedLineAnchor(path: file.path, side: .old, line: old) }
        return nil
    }

    private func navigateToAnchor(_ anchor: HostedLineAnchor, discussionID: String) {
        navigateToLine(anchor, id: .discussion(discussionID))
    }

    private func navigateToFinding(_ finding: PrivateFinding) {
        guard agent.key == model.privateReviewKey, let anchor = model.reviewAnchor(for: finding.finding) else { return }
        navigateToLine(anchor, id: .finding(finding.id))
    }

    private func navigateToLine(_ anchor: HostedLineAnchor, id: InlineReviewItem.ID) {
        guard let file = model.files.first(where: { $0.path == anchor.path }) else { return }
        split = false; reviewPane = .diff
        if model.selectedFile?.id == file.id {
            openLineItem(id, anchor: anchor)
        } else {
            pendingLineNavigation = PendingLineNavigation(anchor: anchor, id: id)
            model.selectedFile = file
        }
    }

    private func openLineItem(_ id: InlineReviewItem.ID, anchor: HostedLineAnchor) {
        inlineThreadIDs.insert(id)
        revealAnchor(anchor)
        switch id {
        case .discussion(let discussionID): focusedDiscussionID = discussionID; inspectorMode.showAI = false; inspectorVisible = true
        case .finding, .conversation: inspectorMode.showAI = true; inspectorVisible = true; selectedLineReview = UUID()
        }
    }

    private func revealAnchor(_ anchor: HostedLineAnchor) {
        guard let line = lines.first(where: { anchor.side == .old ? $0.oldNumber == anchor.line : $0.newNumber == anchor.line }) else { return }
        selectedLines = [line.id]
        selectedSide = anchor.side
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
    @State private var target = ""
    @State private var catalog: HostedBranchCatalog?
    @State private var loadingBranches = false
    @State private var branchError: String?
    @State private var branchRefresh = UUID()
    @State private var preparingDraft = false
    @State private var draftTransfer: DraftTransfer?
    private struct DraftTransfer: Identifiable {
        let id = UUID()
        let input: AgentReviewInput
        let revision: HostedRevision
    }
    @State private var draftError: String?
    @State private var generatingDraft = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New \(model.requestName.lowercased())").font(.system(size: 21, weight: .semibold))
            Text("\(model.remote?.path ?? "") · @\(model.account?.username ?? "")").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionTitle(text: "Compare remote branches")
                    Spacer()
                    if loadingBranches { ProgressView().controlSize(.small) }
                    Button { branchRefresh = UUID() } label: { Label("Refresh branches", systemImage: "arrow.clockwise") }
                        .buttonStyle(SoftButton(compact: true)).disabled(loadingBranches || agent.running)
                }
                HStack(alignment: .bottom, spacing: 12) {
                    branchField("Source", value: $source, excluding: target)
                    Image(systemName: "arrow.right").foregroundStyle(Theme.muted).padding(.bottom, 11)
                    branchField("Target", value: $target, excluding: source)
                }.disabled(agent.running || loadingBranches)
                if let branchError { Text(branchError).font(.system(size: 12)).foregroundStyle(Theme.red) }
                else if catalog?.names.isEmpty == true { Text("No published branches are available.").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                else if let catalog, !model.sample, !catalog.names.contains(branch) {
                    Text("The checked-out branch is not published to this remote. Push it first, or choose another source.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
            }.padding(14).background(Theme.canvas.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle(text: "Title")
                TextField("Summarize the changes", text: $model.draftTitle).textFieldStyle(.plain)
                    .font(.system(size: 14)).padding(12)
                    .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.border)).disabled(agent.running)
            }
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle(text: "Description")
                TextEditor(text: $model.draftDescription).font(.system(size: 13)).scrollContentBackground(.hidden).compactScrollbars().frame(height: 185)
                    .padding(10).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9)).accessibilityLabel("Description").disabled(agent.running)
            }
            if let revision = model.draftRevision { Label("Verified source \(revision.head.prefix(8)) and target \(revision.base.prefix(8))", systemImage: "checkmark.seal").font(.system(size: 11)).foregroundStyle(Theme.accent) }
            if let notice = model.notice { Text(notice).font(.system(size: 11)).foregroundStyle(model.failed ? Theme.red : Theme.accent) }
            if let draftError { Text(draftError).font(.system(size: 11)).foregroundStyle(Theme.red) }
            if let notice = agent.notice { Text(notice).font(.system(size: 11)).foregroundStyle(agent.failed ? Theme.red : Theme.secondary) }
            if preparingDraft || agent.running {
                HStack { ProgressView().controlSize(.small); Text(preparingDraft ? "Preparing changed files…" : "Generating request draft…").font(.system(size: 11)).foregroundStyle(Theme.secondary) }
            }
            HStack {
                Button("Verify branches") { model.prepareDraft(source: source, target: target) }.buttonStyle(SoftButton()).disabled(model.loading || agent.running || !validSelection || loadingBranches)
                Button { prepareAI() } label: { Label("Generate with ChatGPT", systemImage: "sparkles") }.buttonStyle(SoftButton(active: true))
                    .disabled(model.draftRevision == nil || !validSelection || model.loading || preparingDraft || agent.running)
                Spacer()
                Button("Cancel") { if generatingDraft { agent.cancel() }; dismiss() }.buttonStyle(SoftButton())
                Button("Create") { model.createDraft(); dismiss() }.buttonStyle(AccentButton())
                    .disabled(model.draftRevision == nil || !validSelection || model.draftSource != source || model.draftTarget != target || model.loading || model.writing || agent.running || model.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(26).frame(width: 650).background(Theme.panel).preferredColorScheme(.dark).tint(Theme.accent)
            .task(id: "\(model.draftConnectionKey)|\(branchRefresh)") { await loadBranches() }
            .onChange(of: source) { _, _ in model.invalidateDraft() }
            .onChange(of: target) { _, _ in model.invalidateDraft() }
            .sheet(item: $draftTransfer) { proposed in
                AgentTransferConsent(input: proposed.input, modelName: "ChatGPT default model", confirmTitle: "Generate private draft") {
                    draftTransfer = nil
                    guard model.draftRevision == proposed.revision else {
                        draftError = "The verified branch changed. Prepare the draft again."
                        return
                    }
                    generatingDraft = true
                    agent.generateDraft(input: proposed.input) { result in
                        generatingDraft = false
                        guard model.draftRevision == proposed.revision else { return }
                        model.draftTitle = result.title ?? model.draftTitle
                        model.draftDescription = result.description ?? model.draftDescription
                    }
                }
            }
    }

    private var validSelection: Bool {
        guard let catalog else { return false }
        return source != target && catalog.names.contains(source) && catalog.names.contains(target)
    }

    private func branchField(_ title: String, value: Binding<String>, excluding other: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
            ReviewChooser(label: value.wrappedValue.isEmpty ? "Choose branch" : value.wrappedValue,
                          symbol: "arrow.triangle.branch", options: (catalog?.names ?? []).filter { $0 != other },
                          selection: value.wrappedValue.isEmpty ? nil : value.wrappedValue,
                          action: { value.wrappedValue = $0 }, searchText: { $0 }, expanded: true) { name in
                Text(name).font(.system(size: 12)).foregroundStyle(Theme.text)
            }.disabled(catalog == nil || catalog?.names.isEmpty == true)
                .accessibilityLabel("\(title) branch")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadBranches() async {
        loadingBranches = true
        catalog = nil
        branchError = nil
        model.invalidateDraft()
        do {
            let result = try await model.draftBranches()
            try Task.checkCancellation()
            catalog = result
            if !result.names.contains(target) { target = result.defaultBranch ?? result.names.first ?? "" }
            if !result.names.contains(source) || source == target {
                let preferred = model.sample ? "feature/navigation" : branch
                source = preferred != target && result.names.contains(preferred) ? preferred : ""
            }
        } catch {
            if !Task.isCancelled { branchError = error.localizedDescription }
        }
        if !Task.isCancelled { loadingBranches = false }
    }

    private func prepareAI() {
        guard !preparingDraft, let revision = model.draftRevision else { return }
        preparingDraft = true; draftError = nil
        Task {
            defer { preparingDraft = false }
            do {
                let context = try await model.draftContext()
                if revision == model.draftRevision {
                    draftTransfer = DraftTransfer(input: try AgentReviewInput(purpose: .draft, context: context), revision: revision)
                }
            }
            catch { draftError = error.localizedDescription }
        }
    }
}

private struct HostedDecisionComposer: View {
    @ObservedObject var model: HostedReviewModel
    @Environment(\.dismiss) private var dismiss
    @State private var decision = HostedReviewDecision.comment
    @State private var bodyText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Submit review").font(.system(size: 21, weight: .semibold))
            Text("\(model.request?.title ?? "") · @\(model.account?.username ?? "")").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Text("Review the entire request. Use the diff to leave line-specific comments.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            ReviewTabs(options: (model.canApprove ? [.approve] : []) + (model.capabilities?.requestChanges == true ? [.requestChanges] : []) + [.comment], selection: $decision) { option in
                switch option { case .approve: "Approve"; case .requestChanges: "Request changes"; case .comment: "Comment" }
            }
            TextEditor(text: $bodyText).font(.system(size: 13)).scrollContentBackground(.hidden).compactScrollbars().frame(height: 110)
                .padding(8).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Review summary")
            HStack {
                Spacer(); Button("Cancel") { dismiss() }.buttonStyle(SoftButton())
                Button("Submit review") { model.submitReview(decision, body: bodyText); dismiss() }.buttonStyle(AccentButton())
                    .disabled((decision == .approve && !model.canApprove) || (decision != .approve && bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }.padding(24).frame(width: 470).background(Theme.panel).preferredColorScheme(.dark).tint(Theme.accent)
    }
}


/// The inspector selection is observed only by the tab content and its toolbar
/// button. A tab click therefore does not invalidate the diff or sidebar.
@MainActor @Observable
private final class ReviewInspectorMode {
    var showAI = false
}

private struct ReviewInspectorAIButton: View {
    let mode: ReviewInspectorMode
    let showInspector: () -> Void

    var body: some View {
        Button {
            mode.showAI = true
            showInspector()
        } label: {
            Label("AI review", systemImage: "sparkles")
        }.buttonStyle(SoftButton(active: mode.showAI))
    }
}

private struct ReviewInspectorSwitch<Discussion: View, AI: View>: View {
    @Bindable var mode: ReviewInspectorMode
    let discussion: Discussion
    let ai: AI
    @State private var aiMounted = false

    var body: some View {
        VStack(spacing: 0) {
            ReviewTabs(options: [false, true], selection: $mode.showAI) { $0 ? "AI Review" : "Discussion" }
                .padding(.horizontal, 12).padding(.top, 11)
            ZStack {
                discussion
                    .opacity(mode.showAI ? 0 : 1)
                    .allowsHitTesting(!mode.showAI)
                    .disabled(mode.showAI)
                    .accessibilityHidden(mode.showAI)
                if mode.showAI || aiMounted {
                    ai.opacity(mode.showAI ? 1 : 0)
                        .allowsHitTesting(mode.showAI)
                        .disabled(!mode.showAI)
                        .accessibilityHidden(!mode.showAI)
                }
            }
        }
        .onChange(of: mode.showAI, initial: true) { _, visible in
            if visible { aiMounted = true }
        }
    }
}


struct ReviewPaneSelection {
    enum Pane: String {
        case diff = "Diff"
        case description = "Description"
        case inspector = "Review inspector"
    }

    private var requestID: Int?
    private var selected: Pane = .description

    func pane(for id: Int?) -> Pane {
        id != nil && id == requestID ? selected : .description
    }

    mutating func open(_ id: Int?) {
        // A refresh can briefly clear the detailed request before replacing it.
        guard let id, id != requestID else { return }
        requestID = id
        selected = .description
    }

    mutating func select(_ pane: Pane, for id: Int?) {
        guard let id else { return }
        requestID = id
        selected = pane
    }
}
