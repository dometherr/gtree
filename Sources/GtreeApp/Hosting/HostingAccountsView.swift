import AppKit
import AuthenticationServices
import GtreeCore
import SwiftUI

extension Notification.Name {
    static let gtreeHostingAccountsChanged = Notification.Name("dev.gtree.workspace.hostingAccountsChanged")
}

@MainActor
private final class HostingAccountsModel: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var accounts: [HostingAccount] = []
    @Published var busy = false
    @Published var authorizing = false
    @Published var storageAvailable = false
    @Published var status: String?
    @Published var failed = false
    @Published var device: GitHubDeviceAuthorization?
    let service: HostingAccountService
    private var task: Task<Void, Never>?
    private var browserSession: ASWebAuthenticationSession?
    private var anchor: NSWindow?
    private var generation = UUID()

    init(service: HostingAccountService) { self.service = service }

    func reload() async {
        do {
            try await service.verifyCredentialStorage()
            accounts = try await service.accounts()
            storageAvailable = true
        } catch {
            storageAvailable = false
            report(error.localizedDescription, failed: true)
        }
    }

    func connect(provider: HostingProvider, clientID: String) {
        guard !busy, storageAvailable else { return }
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
                await reload()
                report("Connected as @\(account.username).", failed: false)
                NotificationCenter.default.post(name: .gtreeHostingAccountsChanged, object: nil)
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
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let revoked = try await service.disconnect(account)
                await reload()
                report(revoked ? "Account disconnected and authorization revoked." : "Account disconnected locally. Revoke remote authorization in \(account.provider.title) settings if desired.", failed: false)
                NotificationCenter.default.post(name: .gtreeHostingAccountsChanged, object: nil)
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
                    if model.accounts.isEmpty {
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
                                Button("Disconnect") { pendingDisconnect = account }.buttonStyle(SoftButton()).disabled(model.busy)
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
                        Text("Sign in with your existing GitHub account to manage pull requests and reviews. Then choose the repositories you want Gtree Desktop to access.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Link(destination: GitHubAppRegistration.installationURL) {
                                Label("Choose repositories", systemImage: "arrow.up.right")
                            }.buttonStyle(SoftButton(compact: true)).font(.system(size: 12))
                            Spacer()
                            connectionButton(title: "Sign in with GitHub", available: model.storageAvailable)
                        }
                    } else {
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
        .onChange(of: requestedProvider) { _, value in if !model.busy { provider = value } }
        .onDisappear { model.cancel(provider: provider) }
        .confirmationDialog("Disconnect account?", isPresented: Binding(get: { pendingDisconnect != nil }, set: { if !$0 { pendingDisconnect = nil } })) {
            if let account = pendingDisconnect { Button("Disconnect @\(account.username)", role: .destructive) { model.disconnect(account); pendingDisconnect = nil } }
        } message: { Text("Remove the saved connection from Gtree.") }
    }

    @ViewBuilder private func connectionButton(title: String, available: Bool) -> some View {
        if model.busy {
            ProgressView().controlSize(.small)
            if model.authorizing { Button("Cancel") { model.cancel(provider: provider) }.buttonStyle(SoftButton()) }
        } else {
            Button(title) { model.connect(provider: provider, clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .buttonStyle(AccentButton()).disabled(!available)
        }
    }

    private var gitLabSetupURL: URL {
        URL(string: "https://docs.gitlab.com/integration/oauth_provider/#create-a-user-owned-application")!
    }
}
