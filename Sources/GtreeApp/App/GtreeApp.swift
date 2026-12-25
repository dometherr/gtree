import SwiftUI
import GtreeCore
import AppKit

@MainActor
final class GtreeApplicationDelegate: NSObject, NSApplicationDelegate {
    weak var rebasePlanner: RebasePlannerWindow?
    weak var conflictResolvers: ConflictResolverWindows?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard rebasePlanner?.canQuit() != false, conflictResolvers?.canQuit() != false else { return .terminateCancel }
        return .terminateNow
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
              let icon = NSImage(contentsOf: url) else { return }
        // Assign the bundled artwork to the running Dock tile on every launch.
        NSApplication.shared.applicationIconImage = icon
        NSApplication.shared.dockTile.display()
    }
}

@main
struct GtreeApp: App {
    @NSApplicationDelegateAdaptor(GtreeApplicationDelegate.self) private var applicationDelegate
    @StateObject private var model = WorkspaceModel()
    var body: some Scene {
        WindowGroup("Gtree") {
            WorkspaceView(model: model)
                .onAppear {
                    applicationDelegate.rebasePlanner = model.rebasePlannerWindow
                    applicationDelegate.conflictResolvers = model.conflictWindows
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1440, height: 880)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Repositories…", action: model.chooseRepository).keyboardShortcut("o", modifiers: .command)
                Button("New Repository Tab…", action: model.chooseRepository).keyboardShortcut("t", modifiers: .command)
                Menu("Open Recent Repository") { RecentRepositoryMenuContents(model: model) }
                Button("Close Repository Tab") { if let active = model.repositoryTabs.first(where: { $0.path == model.repo?.path }) { model.closeRepository(active) } }.keyboardShortcut("w", modifiers: [.command, .shift])
                Button("Open Sample", action: model.openDemo)
                Button("Welcome & Setup") { model.showingWelcome = true }
            }
            CommandMenu("Repository") {
                Button("Refresh", action: model.refresh).keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("Create Branch…", action: model.newBranch)
                Button("Merge Branch…", action: model.mergeBranch)
                Button("Stash Changes…", action: model.newStash)
                Divider()
                Button("Fetch") { model.run(.fetch) }
                Button("Pull") { model.run(.pull) }
                Button("Push…") { model.confirm("Push changes", "Push to the configured upstream remote.", action: .push) }
            }
        }
        Settings {
            GtreeSettingsView(service: model.hosting, agent: model.setupAgent)
        }
    }
}
