import AppKit
import GtreeCore
import SwiftUI

@MainActor
final class ConflictResolverWindows {
    private struct Selection: Hashable {
        let repository: URL
        let path: String
    }

    private var windows: [Selection: (NSWindow, ConflictResolverSession)] = [:]

    func open(model: WorkspaceModel, repository: URL, path: String, operation: GitOperationState,
              openAgentSettings: @escaping () -> Void) {
        let selection = Selection(repository: repository, path: path)
        if let (window, _) = windows[selection] {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let available = screen?.visibleFrame.insetBy(dx: 24, dy: 24).size ?? NSSize(width: 1320, height: 900)
        let size = NSSize(width: min(1320, available.width), height: min(860, available.height - 28))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false, screen: screen)
        window.appearance = NSAppearance(named: .darkAqua)
        window.title = "Resolve Conflict — " + (path as NSString).lastPathComponent
        window.contentMinSize = NSSize(width: 620, height: 560)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let session = ConflictResolverSession(window: window) { [weak self] in
            self?.windows.removeValue(forKey: selection)
        }
        window.delegate = session
        window.contentViewController = NSHostingController(rootView:
            ConflictResolverView(model: model, repository: repository, path: path, operation: operation,
                                 connection: model.agentConnection, session: session,
                                 openAgentSettings: openAgentSettings)
        )
        window.setContentSize(size)
        window.center()
        windows[selection] = (window, session)
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor
@Observable
final class ConflictResolverSession: NSObject, NSWindowDelegate {
    var busy = false
    var hasDraft = false
    var confirmingClose = false
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private let didClose: () -> Void

    init(window: NSWindow, didClose: @escaping () -> Void) {
        self.window = window
        self.didClose = didClose
    }

    func requestClose() {
        window?.performClose(nil)
    }

    func close() {
        window?.close()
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
