import AppKit
import AuthenticationServices
import GtreeCore
import SwiftUI

extension Notification.Name {
    static let gtreeHostingAccountsChanged = Notification.Name("dev.gtree.workspace.hostingAccountsChanged")
}

@MainActor
private final class HostingAccountsModel: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let allowsGitLabConnection = false

    @Published var accounts: [HostingAccount] = []
    @Published private(set) var checkingAccounts = false
    @Published var busy = false
    @Published var authorizing = false
    @Published var storageAvailable = false
    @Published var status: String?
    @Published var failed = false
    @Published var device: GitHubDeviceAuthorization?
    @Published private(set) var githubAccess: [String: GitHubRepositoryAccess] = [:]
    @Published private(set) var checkingAccess = false
    @Published private(set) var accessError: String?
    @Published private(set) var openRepositorySetup: UUID?
    let service: HostingAccountService
    private var task: Task<Void, Never>?
    private var browserSession: ASWebAuthenticationSession?
    private var anchor: NSWindow?
    private var generation = UUID()

    init(service: HostingAccountService) { self.service = service }

    func reload() async {
        guard !checkingAccounts else { return }
        checkingAccounts = true
        defer { checkingAccounts = false }
        do {
            if !storageAvailable { try await service.verifyCredentialStorage() }
            accounts = try await service.accounts()
            storageAvailable = true
            await refreshGitHubAccess()
        } catch {
            storageAvailable = false
            report(error.localizedDescription, failed: true)
        }
    }

    func refreshGitHubAccess(notifyChanges: Bool = true) async {
        guard !checkingAccess else { return }
        checkingAccess = true
        defer { checkingAccess = false }
        accessError = nil
        var access: [String: GitHubRepositoryAccess] = [:]
        for account in accounts where account.provider == .github {
            do { access[account.id] = try await service.githubRepositoryAccess(for: account) }
            catch { accessError = "Repository access could not be verified. Refresh or reconnect the account." }
        }
        let active = Set(accounts.map(\.id))
        let next = access.filter { active.contains($0.key) }
        if next != githubAccess {
            githubAccess = next
            if notifyChanges { publishAccountsChange() }
        }
    }

    private func publishAccountsChange() {
        NotificationCenter.default.post(name: .gtreeHostingAccountsChanged, object: accounts)
    }

    func connect(provider: HostingProvider, clientID: String) {
        guard provider != .gitlab || Self.allowsGitLabConnection else { return }
        guard !busy, !checkingAccounts, !checkingAccess, storageAvailable else { return }
        status = nil
        busy = true
        authorizing = true
        let id = UUID()
        generation = id
        task = Task {
            defer { if generation == id { busy = false; authorizing = false; device = nil; task = nil } }
            do {
                let account: HostingAccount
                switch provider {
                case .github:
                    let authorization = try await service.beginGitHub()
                    try Task.checkCancellation()
                    guard generation == id else { return }
                    device = authorization
                    account = try await service.completeGitHub(authorization)
                case .gitlab:
                    let authorization = try await service.beginGitLab(clientID: clientID)
                    try Task.checkCancellation()
                    let callback = try await authorizeInBrowser(authorization.url)
                    try Task.checkCancellation()
                    account = try await service.completeGitLab(authorization, callback: callback)
                }
                guard generation == id else { return }
                accounts.removeAll { $0.id == account.id }
                accounts.append(account)
                accounts.sort { ($0.provider.rawValue, $0.username) < ($1.provider.rawValue, $1.username) }
                storageAvailable = true
                authorizing = false
                device = nil
                report("Connected as @\(account.username).", failed: false)
                await refreshGitHubAccess(notifyChanges: false)
                publishAccountsChange()
                if provider == .github, githubAccess[account.id]?.repositoryCount == 0 {
                    openRepositorySetup = UUID()
                }
            } catch {
                guard generation == id, !Task.isCancelled else { return }
                report(error.localizedDescription, failed: true)
            }
        }
    }

    func cancel(provider: HostingProvider) {
        guard authorizing else { return }
        generation = UUID()
        task?.cancel()
        task = nil
        browserSession?.cancel()
        browserSession = nil
        device = nil
        busy = false
        authorizing = false
        Task { await service.cancelAuthorization(provider: provider) }
    }

    func disconnect(_ account: HostingAccount) {
        guard !busy, !checkingAccounts, !checkingAccess else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let revoked = try await service.disconnect(account)
                accounts.removeAll { $0.id == account.id }
                githubAccess.removeValue(forKey: account.id)
                await refreshGitHubAccess(notifyChanges: false)
                report(revoked ? "Account disconnected and authorization revoked." : "Account disconnected locally. Revoke remote authorization in \(account.provider.title) settings if desired.", failed: false)
                publishAccountsChange()
            } catch { report(error.localizedDescription, failed: true) }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? NSWindow()
    }

    private func authorizeInBrowser(_ url: URL) async throws -> URL {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) else { throw HostingFailure.unavailable }
        anchor = window
        defer { browserSession = nil; anchor = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: GitLabAuthorization.callbackScheme) { callback, _ in
                if let callback { continuation.resume(returning: callback) }
                else { continuation.resume(throwing: HostingFailure.authorizationDenied) }
            }
            session.presentationContextProvider = self
            browserSession = session
            if !session.start() { continuation.resume(throwing: HostingFailure.unavailable) }
        }
    }

    private func report(_ message: String, failed: Bool) {
        status = message
        self.failed = failed
    }
}

struct HostingAccountsView: View {
    @StateObject private var model: HostingAccountsModel
    @AppStorage("gtreeHostingProvider") private var requestedProvider = HostingProvider.github
    @State private var provider = HostingProvider.github
    @State private var clientID = ""
    @State private var pendingDisconnect: HostingAccount?
    @State private var awaitingRepositorySelection = false
    @Environment(\.openURL) private var openURL

    init(service: HostingAccountService) { _model = StateObject(wrappedValue: HostingAccountsModel(service: service)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Image(systemName: "lock.shield.fill").font(.system(size: 26)).foregroundStyle(Theme.accent)
                        .frame(width: 52, height: 52).background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Hosting accounts").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
                        Text("Connect GitHub or GitLab for hosted reviews.").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Connected accounts").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    if model.checkingAccounts && model.accounts.isEmpty {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Checking secure account storage…") }
                            .font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(12)
                    } else if model.accounts.isEmpty {
                        Text("No connected accounts").font(.system(size: 13)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                    } else {
                        ForEach(model.accounts) { account in
                            HStack(spacing: 10) {
                                EmeraldDot()
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(account.username).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text)
                                    Text(account.provider.title).font(.system(size: 11)).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Button("Disconnect") { pendingDisconnect = account }.buttonStyle(SoftButton()).disabled(model.busy || model.checkingAccounts || model.checkingAccess)
                            }.padding(12).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 11) {
                    Text("Connect account").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    ReviewTabs(options: HostingProvider.allCases, selection: $provider) { $0.title }
                        .disabled(model.busy)
                        .onChange(of: provider) { _, _ in clientID = "" }
                    if provider == .github {
                        githubSetup
                    } else if HostingAccountsModel.allowsGitLabConnection {
                        TextField("Registered application client ID", text: $clientID).textFieldStyle(.plain).padding(10)
                            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border)).disabled(model.busy)
                        Text("Register a public GitLab OAuth application with the API scope and the callback below.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                        Text(GitLabAuthorization.callback).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text).textSelection(.enabled)
                        HStack {
                            Link("Application setup guide", destination: gitLabSetupURL).font(.system(size: 12)).foregroundStyle(Theme.accent)
                            Spacer()
                            connectionButton(title: "Connect GitLab", available: !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.storageAvailable)
                        }
                    } else {
                        Text("New GitLab connections are unavailable until account setup has been verified in Gtree.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        connectionButton(title: "Connect GitLab", available: false)
                    }
                    if let device = model.device {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Copy this one-time code and continue in GitHub to authorize Gtree Desktop.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            HStack {
                                Text(device.userCode).font(.system(size: 19, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                                Spacer()
                                Button("Copy code & continue") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(device.userCode, forType: .string)
                                    openURL(device.verificationURL)
                                }.buttonStyle(AccentButton())
                            }
                        }.padding(12).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                    }
                }
                if let status = model.status {
                    Label(status, systemImage: model.failed ? "exclamationmark.circle" : "checkmark.circle")
                        .font(.system(size: 12)).foregroundStyle(model.failed ? Theme.red : Theme.accent).fixedSize(horizontal: false, vertical: true)
                }
                Label("Credentials are stored in the macOS Keychain.", systemImage: "lock")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }.padding(24)
        }
        .background(Theme.panel).preferredColorScheme(.dark).tint(Theme.accent)
        .task { provider = requestedProvider; await model.reload() }
        .onChange(of: model.openRepositorySetup) { _, request in
            if request != nil { openRepositorySelection() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if awaitingRepositorySelection, !model.busy {
                awaitingRepositorySelection = false
                Task { await model.refreshGitHubAccess() }
            }
        }
        .onChange(of: requestedProvider) { _, value in if !model.busy { provider = value } }
        .onDisappear { model.cancel(provider: provider) }
        .confirmationDialog("Disconnect account?", isPresented: Binding(get: { pendingDisconnect != nil }, set: { if !$0 { pendingDisconnect = nil } })) {
            if let account = pendingDisconnect { Button("Disconnect @\(account.username)", role: .destructive) { model.disconnect(account); pendingDisconnect = nil } }
        } message: { Text("Remove the saved connection from Gtree.") }
    }

    private var githubAccounts: [HostingAccount] { model.accounts.filter { $0.provider == .github } }

    private var githubSetup: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                setupStep(number: 1, complete: !githubAccounts.isEmpty)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sign in to GitHub").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    if githubAccounts.isEmpty {
                        Text("Connect your existing account for pull requests and reviews.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    } else {
                        Text(githubAccounts.map { "@\($0.username)" }.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(Theme.accent)
                    }
                }
                Spacer(minLength: 4)
                if githubAccounts.isEmpty || model.authorizing {
                    connectionButton(title: "Sign in with GitHub", available: model.storageAvailable)
                } else {
                    Button("Add account") { model.connect(provider: .github, clientID: "") }
                        .buttonStyle(SoftButton(compact: true)).disabled(model.busy || model.checkingAccounts || model.checkingAccess || !model.storageAvailable)
                }
            }.padding(12).background(Theme.canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
            if !githubAccounts.isEmpty {
                let count = model.githubAccess.values.reduce(0) { $0 + $1.repositoryCount }
                let all = model.githubAccess.values.contains { $0.includesAllRepositories }
                HStack(alignment: .top, spacing: 10) {
                    setupStep(number: 2, complete: count > 0)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Repository access").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                        if model.checkingAccess {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking access…").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                        } else if count > 0 {
                            Text("\(count) \(count == 1 ? "repository" : "repositories") available\(all ? " · Includes all-repository access" : "")")
                                .font(.system(size: 12)).foregroundStyle(Theme.accent)
                        } else if let error = model.accessError {
                            Text(error).font(.system(size: 12)).foregroundStyle(Theme.amber)
                        } else {
                            Text("Choose the repositories Gtree can review, then return here.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                        HStack(spacing: 8) {
                            Button(action: openRepositorySelection) {
                                Label(count > 0 ? "Manage repositories" : "Choose repositories", systemImage: "arrow.up.right")
                            }.buttonStyle(SoftButton(compact: true))
                            Button { Task { await model.refreshGitHubAccess() } } label: { Image(systemName: "arrow.clockwise").font(.system(size: 12)) }
                                .buttonStyle(SoftButton(compact: true)).iconAction("Refresh repository access").disabled(model.checkingAccess || model.busy)
                        }
                    }
                    Spacer(minLength: 0)
                }.padding(12).background(Theme.canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
            } else {
                HStack(alignment: .top, spacing: 10) {
                    setupStep(number: 2, complete: false)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Repository access").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
                        Text("Available after sign-in.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                }.padding(12).background(Theme.canvas.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func setupStep(number: Int, complete: Bool) -> some View {
        Group {
            if complete { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)) }
            else { Text(String(number)).font(.system(size: 11, weight: .semibold, design: .monospaced)) }
        }.foregroundStyle(Theme.accent).frame(width: 25, height: 25).background(Theme.accent.opacity(0.09), in: Circle())
    }

    @ViewBuilder private func connectionButton(title: String, available: Bool) -> some View {
        if model.busy {
            ProgressView().controlSize(.small)
            if model.authorizing { Button("Cancel") { model.cancel(provider: provider) }.buttonStyle(SoftButton()) }
        } else {
            Button(title) { model.connect(provider: provider, clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .buttonStyle(AccentButton()).disabled(!available || model.checkingAccounts || model.checkingAccess)
        }
    }

    private func openRepositorySelection() {
        awaitingRepositorySelection = true
        openURL(GitHubAppRegistration.installationURL)
    }

    private var gitLabSetupURL: URL {
        URL(string: "https://docs.gitlab.com/integration/oauth_provider/#create-a-user-owned-application")!
    }
}
