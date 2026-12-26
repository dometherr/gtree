import Foundation
import GtreeCore
import SwiftUI

@MainActor
final class HostedReviewModel: ObservableObject {
    @Published private(set) var remotes: [HostedRepository] = []
    @Published private(set) var accounts: [HostingAccount] = []
    @Published private(set) var remote: HostedRepository?
    @Published private(set) var account: HostingAccount?
    @Published private(set) var sample = false
    @Published private(set) var requests: [HostedReviewRequest] = []
    @Published private(set) var request: HostedReviewRequest?
    @Published private(set) var files: [HostedReviewFile] = []
    @Published private(set) var discussions: [HostedDiscussion] = []
    @Published private(set) var filesReady = false
    @Published private(set) var discussionsReady = false
    @Published private(set) var capabilities: HostedReviewCapabilities?
    @Published private(set) var state = HostedRequestState.open
    @Published private(set) var loading = false
    @Published private(set) var writing = false
    @Published private(set) var hasMore = false
    @Published var selectedFile: HostedReviewFile?
    @Published var comment = ""
    @Published var anchor: HostedLineAnchor?
    @Published var replyingTo: HostedDiscussion?
    @Published var notice: String?
    @Published var failed = false
    @Published var draftTitle = ""
    @Published var draftDescription = ""
    @Published private(set) var draftRevision: HostedRevision?
    @Published private(set) var draftSource = ""
    @Published private(set) var draftTarget = ""
    let agentReview: PrivateAgentReview

    let directory: URL
    private let git: GitService
    private let service: HostingAccountService
    private var provider: (any HostedReviewProvider)?
    private var readTask: Task<Void, Never>?
    private var generation = UUID()
    private var page = 1
    private var initialized = false
    private var pendingDetailsID: Int?
    private var activeSnapshot: ReviewSnapshot?
    private var cachedSnapshots: [ReviewSnapshot] = []
    private var cachedLists: [HostedRequestState: RequestListSnapshot] = [:]

    private struct RequestListSnapshot {
        var requests: [HostedReviewRequest]
        var hasMore: Bool
        var page: Int
        var selectedID: Int?
        let fetchedAt: ContinuousClock.Instant
        var fresh: Bool { fetchedAt.duration(to: .now) < .seconds(60) }
    }

    /// Read-only snapshots are scoped to this model's current remote and account.
    /// Keep only a small, bounded history of recently inspected requests.
    private struct ReviewSnapshot {
        let request: HostedReviewRequest
        let files: [HostedReviewFile]
        let discussions: [HostedDiscussion]
        let anchorIndex: HostedReviewAnchorIndex
        let fetchedAt: ContinuousClock.Instant
        let byteCount: Int
        var selectedPath: String?

        var fresh: Bool { fetchedAt.duration(to: .now) < .seconds(60) }

        func matches(_ item: HostedReviewRequest) -> Bool {
            guard request.id == item.id, request.state == item.state,
                  request.sourceProject == item.sourceProject, request.targetProject == item.targetProject,
                  request.sourceBranch == item.sourceBranch, request.targetBranch == item.targetBranch else { return false }
            guard let listed = item.revision else { return true }
            guard let revision = request.revision else { return false }
            // GitLab's list omits the current target tip, which detail supplies.
            return revision.head == listed.head && revision.base == listed.base && revision.start == listed.start &&
                (listed.targetHead == nil || revision.targetHead == listed.targetHead)
        }
    }

    init(directory: URL, git: GitService, service: HostingAccountService, agentConnection: AgentConnectionStatus? = nil) {
        self.agentReview = PrivateAgentReview(connection: agentConnection)
        self.directory = directory
        self.git = git
        self.service = service
    }

    var connected: Bool { provider != nil }
    var providerTitle: String { remote?.provider.title ?? "Hosting" }
    var requestName: String { remote?.provider.requestName ?? "Review request" }
    var catalogReady: Bool { cachedLists[state] != nil }
    var reviewReady: Bool { filesReady && discussionsReady && request?.revision != nil && activeSnapshot?.request.id == request?.id && activeSnapshot?.request.revision == request?.revision && activeSnapshot?.request.state == request?.state }
    var canRunAIReview: Bool { reviewReady && request?.state == .open && request?.revision != nil && !loading && !writing }
    var canApprove: Bool {
        guard reviewReady, let request, let account, request.state == .open, request.revision != nil, !loading, !writing else { return false }
        return account.provider != .github || request.authorID != account.userID
    }

    func approve(expected: HostedReviewRequest) {
        guard canApprove, request?.id == expected.id, request?.revision == expected.revision else {
            report("The request changed or approval is unavailable. Refresh and review it again.", failed: true)
            return
        }
        submitReview(.approve, body: "")
    }

    var privateReviewKey: String {
        guard let request, let revision = request.revision else { return "" }
        return [account?.id ?? "", remote?.path ?? "", String(request.id), revision.head, revision.base, revision.targetHead ?? ""].joined(separator: "|")
    }

    func start() {
        if !initialized { refreshConnections() }
        else if connected && !loading {
            if let request, let item = requests.first(where: { $0.id == request.id }) { select(item) }
            else if cachedLists[state]?.fresh != true { refresh() }
        }
    }

    func refreshConnections(knownAccounts: [HostingAccount]? = nil) {
        guard !writing else { return }
        if sample { refresh(); return }
        performRead { token in
            let remotes = try await self.git.hostedRepositories(self.directory)
            guard self.isCurrent(token) else { return }
            self.initialized = true
            self.remotes = remotes
            let selectedRemote = self.remote.flatMap { remotes.contains($0) ? $0 : nil } ?? remotes.first
            let accounts: [HostingAccount]
            do {
                if remotes.isEmpty { accounts = [] }
                else if let knownAccounts { accounts = knownAccounts }
                else { accounts = try await self.service.accounts() }
            }
            catch {
                guard self.isCurrent(token) else { return }
                self.clearContext(cancelPendingRead: false)
                self.remote = selectedRemote
                self.account = nil
                self.accounts = []
                throw error
            }
            guard self.isCurrent(token) else { return }
            self.updateAccounts(accounts, cancelPendingRead: false)
            let available = accounts.filter { $0.provider == selectedRemote?.provider }
            let selectedAccount = self.account.flatMap { available.contains($0) ? $0 : nil } ?? available.first
            if self.remote != selectedRemote || self.account != selectedAccount { self.clearContext(cancelPendingRead: false) }
            self.remote = selectedRemote
            self.account = selectedAccount
            try self.configureProvider()
            if self.provider != nil { try await self.loadList(token: token, preserveSelection: true, refreshCapabilities: true) }
        }
    }

    func chooseRemote(_ value: HostedRepository) {
        guard !writing, !sample, remotes.contains(value), remote != value else { return }
        clearContext()
        remote = value
        account = accounts.first { $0.provider == value.provider }
        connectSelection()
    }

    func updateAccounts(_ available: [HostingAccount], cancelPendingRead: Bool = true) {
        let removed = accounts.filter { existing in !available.contains { $0.id == existing.id } }
        for account in removed { agentReview.removeDrafts(for: account.id) }
        accounts = available
        if !sample, let account, !available.contains(where: { $0.id == account.id }) {
            clearContext(cancelPendingRead: cancelPendingRead)
            self.account = nil
        }
    }

    func chooseAccount(_ value: HostingAccount) {
        guard !writing, !sample, accounts.contains(value), account != value, remote?.provider == value.provider else { return }
        clearContext()
        account = value
        connectSelection()
    }

    func startSample() { startSample(using: SampleReviewProvider()) }

    func startSample(using demo: any HostedReviewProvider) {
        guard !writing else { return }
        clearContext()
        provider = demo
        remote = demo.repository
        account = demo.account
        sample = true
        initialized = true
        state = .open
        refresh()
    }

    func exitSample() {
        guard !writing else { return }
        sample = false
        clearContext()
        remote = nil
        account = nil
        refreshConnections()
    }

    func chooseState(_ value: HostedRequestState) {
        guard !writing, state != value, provider != nil else { return }
        rememberListSelection()
        rememberSelection()
        cancelRead()
        if notice != nil { notice = nil }
        if failed { failed = false }
        state = value
        comment = ""; anchor = nil; replyingTo = nil
        if let list = cachedLists[value] {
            requests = list.requests; hasMore = list.hasMore; page = list.page
            let item = list.requests.first { $0.id == list.selectedID } ?? list.requests.first
            if let item, let index = cachedSnapshots.firstIndex(where: { $0.matches(item) }) {
                let snapshot = cachedSnapshots.remove(at: index)
                apply(snapshot)
                if list.fresh && snapshot.fresh { return }
            } else {
                clearSelection()
                if list.fresh {
                    if let item { performRead(requestID: item.id) { token in try await self.loadSelectedDetails(item.id, token: token) } }
                    return
                }
            }
        } else {
            requests = []; hasMore = false; page = 1
            clearSelection()
        }
        performRead { token in try await self.loadList(token: token, preserveSelection: true) }
    }

    func refresh() {
        guard !writing, provider != nil else { return }
        performRead { token in try await self.loadList(token: token, preserveSelection: true, refreshCapabilities: true) }
    }

    private func storeList(_ list: RequestListSnapshot, for state: HostedRequestState) {
        let textBytes = list.requests.reduce(0) { $0 + $1.title.utf8.count + $1.description.utf8.count }
        cachedLists[state] = list.requests.count <= 500 && textBytes <= 2 * 1024 * 1024 ? list : nil
    }

    private func rememberListSelection() {
        guard var list = cachedLists[state] else { return }
        list.selectedID = request?.id ?? pendingDetailsID ?? list.selectedID
        cachedLists[state] = list
    }

    func more() {
        guard !writing, !loading, let provider, hasMore else { return }
        performRead { token in
            let next = try await provider.list(state: self.state, page: self.page + 1)
            guard self.isCurrent(token) else { return }
            self.page += 1
            self.requests += next.requests.filter { candidate in !self.requests.contains { $0.id == candidate.id } }
            self.hasMore = next.hasMore
            if var list = self.cachedLists[self.state] {
                list.requests = self.requests; list.page = self.page; list.hasMore = self.hasMore
                self.storeList(list, for: self.state)
            }
        }
    }

    func select(_ item: HostedReviewRequest) {
        guard !writing, provider != nil, requests.contains(where: { $0.id == item.id }) else { return }
        if loading, pendingDetailsID == item.id { return }
        if let current = activeSnapshot, current.matches(item) {
            if loading || (current.fresh && !failed) { return }
        } else {
            // Restore completed requests immediately. Known changed revisions
            // never display an older cached diff as the newly selected request.
            rememberSelection()
            if let index = cachedSnapshots.firstIndex(where: { $0.matches(item) }) {
                let snapshot = cachedSnapshots.remove(at: index)
                cancelRead()
                comment = ""; anchor = nil; replyingTo = nil
                apply(snapshot)
                if snapshot.fresh && !failed { return }
            } else {
                clearSelection()
            }
        }
        performRead(requestID: item.id) { token in try await self.loadSelectedDetails(item.id, token: token) }
    }

    var draftConnectionKey: String {
        [remote?.path ?? "", account?.id ?? "", String(sample)].joined(separator: "|")
    }

    func draftBranches() async throws -> HostedBranchCatalog {
        guard let provider else { throw HostingFailure.authorizationRequired }
        let connection = draftConnectionKey
        let catalog = try await provider.branches()
        try Task.checkCancellation()
        guard connection == draftConnectionKey else { throw HostedReviewFailure.staleRevision }
        return catalog
    }

    func prepareDraft(source: String, target: String) {
        guard !writing, let provider else { return }
        draftRevision = nil
        draftSource = source
        draftTarget = target
        performRead { token in
            let revision = try await provider.branchRevision(source: source, target: target)
            guard self.isCurrent(token) else { return }
            self.draftRevision = revision
        }
    }

    func invalidateDraft() { draftRevision = nil; if loading { cancelRead() } }

    func createDraft() {
        guard let provider, let revision = draftRevision else { return }
        let draft = HostedRequestDraft(source: draftSource, target: draftTarget, title: draftTitle, description: draftDescription, expectedRevision: revision)
        performWrite {
            let created = try await provider.create(draft)
            self.draftTitle = ""; self.draftDescription = ""; self.draftRevision = nil
            self.state = .open
            self.report("\(self.requestName) created.")
            await self.reloadAfterWrite(created.id)
        }
    }

    func publishComment() {
        guard reviewReady, let provider, let request, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let body = comment, line = anchor, thread = replyingTo
        performWrite {
            if let thread { try await provider.reply(request, discussion: thread, body: body) }
            else { try await provider.comment(request, body: body, anchor: line) }
            self.comment = ""; self.anchor = nil; self.replyingTo = nil
            self.report(self.sample ? "Comment added to the local sample." : "Comment published.")
            await self.reloadAfterWrite(request.id)
        }
    }

    func publishInlineReply(_ body: String, to thread: HostedDiscussion,
                            in expectedRequest: HostedReviewRequest, onSuccess: @escaping () -> Void) {
        guard reviewReady, let provider, let request, request.state == .open,
              request.id == expectedRequest.id, request.revision == expectedRequest.revision,
              request.targetProject == expectedRequest.targetProject,
              let currentThread = discussions.first(where: { $0.id == thread.id && $0.anchor == thread.anchor && $0.canReply }),
              !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        performWrite {
            try await provider.reply(request, discussion: currentThread, body: body)
            onSuccess()
            self.report(self.sample ? "Reply added to the local sample." : "Reply published.")
            await self.reloadAfterWrite(request.id)
        }
    }

    func resolve(_ thread: HostedDiscussion, resolved: Bool, in expectedRequest: HostedReviewRequest) {
        guard reviewReady, capabilities?.canResolveDiscussions == true,
              let provider, let request, request.state == .open,
              request.id == expectedRequest.id, request.revision == expectedRequest.revision,
              request.targetProject == expectedRequest.targetProject,
              thread.resolved == !resolved,
              let currentThread = discussions.first(where: {
                  $0.id == thread.id && $0.anchor == thread.anchor && $0.resolved == thread.resolved
              }) else { return }
        performWrite {
            try await provider.resolve(request, discussion: currentThread, resolved: resolved)
            self.report(resolved ? "Discussion resolved." : "Discussion reopened.")
            await self.reloadAfterWrite(request.id)
        }
    }

    func submitReview(_ decision: HostedReviewDecision, body: String) {
        guard reviewReady, let provider, let request else { return }
        performWrite {
            try await provider.review(request, decision: decision, body: body)
            self.report("Review submitted.")
            await self.reloadAfterWrite(request.id)
        }
    }

    func merge(_ method: HostedMergeMethod, refreshLocal: @escaping (String) -> Void) {
        guard reviewReady, let provider, let request else { return }
        performWrite {
            try await provider.merge(request, method: method)
            self.state = .merged
            self.report("\(self.requestName) merged.")
            if !self.sample { refreshLocal(provider.repository.remote) }
            await self.reloadAfterWrite(request.id)
        }
    }

    func reviewAnchor(for finding: AgentReviewFinding) -> HostedLineAnchor? {
        activeSnapshot.flatMap { finding.anchor(in: $0.anchorIndex) }
    }

    func reviewContext(scope: AgentScope, selectedLineIDs: Set<Int> = []) async throws -> AgentReviewContext {
        guard canRunAIReview, let revision = request?.revision else { throw AgentReviewFailure.noReviewableContent }
        if scope == .repository && !sample {
            return try await git.agentRepositoryContext(directory, revision: revision.head)
        }
        let hostedFiles = files
        let file = selectedFile
        if scope != .selectedLines {
            let selected = scope == .currentFile ? (file.map { [$0] } ?? []) : hostedFiles
            if let demo = provider as? SampleReviewProvider {
                return try await demo.agentReviewContext(files: selected, expectedRevision: revision.head)
            }
            return try await git.agentHostedReviewContext(directory, revision: revision.head, files: selected)
        }
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            guard let file else { throw AgentReviewFailure.noReviewableContent }
            let selected = file.lines.filter { selectedLineIDs.contains($0.id) && ($0.oldNumber != nil || $0.newNumber != nil) }
            guard !selected.isEmpty else { throw AgentReviewFailure.noReviewableContent }
            let text = selected.map { line in
                let old = line.oldNumber.map(String.init) ?? "—"
                let new = line.newNumber.map(String.init) ?? "—"
                return "old \(old) | new \(new) | \(line.clipboardText)"
            }.joined(separator: "\n")
            return try AgentReviewContext(revision: revision.head, files: [AgentReviewFile(path: file.path, content: text, format: .selectedLines)])
        }
        let context = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        return context
    }

    func validateAIReview(expectedKey: String) async throws {
        guard canRunAIReview, expectedKey == privateReviewKey, let request, let provider else {
            throw HostedReviewFailure.staleRevision
        }
        let current = try await provider.detail(request.id)
        guard canRunAIReview, expectedKey == privateReviewKey,
              current.id == request.id, current.state == .open, current.revision == request.revision else {
            throw HostedReviewFailure.staleRevision
        }
    }

    func draftContext() async throws -> AgentReviewContext {
        guard let revision = draftRevision else { throw HostedReviewFailure.staleRevision }
        if sample, let provider {
            let request = try await provider.detail(1)
            return try AgentReviewContext.fromHosted(revision: revision.head, files: try await provider.files(request))
        }
        return try await git.agentBranchContext(directory, source: revision.head, target: revision.base)
    }

    func publishSelectedFindings(_ selected: [PrivateFinding], expectedKey: String) {
        guard canRunAIReview, expectedKey == privateReviewKey, agentReview.key == expectedKey, let provider, let request else { return }
        let entries = selected.compactMap { finding -> (PrivateFinding, HostedLineAnchor)? in
            guard finding.publication == .privateDraft, let anchor = finding.finding.anchor(in: files),
                  !finding.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (finding, anchor)
        }
        guard !entries.isEmpty, entries.count == selected.count else { report("Select findings with a valid line and comment.", failed: true); return }
        performWrite {
            var published = 0
            for (finding, anchor) in entries {
                do {
                    try await provider.comment(request, body: finding.message, anchor: anchor)
                    self.agentReview.mark(finding.id, publication: .published, expectedKey: expectedKey)
                    published += 1
                } catch {
                    // A transport error can occur after the host accepts a comment.
                    // Disable automatic resubmission and require manual verification.
                    self.agentReview.mark(finding.id, publication: .uncertain, expectedKey: expectedKey)
                    self.report("\(published) comments published. Check the discussion before retrying the remaining findings. \(error.localizedDescription)", failed: true)
                    await self.reloadAfterWrite(request.id)
                    return
                }
            }
            self.report(self.sample ? "\(published) selected findings added to the sample discussion." : "\(published) selected review comments published.")
            await self.reloadAfterWrite(request.id)
        }
    }

    func cancelRead() {
        guard !writing else { return }
        readTask?.cancel()
        readTask = nil
        pendingDetailsID = nil
        generation = UUID()
        loading = false
    }

    private func connectSelection() {
        do { try configureProvider(); refresh() } catch { report(error.localizedDescription, failed: true) }
    }

    private func configureProvider() throws {
        guard let remote, let account else { provider = nil; return }
        switch remote.provider {
        case .github: provider = try GitHubReviewProvider(repository: remote, account: account, service: service)
        case .gitlab: provider = try GitLabReviewProvider(repository: remote, account: account, service: service)
        }
    }

    private func performRead(requestID: Int? = nil, _ operation: @escaping (UUID) async throws -> Void) {
        readTask?.cancel()
        let token = UUID()
        generation = token
        loading = true
        pendingDetailsID = requestID
        notice = nil
        failed = false
        readTask = Task {
            defer { if generation == token { loading = false; readTask = nil; pendingDetailsID = nil } }
            do { try await operation(token) }
            catch { if isCurrent(token) { report(error.localizedDescription, failed: true) } }
        }
    }

    private func performWrite(_ operation: @escaping () async throws -> Void) {
        guard !writing, !loading else { return }
        writing = true
        notice = nil
        Task {
            defer { writing = false }
            do { try await operation() }
            catch { report(error.localizedDescription, failed: true) }
        }
    }

    private func loadList(token: UUID, preserveSelection: Bool, preferredID: Int? = nil, refreshCapabilities: Bool = false) async throws {
        guard let provider else { return }
        let requestedState = state
        let oldID = preferredID ?? (preserveSelection ? request?.id ?? cachedLists[state]?.selectedID : nil)
        let loadCapabilities = refreshCapabilities || capabilities == nil
        async let options: HostedReviewCapabilities? = loadCapabilities ? provider.capabilities() : nil
        let result = try await provider.list(state: requestedState, page: 1)
        guard isCurrent(token), state == requestedState else { return }
        let selectedID = preferredID ?? result.requests.first { $0.id == oldID }?.id ?? result.requests.first?.id
        storeList(RequestListSnapshot(requests: result.requests, hasMore: result.hasMore,
                                      page: 1, selectedID: selectedID, fetchedAt: .now), for: requestedState)
        if requests != result.requests { requests = result.requests }
        if hasMore != result.hasMore { hasMore = result.hasMore }
        page = 1
        if let selectedID { try await loadDetails(selectedID, token: token) }
        else { clearSelection() }
        let available = try await options
        if isCurrent(token), let available { capabilities = available }
    }

    private func loadSelectedDetails(_ id: Int, token: UUID) async throws {
        guard let provider else { return }
        async let options: HostedReviewCapabilities? = capabilities == nil ? provider.capabilities() : nil
        try await loadDetails(id, token: token)
        let available = try await options
        if isCurrent(token), let available { capabilities = available }
    }

    private func loadDetails(_ id: Int, token: UUID) async throws {
        guard isCurrent(token), let provider else { return }
        pendingDetailsID = id
        let previous = activeSnapshot?.request.id == id ? activeSnapshot : cachedSnapshots.first { $0.request.id == id }
        let selectedPath = request?.id == id ? selectedFile?.path : previous?.selectedPath
        let detail = try await provider.detail(id)
        guard isCurrent(token) else { return }
        if request?.id != detail.id || request?.revision != detail.revision || request?.state != detail.state {
            clearSelection()
        }
        // Show verified request metadata immediately, before either data panel arrives.
        if request != detail { request = detail }
        agentReview.use(privateReviewKey)
        if detail.state != .open { agentReview.cancel() }
        guard detail.revision != nil else {
            apply(ReviewSnapshot(request: detail, files: [], discussions: [], anchorIndex: HostedReviewAnchorIndex(files: []), fetchedAt: .now, byteCount: 0, selectedPath: nil))
            return
        }
        let loadedFiles: [HostedReviewFile]
        let loadedDiscussions: [HostedDiscussion]
        let anchorIndex: HostedReviewAnchorIndex
        async let remoteDiscussions = loadDiscussions(provider, detail: detail, token: token)
        if let previous, previous.request.revision == detail.revision, previous.matches(detail),
           previous.request.changedFileCount == detail.changedFileCount {
            loadedFiles = previous.files
            anchorIndex = previous.anchorIndex
            showFiles(loadedFiles, selectedPath: selectedPath)
            loadedDiscussions = try await remoteDiscussions
        } else {
            loadedFiles = try await provider.files(afterDetail: detail)
            guard isCurrent(token) else { return }
            showFiles(loadedFiles, selectedPath: selectedPath)
            let indexTask = Task.detached(priority: .userInitiated) { HostedReviewAnchorIndex(files: loadedFiles) }
            anchorIndex = await withTaskCancellationHandler { await indexTask.value } onCancel: { indexTask.cancel() }
            loadedDiscussions = try await remoteDiscussions
        }
        guard isCurrent(token) else { return }
        let byteCount = anchorIndex.estimatedByteCount + detail.title.utf8.count + detail.description.utf8.count +
            loadedFiles.reduce(0) { $0 + $1.path.utf8.count + ($1.patch?.utf8.count ?? 0) } +
            loadedDiscussions.reduce(0) { $0 + $1.comments.reduce(0) { $0 + $1.body.utf8.count } }
        let currentPath = request?.id == id && request?.revision == detail.revision ? selectedFile?.path : selectedPath
        apply(ReviewSnapshot(request: detail, files: loadedFiles, discussions: loadedDiscussions, anchorIndex: anchorIndex,
                             fetchedAt: .now, byteCount: byteCount, selectedPath: currentPath))
    }

    private func loadDiscussions(_ provider: any HostedReviewProvider, detail: HostedReviewRequest, token: UUID) async throws -> [HostedDiscussion] {
        let loaded = try await provider.discussions(afterDetail: detail)
        guard isCurrent(token) else { throw CancellationError() }
        if discussions != loaded { discussions = loaded }
        if !discussionsReady { discussionsReady = true }
        return loaded
    }

    private func showFiles(_ loaded: [HostedReviewFile], selectedPath: String?) {
        if files != loaded { files = loaded }
        let next = loaded.first { $0.path == (selectedFile?.path ?? selectedPath) } ?? loaded.first
        if selectedFile != next { selectedFile = next }
        if !filesReady { filesReady = true }
    }

    private func apply(_ snapshot: ReviewSnapshot) {
        cachedSnapshots.removeAll { $0.request.id == snapshot.request.id }
        activeSnapshot = snapshot
        if request != snapshot.request { request = snapshot.request }
        agentReview.use(privateReviewKey)
        if snapshot.request.state != .open { agentReview.cancel() }
        if files != snapshot.files { files = snapshot.files }
        if discussions != snapshot.discussions { discussions = snapshot.discussions }
        let selected = snapshot.files.first(where: { $0.path == snapshot.selectedPath }) ?? snapshot.files.first
        if selectedFile != selected { selectedFile = selected }
        if !filesReady { filesReady = true }
        if !discussionsReady { discussionsReady = true }
        if var list = cachedLists[state] { list.selectedID = snapshot.request.id; cachedLists[state] = list }
    }

    private func rememberSelection() {
        guard var snapshot = activeSnapshot else { return }
        snapshot.selectedPath = selectedFile?.path
        cachedSnapshots.removeAll { $0.request.id == snapshot.request.id }
        // The active request may be large; avoid retaining a second large review
        // when navigating elsewhere. The cache is memory-only and never serialized.
        let byteLimit = 16 * 1024 * 1024
        guard snapshot.byteCount <= byteLimit else { return }
        cachedSnapshots.append(snapshot)
        while cachedSnapshots.count > 4 || cachedSnapshots.reduce(0, { $0 + $1.byteCount }) > byteLimit {
            cachedSnapshots.removeFirst()
        }
    }

    private func reloadAfterWrite(_ id: Int) async {
        cachedLists = [:]
        cachedSnapshots.removeAll { $0.request.id == id }
        let token = UUID()
        generation = token
        defer { if generation == token { pendingDetailsID = nil } }
        do {
            try await loadList(token: token, preserveSelection: false, preferredID: id)
        } catch {
            report("\(notice ?? "Action completed.") Refresh failed. \(error.localizedDescription)", failed: true)
        }
    }

    private func clearContext(cancelPendingRead: Bool = true) {
        if cancelPendingRead { cancelRead() }
        provider = nil; requests = []; capabilities = nil; hasMore = false; page = 1
        cachedSnapshots = []
        cachedLists = [:]
        draftTitle = ""; draftDescription = ""; draftRevision = nil
        agentReview.use("")
        clearSelection()
    }

    private func clearSelection() {
        agentReview.use("")
        activeSnapshot = nil
        if filesReady { filesReady = false }
        if discussionsReady { discussionsReady = false }
        request = nil; files = []; discussions = []; selectedFile = nil; comment = ""; anchor = nil; replyingTo = nil
    }

    private func isCurrent(_ token: UUID) -> Bool { generation == token && !Task.isCancelled }
    private func report(_ message: String, failed: Bool = false) { notice = message; self.failed = failed }
}
