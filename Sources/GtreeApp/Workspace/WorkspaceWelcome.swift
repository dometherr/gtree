import GtreeCore
import SwiftUI

struct WorkspaceWelcome: View {
    @ObservedObject var model: WorkspaceModel
    @State private var configuredProviders: Set<HostingProvider> = []
    @ObservedObject private var agent: PrivateAgentReview

    init(model: WorkspaceModel) {
        self.model = model
        self.agent = model.setupAgent
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 39, weight: .light)).foregroundStyle(Theme.accent)
                        .frame(width: 75, height: 75).background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Welcome to Gtree").font(.system(size: 32, weight: .semibold)).foregroundStyle(Theme.text)
                        Text("Your local Git and code review workspace.").font(.system(size: 14)).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    if model.busy { ProgressView().controlSize(.small) }
                    if model.repo != nil { Button("Back to workspace") { model.showingWelcome = false }.buttonStyle(SoftButton(compact: true)) }
                }
                Panel {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(text: "Repositories")
                        HStack(spacing: 10) {
                            Button("Open repository…", action: model.chooseRepository).buttonStyle(AccentButton())
                            RecentRepositoryMenu(model: model)
                            Button("Explore Canopy", action: model.openDemo).buttonStyle(SoftButton())
                        }
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 11) {
                    SectionTitle(text: "Set up your review workspace")
                    HStack(spacing: 12) {
                        ForEach(HostingProvider.allCases, id: \.self) { provider in
                            setupCard(title: provider.title, symbol: "arrow.triangle.branch", detail: provider == .github ? "Pull requests and reviews" : "Merge requests and discussions", connected: configuredProviders.contains(provider)) {
                                SetupSettingsButton(section: .hosting, provider: provider) { Text("Configure") }.buttonStyle(SoftButton(compact: true))
                            }
                        }
                        setupCard(title: "ChatGPT", symbol: "sparkles", detail: "Private AI review", connected: agent.connected) {
                            SetupSettingsButton(section: .agent) { Text("Configure") }.buttonStyle(SoftButton(compact: true))
                        }
                    }
                }
                Text("Connections are optional. You can change them anytime in Gtree settings.").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }.frame(maxWidth: 760).padding(36).frame(maxWidth: .infinity)
        }.compactScrollbars().frame(maxWidth: .infinity, maxHeight: .infinity)
            .task { await refreshProviders() }
            .onReceive(NotificationCenter.default.publisher(for: .gtreeHostingAccountsChanged)) { notification in
                if let accounts = notification.object as? [HostingAccount] {
                    configuredProviders = Set(accounts.map(\.provider))
                }
            }
    }

    private func setupCard<Control: View>(title: String, symbol: String, detail: String, connected: Bool, @ViewBuilder control: () -> Control) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.accent)
                    Spacer()
                    if connected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).help("Connected") }
                }
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(2).frame(minHeight: 30, alignment: .topLeading)
                control()
            }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func refreshProviders() async {
        if let accounts = try? await model.hosting.accounts() { configuredProviders = Set(accounts.map(\.provider)) }
    }
}
