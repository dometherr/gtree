import AppKit
import GtreeCore
import SwiftUI

@MainActor
final class ConflictResolverWindows {
    private var windows: [URL: (window: NSWindow, session: ConflictResolverSession, operation: GitOperationState)] = [:]

    func open(model: WorkspaceModel, repository: URL, path: String, operation: GitOperationState,
              openAgentSettings: @escaping () -> Void) {
        if let existing = windows[repository] {
            existing.window.makeKeyAndOrderFront(nil)
            if existing.operation.isSameOperation(as: operation) { return }

            existing.session.requestClose()
            if windows[repository] != nil {
                model.show("Close the resolver for the previous Git operation, then reopen Resolve Conflict.")
                return
            }
        }

        let workspace = NSApp.keyWindow ?? NSApp.mainWindow
        let screen = workspace?.screen ?? NSScreen.main
        let available = screen?.visibleFrame.insetBy(dx: 24, dy: 24)
        let size = NSSize(width: min(1320, available?.width ?? 1320), height: min(860, available?.height ?? 860))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false, screen: screen)
        window.appearance = NSAppearance(named: .darkAqua)
        window.title = "Resolve Conflicts — " + repository.lastPathComponent
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        for control in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(control)?.isHidden = true
        }
        window.contentMinSize = NSSize(width: 620, height: 560)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let session = ConflictResolverSession(window: window, workspace: workspace) { [weak self] in
            self?.windows.removeValue(forKey: repository)
        }
        window.delegate = session
        window.contentViewController = NSHostingController(rootView:
            ConflictWorkspace(model: model, repository: repository, path: path, operation: operation,
                              session: session, openAgentSettings: openAgentSettings)
        )
        window.setContentSize(size)
        if let available {
            window.setFrameOrigin(NSPoint(x: available.midX - window.frame.width / 2,
                                          y: available.midY - window.frame.height / 2))
        } else {
            window.center()
        }
        windows[repository] = (window, session, operation)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct ConflictWorkspace: View {
    @ObservedObject var model: WorkspaceModel
    let repository: URL
    let operation: GitOperationState
    let session: ConflictResolverSession
    let openAgentSettings: () -> Void
    @State private var path: String
    @State private var pendingPath: String?

    init(model: WorkspaceModel, repository: URL, path: String, operation: GitOperationState,
         session: ConflictResolverSession, openAgentSettings: @escaping () -> Void) {
        self.model = model
        self.repository = repository
        self.operation = operation
        self.session = session
        self.openAgentSettings = openAgentSettings
        _path = State(initialValue: path)
    }

    private var remaining: [String] {
        guard model.repo?.path == repository, let refreshed = model.repo?.operation,
              refreshed.isSameOperation(as: operation) else { return [] }
        return refreshed.paths
    }

    var body: some View {
        ConflictResolverView(model: model, repository: repository, path: path, operation: operation,
                             connection: model.agentConnection, session: session, openAgentSettings: openAgentSettings,
                             remaining: remaining, selectFile: selectFile, didResolve: advanceAfterResolution)
            .id(path)
            .alert("Discard the result draft and switch files?", isPresented: Binding(
                get: { pendingPath != nil }, set: { if !$0 { pendingPath = nil } }
            ), presenting: pendingPath) { target in
                Button("Keep Editing", role: .cancel) {}
                Button("Discard Draft", role: .destructive) {
                    if remaining.contains(target) { switchFile(to: target) }
                }
            } message: { _ in
                Text("Edits that have not been written to the working file will be discarded.")
            }
    }

    private func selectFile(_ target: String) {
        guard target != path, remaining.contains(target), !session.busy else { return }
        if session.hasDraft { pendingPath = target }
        else { switchFile(to: target) }
    }

    private func switchFile(to target: String) {
        session.hasDraft = false
        path = target
    }

    private func advanceAfterResolution(index: Int) {
        let paths = remaining.filter { $0 != path }
        if paths.isEmpty { session.finish() }
        else { switchFile(to: paths[min(index, paths.count - 1)]) }
    }
}

@MainActor
@Observable
final class ConflictResolverSession: NSObject, NSWindowDelegate {
    var busy = false
    var hasDraft = false
    var confirmingClose = false
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private weak var workspace: NSWindow?
    @ObservationIgnored private let didClose: () -> Void

    init(window: NSWindow, workspace: NSWindow?, didClose: @escaping () -> Void) {
        self.window = window
        self.workspace = workspace
        self.didClose = didClose
    }

    func requestClose() {
        window?.performClose(nil)
    }

    func close() {
        window?.close()
    }

    func finish() {
        Task { @MainActor [weak window, weak workspace] in
            guard let window else { return }
            let returnFocus = NSApp.keyWindow == nil || window.isKeyWindow
            window.close()
            if returnFocus, let workspace, workspace.isVisible {
                workspace.makeKeyAndOrderFront(nil)
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !busy, sender.attachedSheet == nil else { return false }
        if hasDraft {
            confirmingClose = true
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        didClose()
    }
}

enum ConflictResolverError: LocalizedError {
    case inactiveWorktree

    var errorDescription: String? {
        "Return to this worktree and wait for the current Git action to finish."
    }
}
