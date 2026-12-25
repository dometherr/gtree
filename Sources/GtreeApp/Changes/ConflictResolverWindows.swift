import AppKit
import GtreeCore
import SwiftUI

@MainActor
final class ConflictResolverWindows {
    private var confirmingQuit = false
    private var windows: [URL: (window: NSWindow, session: ConflictResolverSession, operation: GitOperationState)] = [:]

    func open(model: WorkspaceModel, repository: URL, path: String, operation: GitOperationState,
              openAgentSettings: @escaping () -> Void) {
        if let existing = windows[repository] {
            existing.window.makeKeyAndOrderFront(nil)
            if existing.operation.isSameOperation(as: operation) {
                existing.session.requestFile(path, remaining: operation.paths)
                return
            }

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
        let session = ConflictResolverSession(path: path, window: window, workspace: workspace) { [weak self] in
            self?.windows.removeValue(forKey: repository)
        }
        window.delegate = session
        window.contentViewController = NSHostingController(rootView:
            ConflictWorkspace(model: model, repository: repository, operation: operation,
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

    func canQuit() -> Bool {
        guard !confirmingQuit else { return false }
        confirmingQuit = true
        defer { confirmingQuit = false }
        return Self.canQuit(sessions: windows.values.map(\.session)) { count in
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = count == 1 ? "Discard the conflict result draft and quit?"
                : "Discard \(count) conflict result drafts and quit?"
            alert.informativeText = "Edits that have not been written to the working files will be lost."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Discard and Quit")
            return alert.runModal() == .alertSecondButtonReturn
        }
    }

    static func canQuit(sessions: [ConflictResolverSession], confirmDiscard: (Int) -> Bool) -> Bool {
        if let pending = sessions.first(where: { $0.blocksQuit }) {
            pending.bringForward()
            return false
        }
        let drafts = sessions.filter(\.hasDraft)
        guard let first = drafts.first else { return true }
        first.bringForward()
        return confirmDiscard(drafts.count)
    }
}

private struct ConflictWorkspace: View {
    @ObservedObject var model: WorkspaceModel
    let repository: URL
    let operation: GitOperationState
    let session: ConflictResolverSession
    let openAgentSettings: () -> Void

    private var remaining: [String] {
        guard model.repo?.path == repository, let refreshed = model.repo?.operation,
              refreshed.isSameOperation(as: operation) else { return [] }
        return refreshed.paths
    }

    var body: some View {
        ConflictResolverView(model: model, repository: repository, path: session.path, operation: operation,
                             connection: model.agentConnection, session: session, openAgentSettings: openAgentSettings,
                             remaining: remaining, selectFile: { session.requestFile($0, remaining: remaining) },
                             didResolve: advanceAfterResolution)
            .id(session.path)
            .alert("Discard the result draft and switch files?", isPresented: Binding(
                get: { session.fileSwitch != nil }, set: { if !$0 { session.cancelFileSwitch() } }
            ), presenting: session.fileSwitch) { request in
                Button("Keep Editing", role: .cancel, action: session.cancelFileSwitch)
                Button("Discard Draft", role: .destructive) {
                    session.confirmFileSwitch(request, remaining: remaining)
                }
            } message: { _ in
                Text("Edits that have not been written to the working file will be discarded.")
            }
    }

    private func advanceAfterResolution(index: Int) {
        let paths = remaining.filter { $0 != session.path }
        if paths.isEmpty { session.finish() }
        else { session.switchFile(to: paths[min(index, paths.count - 1)]) }
    }
}

@MainActor
@Observable
final class ConflictResolverSession: NSObject, NSWindowDelegate {
    struct FileSwitch {
        let source: String
        let target: String
    }

    private(set) var path: String
    private(set) var fileSwitch: FileSwitch?
    var busy = false
    var hasDraft = false
    var confirmingClose = false
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private weak var workspace: NSWindow?
    @ObservationIgnored private let didClose: () -> Void

    init(path: String, window: NSWindow?, workspace: NSWindow?, didClose: @escaping () -> Void) {
        self.path = path
        self.window = window
        self.workspace = workspace
        self.didClose = didClose
    }

    var blocksQuit: Bool {
        busy || confirmingClose || fileSwitch != nil || window?.attachedSheet != nil
    }

    func bringForward() {
        window?.makeKeyAndOrderFront(nil)
    }

    func requestFile(_ target: String, remaining: [String]) {
        guard target != path, remaining.contains(target), !blocksQuit else { return }
        if hasDraft { fileSwitch = FileSwitch(source: path, target: target) }
        else { switchFile(to: target) }
    }

    func cancelFileSwitch() {
        fileSwitch = nil
    }

    func confirmFileSwitch(_ request: FileSwitch, remaining: [String]) {
        guard path == request.source, remaining.contains(request.target), !busy, !confirmingClose else { return }
        switchFile(to: request.target)
    }

    fileprivate func switchFile(to target: String) {
        fileSwitch = nil
        hasDraft = false
        path = target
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
        guard !blocksQuit else { return false }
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
