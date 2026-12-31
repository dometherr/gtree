import SwiftUI
import GtreeCore
import AppKit
import Combine

enum WorkspaceTab: String {
    case history = "History", changes = "Changes", files = "Files", compare = "Compare", branchGraph = "Branch Graph", reviews = "Reviews", activity = "Activity"
    static let sidebarTabs: [Self] = [.history, .changes, .files, .compare, .reviews, .activity]

    var icon: String {
        switch self { case .history: "point.3.connected.trianglepath.dotted"; case .changes: "square.stack"; case .files: "folder"; case .compare: "arrow.left.arrow.right"; case .branchGraph: "point.topleft.down.curvedto.point.bottomright.up"; case .reviews: "arrow.triangle.branch"; case .activity: "terminal" }
    }
}

struct ActivityEntry: Identifiable {
    let id = UUID()
    let command: String
    let output: String
    let date = Date()
    let success: Bool
}

struct Prompt: Identifiable {
    let id = UUID()
    let title: String
    let description: String
    let placeholder: String
    let button: String
    var options: [String] = []
    var confirms = false
    var requiredValue: String? = nil
    var destructive = false
    let execute: (String) -> Void
}

struct BranchPrompt: Identifiable {
    let id = UUID()
    let selected: Commit?
    let headID: String?
    let headSubject: String
    let execute: (String, String?) -> Void
}
struct RepositoryTab: Identifiable, Equatable {
    let path: URL
    let name: String
    var id: String { path.path }
}

enum RepositoryTabCloseAction: String, CaseIterable {
    case close = "Close Tab"
    case right = "Close Tabs to the Right"
    case others = "Close Other Tabs"

    func targets(in tabs: [RepositoryTab], clicked: RepositoryTab) -> [RepositoryTab] {
        guard let index = tabs.firstIndex(of: clicked) else { return [] }
        switch self {
        case .close: return [clicked]
        case .right: return Array(tabs.dropFirst(index + 1))
        case .others: return tabs.filter { $0 != clicked }
        }
    }
}

struct RepositorySession {
    let repository: Repository
    let tab: WorkspaceTab
    let commit: Commit?
    let commitDetail: CommitDetail?
    let file: SelectedFile?
    let commitFile: CommitFile?
    let diff: String
    let fileContents: String?
    let query: String
    let ref: Ref?
    let message: String
    let activity: [ActivityEntry]
}

struct SelectedFile: Equatable {
    let change: Change
    let staged: Bool
}

enum RebaseHistoryFeedback {
    case checking
    case blocked(String, reviewChanges: Bool)
}

@MainActor
final class WorkspaceModel: ObservableObject {
    let git = GitService()
    let conflictWindows = ConflictResolverWindows()
    let rebasePlannerWindow = RebasePlannerWindow()
    let hosting = HostingAccountService()
    let agentConnection = AgentConnectionStatus()
    lazy var setupAgent = PrivateAgentReview(connection: agentConnection)
    @Published var repo: Repository? {
        didSet {
            if oldValue?.path != repo?.path {
                clearRebaseCheck()
                operationReviewRequest = nil
                localReviewResult = nil
                localReviewNavigation = nil
            } else if oldValue?.changes != repo?.changes || oldValue?.headCommit != repo?.headCommit ||
                        oldValue?.branch != repo?.branch {
                markLocalReviewStale()
            }
        }
    }
    @Published private(set) var localReviewResult: LocalReviewResult?
    @Published private(set) var localReviewNavigation: LocalReviewResult.Navigation?
    @Published var showingWelcome = false
    @Published var showingRepositoryPicker = false
    @Published private(set) var repositoryTabs: [RepositoryTab] = []
    @Published private(set) var recentRepositories = RecentRepositoryHistory(data: UserDefaults.standard.data(forKey: "recentRepositoriesV1"))
    @Published var sidebarVisible = true
    @Published var overviewVisible = true
    @Published var commitFile: CommitFile?
    @Published var previewLoading = false
    @Published var fileContents: String?
    @Published var fileContentsError: String?
    private var sessions: [String: RepositorySession] = [:]
    private var reviewSessions: [URL: HostedReviewModel] = [:]
    private var historyPresentations: [URL: HistoryPresentation] = [:]
    let workingFilesRefreshed = PassthroughSubject<URL, Never>()
    private var branchFileSessions: [URL: BranchFileSession] = [:]
    private var lastWorkingFiles: [String: SelectedFile] = [:]
    private var previewGeneration = UUID()
    private var fileContentsGeneration = UUID()
    private var fileContentsLoading = false
    private var historyLimits: [String: Int] = [:]
    private var automaticRefreshRunning = false
    private var refreshRequestedOnSwitch = false
    private var repositoryGeneration = UUID()
    private var drafts: [String: String] = UserDefaults.standard.dictionary(forKey: "commitDrafts") as? [String: String] ?? [:]
    @Published var tab: WorkspaceTab = .history {
        didSet { if oldValue != tab { clearRebaseCheck() } }
    }
    @Published private(set) var rebaseFeedback: RebaseHistoryFeedback?
    private var rebaseCheck: Task<Void, Never>?
    @Published private var comparisonSelections: [URL: BranchComparisonSelection] = [:]
    @Published var commit: Commit?
    @Published var commitDetail: CommitDetail?
    @Published var selectedFile: SelectedFile?
    @Published var diff = ""
    @Published var query = ""
    @Published var ref: Ref?
    @Published var message = "" {
        didSet {
            guard let path = repo?.path.path else { return }
            if message.isEmpty { drafts.removeValue(forKey: path) } else { drafts[path] = message }
            UserDefaults.standard.set(drafts, forKey: "commitDrafts")
        }
    }
    @Published var busy = false {
        didSet { if busy { clearRebaseCheck() } }
    }
    @Published var activity: [ActivityEntry] = []
    @Published var notice: String?
    @Published var noticeError = false
    @Published private(set) var operationReviewRequest: UUID?
    @Published var prompt: Prompt?
    @Published var branchPrompt: BranchPrompt?
    @Published var palette = false
    @Published var inspectorVisible = true
    private var noticeTask: Task<Void, Never>?

    func historyPresentation(for repository: Repository) -> HistoryPresentation {
        let referenceCommit = ref.map { selected in
            repository.refs.first { $0.id == selected.id }?.commit ?? selected.commit
        }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = historyPresentations[repository.path],
           cached.matches(commits: repository.commits, referenceCommit: referenceCommit, query: term) {
            return cached
        }
        let presentation = HistoryPresentation(commits: repository.commits, referenceCommit: referenceCommit, query: term)
        historyPresentations[repository.path] = presentation
        return presentation
    }

    func branchFileSession(for snapshot: BranchSnapshot) -> BranchFileSession? {
        guard let cached = branchFileSessions[snapshot.repository], cached.snapshot.sharesHistory(with: snapshot) else { return nil }
        return cached
    }

    func saveBranchFileSession(_ session: BranchFileSession) {
        let path = session.snapshot.repository
        guard repositoryTabs.contains(where: { $0.path == path }) else { return }
        branchFileSessions[path] = session
    }

    func start() async {
        guard repo == nil, repositoryTabs.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        let defaults = UserDefaults.standard
        let saved = defaults.stringArray(forKey: "repositoryTabs") ?? defaults.string(forKey: "lastRepository").map { [$0] } ?? []
        for path in saved {
            if let url = try? await git.repository(URL(fileURLWithPath: path)),
               let repository = try? await git.overview(url) {
                install(repository, activate: false)
            }
        }
        if let path = defaults.string(forKey: "lastRepository"), let tab = repositoryTabs.first(where: { $0.id == path }) {
            activate(tab)
        } else if let tab = repositoryTabs.first {
            activate(tab)
        }
    }

    private func saveSession() {
        guard let repo else { return }
        sessions[repo.path.path] = RepositorySession(repository: repo, tab: tab, commit: commit,
            commitDetail: commitDetail, file: selectedFile, commitFile: commitFile, diff: diff,
            fileContents: fileContents, query: query, ref: ref,
            message: message, activity: activity)
    }

    private func persistTabs() {
        UserDefaults.standard.set(repositoryTabs.map(\.id), forKey: "repositoryTabs")
        UserDefaults.standard.set(repo?.path.path, forKey: "lastRepository")
    }

    private func install(_ repository: Repository, activate shouldActivate: Bool = true) {
        let entry = RepositoryTab(path: repository.path, name: repository.name)
        recordRecent(entry)
        if !repositoryTabs.contains(entry) { repositoryTabs.append(entry) }
        if sessions[entry.id] == nil {
            sessions[entry.id] = RepositorySession(repository: repository, tab: .history, commit: nil,
                commitDetail: nil, file: nil, commitFile: nil, diff: "", fileContents: nil,
                query: "", ref: nil, message: drafts[entry.id] ?? "", activity: [])
        }
        if shouldActivate { activate(entry) }
    }

    private func activate(_ entry: RepositoryTab) {
        showingWelcome = false
        recordRecent(entry)
        if repo?.path == entry.path { return }
        saveSession()
        guard let session = sessions[entry.id] else { return }
        repositoryGeneration = UUID()
        invalidatePreview()
        repo = session.repository; tab = session.tab; commit = session.commit; commitDetail = session.commitDetail
        selectedFile = session.file; diff = session.diff; query = session.query; ref = session.ref
        fileContents = session.fileContents
        message = session.message; activity = session.activity; commitFile = session.commitFile
        if diff.isEmpty, tab == .changes {
            if let selectedFile { selectFile(selectedFile.change, staged: selectedFile.staged) }
            else if let commitFile { selectCommitFile(commitFile) }
        }
        if let commit, commitDetail == nil { loadCommitDetail(commit, at: entry.path) }
        persistTabs()
    }

    func switchRepository(_ entry: RepositoryTab) {
        guard !busy else { return }
        showingWelcome = false
        guard repo?.path != entry.path else { return }
        activate(entry)
        refreshRequestedOnSwitch = true
        Task { await refreshIfIdle() }
    }

    func closeRepository(_ entry: RepositoryTab) {
        closeRepositories(.close, clicked: entry)
    }

    func closeRepositories(_ action: RepositoryTabCloseAction, clicked entry: RepositoryTab) {
        guard !busy else { return }
        let targets = action.targets(in: repositoryTabs, clicked: entry)
        guard !targets.isEmpty else { return }
        let closing = Set(targets.map(\.id))
        let activeIndex = repositoryTabs.firstIndex { $0.path == repo?.path }
        let tabs = repositoryTabs
        repositoryTabs.removeAll { closing.contains($0.id) }
        if let activeIndex, closing.contains(tabs[activeIndex].id) {
            let replacement = tabs.dropFirst(activeIndex + 1).first { !closing.contains($0.id) }
                ?? repositoryTabs.last
            if let replacement {
                activate(replacement)
            } else {
                repositoryGeneration = UUID()
                repo = nil
                resetSelection()
                activity = []
            }
        }
        for target in targets {
            sessions.removeValue(forKey: target.id)
            reviewSessions.removeValue(forKey: target.path)?.cancelRead()
            historyPresentations.removeValue(forKey: target.path)
            branchFileSessions.removeValue(forKey: target.path)
            comparisonSelections.removeValue(forKey: target.path)
            lastWorkingFiles.removeValue(forKey: target.id)
            historyLimits.removeValue(forKey: target.id)
        }
        persistTabs()
    }

    func chooseRepository() {
        guard !busy else { return }
        showingRepositoryPicker = true
    }

    var repositoryPickerStart: URL {
        repo?.path.deletingLastPathComponent() ?? recentRepositories.entries.first?.path.deletingLastPathComponent()
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    func openDemo() {
        guard !busy else { return }
        Task {
            busy = true
            defer { busy = false }
            do {
                let url = try await git.demo()
                install(try await git.overview(url))
            } catch { show(error.localizedDescription, error: true) }
        }
    }

    func open(_ url: URL) { openRepositories([url]) }

    func openRecent(_ entry: RecentRepository) { openRepositories([entry.path]) }

    func clearRecentRepositories() {
        recentRepositories.clear()
        persistRecentRepositories()
    }

    private func recordRecent(_ entry: RepositoryTab) {
        if recentRepositories.entries.first?.id == entry.id && recentRepositories.entries.first?.name == entry.name { return }
        recentRepositories.record(path: entry.path, name: entry.name)
        persistRecentRepositories()
    }

    private func persistRecentRepositories() {
        UserDefaults.standard.set(recentRepositories.encoded(), forKey: "recentRepositoriesV1")
    }

    func openRepositories(_ urls: [URL]) {
        guard !busy else { return }
        Task {
            busy = true
            defer { busy = false }
            var errors: [String] = []
            for url in urls {
                do {
                    let canonical = try await git.repository(url)
                    if let existing = repositoryTabs.first(where: { $0.path == canonical }) {
                        activate(existing)
                    } else {
                        install(try await git.overview(canonical))
                    }
                } catch { errors.append("\(url.lastPathComponent): \(error.localizedDescription)") }
            }
            if !errors.isEmpty { show(errors.joined(separator: "\n"), error: true) }
        }
    }

    private func resetSelection() {
        tab = .history; commit = nil; commitDetail = nil; selectedFile = nil
        query = ""; ref = nil; message = ""; commitFile = nil
        invalidatePreview()
    }

    private func invalidateFileContents() {
        fileContentsGeneration = UUID()
        fileContentsLoading = false
        fileContents = nil
        fileContentsError = nil
    }

    private func invalidatePreview() {
        previewGeneration = UUID()
        previewLoading = false
        diff = ""
        invalidateFileContents()
    }

    func loadMoreHistory() {
        guard let repo, repo.hasMoreCommits, !busy else { return }
        historyLimits[repo.path.path] = (historyLimits[repo.path.path] ?? 180) + 180
        refresh()
    }

    func refreshIfIdle() async {
        guard NSApp.isActive, !busy, !automaticRefreshRunning, !previewLoading,
              prompt == nil, !palette, let path = repo?.path else { return }
        automaticRefreshRunning = true
        refreshRequestedOnSwitch = false
        let activeGeneration = repositoryGeneration
        defer {
            automaticRefreshRunning = false
            if refreshRequestedOnSwitch {
                Task { await refreshIfIdle() }
            }
        }
        do {
            let updated = try await git.overview(path, historyLimit: historyLimits[path.path] ?? 180)
            guard repositoryGeneration == activeGeneration, repo?.path == path, !busy else { return }
            if updated != repo { repo = updated }
            workingFilesRefreshed.send(path)
            if let commit, !updated.commits.contains(where: { $0.id == commit.id }) { selectWorktree() }
            if let selected = selectedFile, !previewLoading {
                let generation = previewGeneration
                if let current = updated.changes.first(where: { $0.path == selected.change.path }),
                    selected.staged ? current.isStaged : current.isUnstaged {
                    let latest = try await git.fileDiff(path, current, staged: selected.staged)
                    guard repositoryGeneration == activeGeneration, repo?.path == path,
                          previewGeneration == generation, selectedFile == selected, !busy else { return }
                    if current != selected.change { selectedFile = SelectedFile(change: current, staged: selected.staged) }
                    if latest != diff {
                        invalidateFileContents()
                        diff = latest
                    }
                } else if previewGeneration == generation { updateSelectedFile(selected) }
            }
        } catch { /* Manual refresh shows repository errors; silent polling avoids interrupting editing. */ }
    }

    func refresh() {
        guard let path = repo?.path, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await refreshRepository(path)
            } catch { show(error.localizedDescription, error: true) }
        }
    }

    func openRebasePlanner(from base: String, in path: URL, workspace: NSWindow?,
                           replacing replacement: RebasePlannerWindow.DraftReplacement? = nil) {
        guard tab == .history else { return }
        openRebaseContext(in: path, base: base, workspace: workspace, replacing: replacement)
    }

    func reviewOperation(in path: URL, workspace: NSWindow? = nil) {
        openRebaseContext(in: path, base: nil, workspace: workspace)
    }

    func clearRebaseCheck() {
        rebaseCheck?.cancel()
        rebaseCheck = nil
        if rebaseFeedback != nil { rebaseFeedback = nil }
    }

    func reviewChangesForRebase() {
        guard case .blocked(_, true) = rebaseFeedback, tab == .history else { return }
        navigate(.changes)
        refresh()
    }

    func consumeOperationReview(_ request: UUID, in path: URL) -> Bool {
        guard operationReviewRequest == request, repo?.path == path else { return false }
        operationReviewRequest = nil
        return true
    }

    private func openRebaseContext(in path: URL, base: String?, workspace: NSWindow?,
                                   replacing replacement: RebasePlannerWindow.DraftReplacement? = nil) {
        guard repo?.path == path, !busy else { return }
        clearRebaseCheck()
        repositoryGeneration = UUID()
        if base != nil { rebaseFeedback = .checking }
        rebaseCheck = Task { [weak workspace] in
            defer {
                if !Task.isCancelled {
                    rebaseCheck = nil
                    if case .checking = rebaseFeedback { rebaseFeedback = nil }
                }
            }
            do {
                let plan: InteractiveRebasePlan?
                if let base {
                    do {
                        plan = try await git.interactiveRebasePlan(path, base: base)
                    } catch InteractiveRebasePlanningError.operationInProgress(_) {
                        plan = nil
                    }
                } else {
                    plan = nil
                }
                try Task.checkCancellation()
                guard repo?.path == path, !busy else { return }
                if let plan {
                    guard plan.repository.path == path.path else {
                        rebaseFeedback = .blocked("The worktree location changed. Reopen the repository before planning a rebase.",
                                                  reviewChanges: false)
                        return
                    }
                    if !matchesRebasePlan(plan) {
                        let updated = try await rebaseOverview(path)
                        if updated.operation != nil {
                            presentOperationReview(at: workspace)
                            return
                        }
                        guard updated.changes.isEmpty else { throw InteractiveRebasePlanningError.dirtyWorktree }
                        guard matchesRebasePlan(plan) else {
                            rebaseFeedback = .blocked("The branch tip changed. Choose a base commit again.", reviewChanges: false)
                            return
                        }
                    }
                    rebasePlannerWindow.open(model: self, repository: path, plan: plan, workspace: workspace,
                                             replacing: replacement)
                } else {
                    let updated = try await rebaseOverview(path)
                    guard updated.operation != nil else {
                        let message = "The Git operation has ended. Choose a base commit in History to plan a new rebase."
                        if tab == .history { rebaseFeedback = .blocked(message, reviewChanges: false) }
                        else { show(message) }
                        return
                    }
                    presentOperationReview(at: workspace)
                }
            } catch {
                guard !Task.isCancelled, repo?.path == path else { return }
                if base != nil {
                    let reason = error as? InteractiveRebasePlanningError
                    rebaseFeedback = .blocked(error.localizedDescription, reviewChanges: reason == .dirtyWorktree)
                    if replacement != nil { rebasePlannerWindow.returnToWorkspace(at: workspace) }
                } else {
                    show(error.localizedDescription, error: true)
                }
            }
        }
    }

    private func matchesRebasePlan(_ plan: InteractiveRebasePlan) -> Bool {
        guard let repo else { return false }
        return repo.headCommit == plan.head && repo.branch == plan.branch && repo.changes.isEmpty && repo.operation == nil
    }

    private func rebaseOverview(_ path: URL) async throws -> Repository {
        let updated = try await git.overview(path, historyLimit: historyLimits[path.path] ?? 180)
        try Task.checkCancellation()
        guard repo?.path == path, updated.path == path, !busy else { throw CancellationError() }
        applyRepositoryRefresh(updated)
        try Task.checkCancellation()
        return updated
    }

    private func presentOperationReview(at workspace: NSWindow?) {
        clearRebaseCheck()
        navigate(.history)
        rebasePlannerWindow.returnToWorkspace(at: workspace)
        operationReviewRequest = UUID()
    }

    func resolveConflict(in path: URL, snapshot: ConflictSnapshot, text: String?) async throws -> ConflictResolutionOutcome {
        guard repo?.path == path, !busy else {
            throw ConflictResolverError.inactiveWorktree
        }
        busy = true
        repositoryGeneration = UUID()
        defer { busy = false }
        let outcome: Result<ConflictResolutionOutcome, Error>
        do {
            outcome = .success(try await git.resolveConflict(path, snapshot: snapshot, text: text))
        } catch {
            outcome = .failure(error)
        }
        do {
            try await refreshRepository(path)
        } catch {
            show("Could not refresh the worktree. Refresh to check the latest Git state.", error: true)
        }
        return try outcome.get()
    }

    private func refreshRepository(_ path: URL) async throws {
        let updated = try await git.overview(path, historyLimit: historyLimits[path.path] ?? 180)
        guard repo?.path == path else { return }
        applyRepositoryRefresh(updated)
        workingFilesRefreshed.send(path)
    }

    private func applyRepositoryRefresh(_ updated: Repository) {
        repo = updated
        if let commit, !updated.commits.contains(where: { $0.id == commit.id }) { selectWorktree() }
        else if let selectedFile { updateSelectedFile(selectedFile) }
    }

    func select(_ item: Commit) {
        guard let path = repo?.path else { return }
        invalidatePreview()
        tab = .history; commit = item; selectedFile = nil; commitDetail = nil; commitFile = nil
        inspectorVisible = true
        loadCommitDetail(item, at: path)
    }

    private func loadCommitDetail(_ item: Commit, at path: URL) {
        Task {
            do {
                let details = try await git.detail(path, item.id)
                if repo?.path == path && commit?.id == item.id { commitDetail = details }
            } catch { if repo?.path == path && commit?.id == item.id { show(error.localizedDescription, error: true) } }
        }
    }

    func selectWorktree() {
        invalidatePreview()
        commit = nil; commitDetail = nil; selectedFile = nil; commitFile = nil; inspectorVisible = true
    }

    func openBranchGraph() {
        guard tab == .history else { return }
        tab = .branchGraph
    }

    func navigate(_ destination: WorkspaceTab) {
        if tab == .branchGraph, destination == .history {
            tab = .history
            return
        }
        if destination == tab {
            switch destination {
            case .history where ref == nil && query.isEmpty: return
            case .changes where selectedFile != nil: return
            case .files, .reviews, .compare, .branchGraph, .activity: return
            default: break
            }
        }
        tab = destination
        if destination == .history {
            ref = nil; query = ""; selectedFile = nil; commitFile = nil
            invalidatePreview()
        }
        if destination == .changes { selectWorktree(); restoreWorkingFile() }
        if destination == .files || destination == .activity || destination == .reviews || destination == .compare { clearChangePreview() }
    }

    func comparisonSelection(for repository: Repository, branches: [Ref]) -> BranchComparisonSelection {
        (comparisonSelections[repository.path] ?? BranchComparisonSelection())
            .resolved(in: branches, checkedOutBranch: repository.branch)
    }

    func updateComparisonSelection(in path: URL, _ update: (inout BranchComparisonSelection) -> Void) {
        guard let repo, repo.path == path else { return }
        let available = Set(BranchComparisonSelection.branches(in: repo).map(\.id))
        var selection = comparisonSelections[path] ?? BranchComparisonSelection()
        update(&selection)
        if let id = selection.sourceID, !available.contains(id) { selection.sourceID = nil }
        if let id = selection.targetID, !available.contains(id) { selection.targetID = nil }
        if selection != comparisonSelections[path] { comparisonSelections[path] = selection }
    }

    func compareBranch(_ reference: Ref) {
        guard let repository = repo,
              BranchComparisonSelection.branches(in: repository).contains(where: { $0.id == reference.id }) else { return }
        updateComparisonSelection(in: repository.path) { $0.selectSource(reference.id) }
        navigate(.compare)
    }

    func reviewSession(for path: URL) -> HostedReviewModel {
        if let existing = reviewSessions[path] { return existing }
        let session = HostedReviewModel(directory: path, git: git, service: hosting, agentConnection: agentConnection)
        reviewSessions[path] = session
        return session
    }

    func hostingAccountsChanged(_ accounts: [HostingAccount]) {
        for session in reviewSessions.values { session.updateAccounts(accounts) }
        if tab == .reviews, let path = repo?.path {
            reviewSession(for: path).refreshConnections(knownAccounts: accounts)
        }
    }

    func browseFiles(at reference: Ref? = nil) {
        ref = reference
        tab = .files
        clearChangePreview()
    }

    private func clearChangePreview() {
        invalidatePreview()
        selectedFile = nil; commit = nil; commitDetail = nil; commitFile = nil
    }

    private func restoreWorkingFile() {
        guard let repo else { return }
        let previous = lastWorkingFiles[repo.path.path]
        let change = repo.changes.first(where: { $0.path == previous?.change.path }) ?? repo.changes.first
        guard let change else { return }
        let staged = previous?.change.path == change.path && previous?.staged == true ? change.isStaged : !change.isUnstaged && change.isStaged
        selectFile(change, staged: staged)
    }

    func filter(_ reference: Ref) {
        ref = reference; query = ""
        if tab != .files { clearChangePreview(); tab = .history }
    }

    func acceptLocalReview(_ result: LocalReviewResult) {
        guard repo?.path == result.repository, tab == .changes else { return }
        localReviewNavigation = nil
        localReviewResult = result
    }

    func monitorLocalReview() async {
        guard let result = localReviewResult, !result.stale else { return }
        // Keep checking other reviewed files even when the inspector is hidden.
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard localReviewResult?.id == result.id, localReviewResult?.stale == false else { return }
            guard NSApp.isActive, tab == .changes, !busy else { continue }
            await revalidateLocalReview(id: result.id)
        }
    }

    func revalidateLocalReview(id: UUID) async {
        guard let result = localReviewResult, result.id == id, !result.stale, repo?.path == result.repository else { return }
        let latest = try? await git.localReviewContext(result.repository)
        guard !Task.isCancelled else { return }
        if latest != result.context { markLocalReviewStale(id: id) }
    }

    func markLocalReviewStale(id: UUID? = nil) {
        guard var result = localReviewResult, !result.stale, id == nil || id == result.id else { return }
        result.stale = true
        localReviewNavigation = nil
        localReviewResult = result
    }

    func openLocalFinding(_ finding: LocalReviewResult.Finding) {
        guard let result = localReviewResult, !result.stale, result.repository == repo?.path,
              result.findings.contains(where: { $0.id == finding.id }) else { return }
        let staged = finding.file.layer == .staged
        guard let change = repo?.changes.first(where: { $0.path == finding.file.path }),
              staged ? change.isStaged : change.isUnstaged,
              LocalReviewFile(change, staged: staged) == finding.file else {
            markLocalReviewStale()
            return
        }
        if selectedFile != SelectedFile(change: change, staged: staged) { selectFile(change, staged: staged) }
        localReviewNavigation = LocalReviewResult.Navigation(finding: finding)
    }

    func selectFile(_ file: Change, staged: Bool) {
        guard let path = repo?.path else { return }
        let selection = SelectedFile(change: file, staged: staged)
        lastWorkingFiles[path.path] = selection
        invalidatePreview()
        selectedFile = selection; tab = .changes; commit = nil; commitDetail = nil; commitFile = nil
        previewLoading = true
        let generation = previewGeneration
        Task {
            do {
                let patch = try await git.fileDiff(path, file, staged: staged)
                if repo?.path == path && previewGeneration == generation { diff = patch; previewLoading = false }
            } catch {
                guard previewGeneration == generation else { return }
                previewLoading = false
                // The repository can change between selecting a row and loading its patch.
                if let updated = try? await git.overview(path, historyLimit: historyLimits[path.path] ?? 180),
                   repo?.path == path, previewGeneration == generation, !busy {
                    repo = updated
                    if !updated.changes.contains(where: { $0.path == file.path }) { closePreview() }
                }
                if repo?.path == path && previewGeneration == generation { show(error.localizedDescription, error: true) }
            }
        }
    }

    func selectCommitFile(_ file: CommitFile) {
        guard let path = repo?.path, let commit else { return }
        invalidatePreview()
        commitFile = file; selectedFile = nil; tab = .changes; previewLoading = true
        let generation = previewGeneration
        Task {
            do {
                let patch = try await git.commitFileDiff(path, commit.id, file.path, original: file.original)
                if repo?.path == path && previewGeneration == generation { diff = patch; previewLoading = false }
            } catch {
                if previewGeneration == generation { previewLoading = false; show(error.localizedDescription, error: true) }
            }
        }
    }

    func loadFileContents() {
        guard fileContents == nil, !fileContentsLoading, !previewLoading,
              let path = repo?.path, let filePath = selectedFile?.change.path ?? commitFile?.path else { return }
        let generation = fileContentsGeneration, staged = selectedFile?.staged ?? false
        let commitId = commitFile == nil ? nil : commit?.id
        fileContentsLoading = true; fileContentsError = nil
        Task {
            defer { if fileContentsGeneration == generation { fileContentsLoading = false } }
            do {
                let content = try await git.fileContents(path, path: filePath, staged: staged, commit: commitId)
                if repo?.path == path && fileContentsGeneration == generation { fileContents = content }
            } catch {
                if repo?.path == path && fileContentsGeneration == generation { fileContentsError = error.localizedDescription }
            }
        }
    }

    func closePreview() {
        invalidatePreview()
        selectedFile = nil; commitFile = nil
        if commit != nil { tab = .history }
    }

    func applyLines(_ ids: Set<Int>, action: LineAction) {
        guard let selected = selectedFile, let path = repo?.path, !ids.isEmpty, !busy else { return }
        let expected = diff
        let execute = { [weak self] in
            self?.executeLineAction(path: path, selected: selected, diff: expected, ids: ids, action: action)
        }
        if action == .discard {
            prompt = Prompt(title: "Discard selected lines?",
                description: "Discard \(ids.count) unstaged change(s) in \(selected.change.path). This replaces the selected working-tree edits with their indexed version.",
                placeholder: "", button: "Discard lines", confirms: true) { _ in execute() }
        } else { execute() }
    }

    private func executeLineAction(path: URL, selected: SelectedFile, diff expected: String, ids: Set<Int>, action: LineAction) {
        guard !busy, repo?.path == path, selectedFile == selected, diff == expected else {
            show("The file selection changed. Select the lines again.", error: true)
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await git.performLineAction(path, change: selected.change, staged: selected.staged,
                    expectedDiff: expected, selection: ids, action: action)
                activity.insert(ActivityEntry(command: result.command, output: result.output, success: true), at: 0)
                repo = try await git.overview(path, historyLimit: historyLimits[path.path] ?? 180)
                if tab == .changes, selectedFile == selected { updateSelectedFile(selected) }
                show(action == .stage ? "Selected lines staged" : action == .unstage ? "Selected lines unstaged" : "Selected lines discarded")
            } catch {
                activity.insert(ActivityEntry(command: "Line action", output: error.localizedDescription, success: false), at: 0)
                if let updated = try? await git.overview(path, historyLimit: historyLimits[path.path] ?? 180) {
                    repo = updated
                    if tab == .changes, selectedFile == selected { updateSelectedFile(selected) }
                }
                show(error.localizedDescription, error: true)
            }
        }
    }

    private func updateSelectedFile(_ selected: SelectedFile) {
        guard let change = repo?.changes.first(where: { $0.path == selected.change.path }) else {
            closePreview()
            if tab == .changes { restoreWorkingFile() }
            return
        }
        let staged = selected.staged ? change.isStaged : !change.isUnstaged && change.isStaged
        selectFile(change, staged: staged)
    }

    func run(_ action: GitAction, in expectedRepository: URL? = nil,
             onFailure: ((Error) -> Void)? = nil, onSuccess: (() -> Void)? = nil) {
        guard let path = repo?.path, !busy else { return }
        guard expectedRepository == nil || expectedRepository == path else {
            show("The active repository changed. Repeat the operation in the intended repository.", error: true)
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await git.perform(path, action)
                activity.insert(ActivityEntry(command: result.command, output: result.output, success: true), at: 0)
                onSuccess?()
                repo = try await git.overview(path, historyLimit: historyLimits[path.path] ?? 180)
                if case .commit(let committedMessage) = action, message == committedMessage { message = "" }
                if case .deleteBranch(let plan) = action, ref?.id == plan.reference.id { ref = nil }
                if case .deleteTag(let reference) = action, ref?.id == reference.id { ref = nil }
                if let selectedFile { updateSelectedFile(selectedFile) }
                switch action {
                case .workingFile, .discardAll: show(result.command)
                default: show("Git operation completed")
                }
            } catch {
                activity.insert(ActivityEntry(command: "Git operation", output: error.localizedDescription, success: false), at: 0)
                onFailure?(error)
                if let updated = try? await git.overview(path, historyLimit: historyLimits[path.path] ?? 180) {
                    repo = updated
                    if let selectedFile { updateSelectedFile(selectedFile) }
                }
                show(error.localizedDescription, error: true)
            }
        }
    }

    func show(_ text: String, error: Bool = false) {
        noticeTask?.cancel()
        notice = text; noticeError = error
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(error ? 9 : 3))
            if !Task.isCancelled { notice = nil }
        }
    }

    func newBranch() {
        guard let repo else { return }
        let path = repo.path
        let selected = commit
        let execute: (String, String?) -> Void = { [weak self] name, base in
            self?.run(.branch(name, base), in: path)
        }
        if repo.headCommit == nil {
            branchPrompt = BranchPrompt(selected: selected, headID: nil, headSubject: "Current working directory (no commits yet)", execute: execute)
            return
        }
        Task {
            do {
                let head = try await git.headSummary(path)
                guard self.repo?.path == path else { return }
                branchPrompt = BranchPrompt(selected: selected, headID: head.id, headSubject: head.subject, execute: execute)
            } catch { if self.repo?.path == path { show(error.localizedDescription, error: true) } }
        } 
    }

    func requestDiscardAll() {
        guard let repo, !repo.unstaged.isEmpty, !busy else { return }
        let path = repo.path
        busy = true
        Task {
            defer { busy = false }
            do {
                let plan = try await git.prepareDiscardAll(path, expected: repo.unstaged)
                guard self.repo?.path == path else { return }
                prompt = Prompt(title: "Discard all unstaged changes?",
                    description: "Discard all unstaged changes in \(repo.name), including files hidden by the current filter. Restore tracked paths from the index (\(plan.trackedCount)) and permanently remove untracked files (\(plan.untrackedCount)). Staged changes are preserved.",
                    placeholder: "", button: "Discard All", confirms: true, destructive: true) { [weak self] _ in
                        self?.run(.discardAll(plan), in: path)
                    }
            } catch {
                if self.repo?.path == path { show(error.localizedDescription, error: true) }
            }
        }
    }

    func requestWorkingFileAction(_ action: WorkingFileAction, change: Change) {
        guard let path = repo?.path, !busy else { return }
        busy = true
        Task {
            let plan: WorkingFilePlan
            do {
                plan = try await git.prepareWorkingFile(path, change: change, action: action)
            } catch {
                busy = false
                if repo?.path == path { show(error.localizedDescription, error: true) }
                return
            }
            busy = false
            guard repo?.path == path else { return }
            if action == .stash {
                run(.workingFile(plan), in: path)
                return
            }
            let discarding = action == .discard
            prompt = Prompt(title: discarding ? "Discard unstaged changes?" : "Remove working file?",
                description: discarding
                    ? "Restore \(change.path) from the index. Its unstaged changes will be lost."
                    : "Remove \(change.path) from disk. Any staged version stays in the index.",
                placeholder: "", button: discarding ? "Discard changes" : "Remove file",
                confirms: true, destructive: true) { [weak self] _ in
                    self?.run(.workingFile(plan), in: path)
                }
        }
    }

    func newStash() {
        guard let path = repo?.path else { return }
        prompt = Prompt(title: "Stash changes", description: "Store staged, unstaged, and untracked changes for later.", placeholder: "Work in progress", button: "Stash changes") { [weak self] name in self?.run(.stash(name), in: path) }
    }

    func newTag() {
        guard let commit, let path = repo?.path else { return }
        prompt = Prompt(title: "Create tag", description: "Create a lightweight tag at \(commit.short).", placeholder: "v1.0.0", button: "Create tag") { [weak self] name in self?.run(.tag(name, commit.id), in: path) }
    }

    func confirmLocalTagDeletion(_ reference: Ref) {
        guard let repo, !busy, reference.kind == "tag",
              repo.refs.contains(reference) else {
            show("The tag changed or no longer exists. Refresh and review it again.", error: true)
            return
        }
        let path = repo.path
        prompt = Prompt(title: "Delete local tag?",
            description: "Delete \(reference.name) at \(reference.objectID.prefix(12)) from \(path.path). Remote tags are unaffected.",
            placeholder: "", button: "Delete Local Tag", confirms: true, destructive: true) { [weak self] _ in
            self?.run(.deleteTag(reference), in: path)
        }
    }

    func mergeBranch() {
        guard let repo else { return }
        let path = repo.path
        let options = repo.refs.filter { $0.kind == "local" && $0.name != repo.branch }.map(\.name)
        guard !options.isEmpty else { show("No other local branches to merge."); return }
        prompt = Prompt(title: "Merge branch", description: "Merge a local branch into \(repo.branch).", placeholder: "", button: "Merge", options: options) { [weak self] name in self?.run(.merge(name), in: path) }
    }

    func prepareBranchDeletion(_ reference: Ref) {
        guard let path = repo?.path, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let plan = try await git.prepareBranchDeletion(path, reference: reference)
                let remote = plan.remote
                let place = remote.map { "remote \($0)" } ?? "this local repository"
                let needsTypedConfirmation = plan.status == .unmerged
                prompt = Prompt(title: remote == nil ? "Delete local branch?" : "Delete remote branch?",
                    description: "Delete \(plan.branch) from \(place) at \(reference.commit.prefix(8)). \(plan.description) The other copy of the branch, if present, is unaffected.",
                    placeholder: "Type \(plan.branch) to confirm", button: "Delete branch",
                    confirms: !needsTypedConfirmation, requiredValue: needsTypedConfirmation ? plan.branch : nil) { [weak self] _ in
                    self?.run(.deleteBranch(plan), in: path)
                }
            } catch { show(error.localizedDescription, error: true) }
        }
    }

    func confirm(_ title: String, _ description: String, action: GitAction) {
        guard let path = repo?.path else { return }
        prompt = Prompt(title: title, description: description, placeholder: "", button: title, confirms: true) { [weak self] _ in self?.run(action, in: path) }
    }

    func confirmSquash(_ plan: CommitSquashPlan, count: Int) {
        guard let path = repo?.path, !busy else { return }
        prompt = Prompt(title: "Merge \(count + 1) commits?",
            description: "Combine the selected commits on \(plan.branch) into one commit, preserving their combined changes. This rewrites the selected commits and any newer commits on this branch. Published history may need a force-with-lease push.",
            placeholder: "", button: "Merge commits", confirms: true) { [weak self] _ in
            self?.executeSquash(plan, count: count, path: path)
        }
    }

    private func executeSquash(_ plan: CommitSquashPlan, count: Int, path: URL) {
        guard !busy, repo?.path == path else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await git.squashCommits(path, plan: plan, count: count)
                activity.insert(ActivityEntry(command: result.command, output: result.output, success: true), at: 0)
                repo = try await git.overview(path, historyLimit: historyLimits[path.path] ?? 180)
                clearChangePreview()
                ref = nil; query = ""
                show("\(count + 1) commits merged")
            } catch {
                activity.insert(ActivityEntry(command: "Merge commits", output: error.localizedDescription, success: false), at: 0)
                if let updated = try? await git.overview(path, historyLimit: historyLimits[path.path] ?? 180) { repo = updated }
                show(error.localizedDescription, error: true)
            }
        }
    }
}
