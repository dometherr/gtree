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

    init(directory: URL, git: GitService, service: HostingAccountService, agentConnection: AgentConnectionStatus? = nil) {
        self.agentReview = PrivateAgentReview(connection: agentConnection)
        self.directory = directory
        self.git = git
        self.service = service
    }

    var connected: Bool { provider != nil }
    var providerTitle: String { remote?.provider.title ?? "Hosting" }
    var requestName: String { remote?.provider.requestName ?? "Review request" }
    var canRunAIReview: Bool { request?.state == .open && request?.revision != nil && !loading && !writing }
    var canApprove: Bool {
        guard let request, let account, request.state == .open, request.revision != nil, !loading, !writing else { return false }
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
        else if connected && (requests.isEmpty || request == nil) { refresh() }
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
            if self.provider != nil { try await self.loadList(token: token, preserveSelection: true) }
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

    func startSample() {
        guard !writing else { return }
        clearContext()
        let demo = SampleReviewProvider()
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
        guard !writing, state != value else { return }
        state = value
        clearSelection()
        refresh()
    }

    func refresh() {
        guard !writing, provider != nil else { return }
        performRead { token in try await self.loadList(token: token, preserveSelection: true) }
    }

    func more() {
        guard !writing, !loading, let provider, hasMore else { return }
        performRead { token in
            let next = try await provider.list(state: self.state, page: self.page + 1)
            guard self.isCurrent(token) else { return }
            self.page += 1
            self.requests += next.requests.filter { candidate in !self.requests.contains { $0.id == candidate.id } }
            self.hasMore = next.hasMore
        }
    }

    func select(_ item: HostedReviewRequest) {
        guard !writing else { return }
        clearSelection()
        performRead { token in try await self.loadDetails(item.id, token: token) }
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
        guard let provider, let request, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let body = comment, line = anchor, thread = replyingTo
        performWrite {
            if let thread { try await provider.reply(request, discussion: thread, body: body) }
            else { try await provider.comment(request, body: body, anchor: line) }
            self.comment = ""; self.anchor = nil; self.replyingTo = nil
            self.report(self.sample ? "Comment added to the local sample." : "Comment published.")
            await self.reloadAfterWrite(request.id)
        }
    }

    func resolve(_ thread: HostedDiscussion, resolved: Bool) {
        guard let provider, let request else { return }
        performWrite {
            try await provider.resolve(request, discussion: thread, resolved: resolved)
            self.report(resolved ? "Discussion resolved." : "Discussion reopened.")
            await self.reloadAfterWrite(request.id)
        }
    }

    func submitReview(_ decision: HostedReviewDecision, body: String) {
        guard let provider, let request else { return }
        performWrite {
            try await provider.review(request, decision: decision, body: body)
            self.report("Review submitted.")
            await self.reloadAfterWrite(request.id)
        }
    }

    func merge(_ method: HostedMergeMethod, refreshLocal: @escaping (String) -> Void) {
        guard let provider, let request else { return }
        performWrite {
            try await provider.merge(request, method: method)
            self.state = .merged
            self.report("\(self.requestName) merged.")
            if !self.sample { refreshLocal(provider.repository.remote) }
            await self.reloadAfterWrite(request.id)
        }
    }

    func reviewContext(scope: AgentScope, selectedLineIDs: Set<Int> = []) async throws -> AgentReviewContext {
        guard canRunAIReview, let revision = request?.revision else { throw AgentReviewFailure.noReviewableContent }
        switch scope {
        case .changedFiles: return try AgentReviewContext.fromHosted(revision: revision.head, files: files)
        case .currentFile: return try AgentReviewContext.fromHosted(revision: revision.head, files: selectedFile.map { [$0] } ?? [])
        case .selectedLines:
            guard let file = selectedFile else { throw AgentReviewFailure.noReviewableContent }
            let selected = file.lines.filter { selectedLineIDs.contains($0.id) && ($0.oldNumber != nil || $0.newNumber != nil) }
            guard !selected.isEmpty else { throw AgentReviewFailure.noReviewableContent }
            let text = selected.map { line in
                let old = line.oldNumber.map(String.init) ?? "—"
                let new = line.newNumber.map(String.init) ?? "—"
                return "old \(old) | new \(new) | \(line.clipboardText)"
            }.joined(separator: "\n")
            return try AgentReviewContext(revision: revision.head, files: [AgentReviewFile(path: file.path, content: text)])
        case .repository:
            if sample { return try AgentReviewContext.fromHosted(revision: revision.head, files: files) }
            return try await git.agentRepositoryContext(directory, revision: revision.head)
        }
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

    private func performRead(_ operation: @escaping (UUID) async throws -> Void) {
        readTask?.cancel()
        let token = UUID()
        generation = token
        loading = true
        notice = nil
        readTask = Task {
            defer { if generation == token { loading = false; readTask = nil } }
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

    private func loadList(token: UUID, preserveSelection: Bool) async throws {
        guard let provider else { return }
        let oldID = preserveSelection ? request?.id : nil
        async let first = provider.list(state: state, page: 1)
        async let options = provider.capabilities()
        let (result, available) = try await (first, options)
        guard isCurrent(token) else { return }
        requests = result.requests; hasMore = result.hasMore; page = 1; capabilities = available
        if let id = oldID, requests.contains(where: { $0.id == id }) { try await loadDetails(id, token: token) }
        else if let first = requests.first { try await loadDetails(first.id, token: token) }
        else { clearSelection() }
    }

    private func loadDetails(_ id: Int, token: UUID) async throws {
        guard let provider else { return }
        let selectedPath = selectedFile?.path
        let detail = try await provider.detail(id)
        guard isCurrent(token) else { return }
        if request?.id != detail.id || request?.revision != detail.revision {
            anchor = nil; replyingTo = nil; files = []; discussions = []; selectedFile = nil
        }
        request = detail
        agentReview.use(privateReviewKey)
        if detail.state != .open { agentReview.cancel() }
        guard detail.revision != nil else { files = []; discussions = []; selectedFile = nil; return }
        async let files = provider.files(detail)
        async let discussions = provider.discussions(detail)
        let (loadedFiles, loadedDiscussions) = try await (files, discussions)
        guard isCurrent(token) else { return }
        self.files = loadedFiles
        self.discussions = loadedDiscussions
        selectedFile = loadedFiles.first(where: { $0.path == selectedPath }) ?? loadedFiles.first
    }

    private func reloadAfterWrite(_ id: Int) async {
        let token = UUID()
        generation = token
        do {
            try await loadList(token: token, preserveSelection: false)
            if request?.id != id { try await loadDetails(id, token: token) }
        } catch {
            report("\(notice ?? "Action completed.") Refresh failed. \(error.localizedDescription)", failed: true)
        }
    }

    private func clearContext(cancelPendingRead: Bool = true) {
        if cancelPendingRead { cancelRead() }
        provider = nil; requests = []; capabilities = nil; hasMore = false; page = 1
        draftTitle = ""; draftDescription = ""; draftRevision = nil
        agentReview.use("")
        clearSelection()
    }

    private func clearSelection() {
        agentReview.use("")
        request = nil; files = []; discussions = []; selectedFile = nil; comment = ""; anchor = nil; replyingTo = nil
    }

    private func isCurrent(_ token: UUID) -> Bool { generation == token && !Task.isCancelled }
    private func report(_ message: String, failed: Bool = false) { notice = message; self.failed = failed }
}
