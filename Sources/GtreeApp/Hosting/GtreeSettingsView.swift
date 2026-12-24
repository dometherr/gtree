import GtreeCore
import SwiftUI

enum SettingsSection: String, CaseIterable {
    case hosting = "Hosting accounts"
    case agent = "AI agent"
}

struct SetupSettingsButton<Label: View>: View {
    let section: SettingsSection
    var provider: HostingProvider? = nil
    @ViewBuilder let label: Label
    @AppStorage("gtreeSettingsSection") private var settingsSection = SettingsSection.hosting
    @AppStorage("gtreeHostingProvider") private var hostingProvider = HostingProvider.github
    @Environment(\.openSettings) private var openSettings

    init(section: SettingsSection, provider: HostingProvider? = nil, @ViewBuilder label: () -> Label) {
        self.section = section
        self.provider = provider
        self.label = label()
    }

    var body: some View {
        Button {
            settingsSection = section
            if let provider { hostingProvider = provider }
            openSettings()
        } label: { label }
    }
}

struct GtreeSettingsView: View {
    let service: HostingAccountService
    @ObservedObject var agent: PrivateAgentReview
    @AppStorage("gtreeSettingsSection") private var section = SettingsSection.hosting

    var body: some View {
        VStack(spacing: 0) {
            ReviewTabs(options: SettingsSection.allCases, selection: $section) { $0.rawValue }
                .padding(.horizontal, 24).padding(.top, 18)
            switch section {
            case .hosting: HostingAccountsView(service: service)
            case .agent: agentSettings
            }
        }
        .frame(width: 540, height: 585)
        .background(Theme.panel).preferredColorScheme(.dark).tint(Theme.accent).compactScrollbars()
    }

    private var agentSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "sparkle.magnifyingglass").font(.system(size: 25)).foregroundStyle(Theme.accent)
                    .frame(width: 52, height: 52).background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text("ChatGPT").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Private code review and conversation").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }
            Panel {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label(agent.connected ? "Connected" : "Local Codex sign-in", systemImage: agent.connected ? "checkmark.circle.fill" : "person.crop.circle")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(agent.connected ? Theme.accent : Theme.text)
                        Spacer()
                        if agent.running { ProgressView().controlSize(.small); Button("Cancel", action: agent.cancel).buttonStyle(SoftButton(compact: true)) }
                        else { Button(agent.connected ? "Check again" : "Check connection", action: agent.connect).buttonStyle(AccentButton()) }
                    }
                    Text("Uses your existing ChatGPT session in the local Codex runtime. Sign in to Codex first if needed.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    if let notice = agent.notice {
                        Text(notice).font(.system(size: 12)).foregroundStyle(agent.failed ? Theme.red : Theme.accent)
                    }
                }.padding(16)
            }
            Label("Review privacy", systemImage: "lock.shield").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
            Text("Gtree checks the local sign-in without sending repository contents. Review requests show a confirmation of their scope before sending text to ChatGPT. Findings and conversations stay private in Gtree until you select and publish comments.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
