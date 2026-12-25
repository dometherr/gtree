import AppKit
import GtreeCore
import SwiftUI

@MainActor
final class RebasePlannerWindow: NSObject, NSWindowDelegate {
    struct Anchor: NSViewRepresentable {
        let view: NSView

        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    private var window: NSWindow?
    private weak var workspace: NSWindow?
    private var repository: URL?
    private var baseID: String?
    private var session: RebasePlannerSession?

    func open(model: WorkspaceModel, repository: URL, base: Commit, workspace parent: NSWindow?) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            if self.repository != repository || baseID != base.id {
                model.show("Close the open rebase plan before opening a different range.")
            }
            return
        }

        let workspace = parent ?? NSApp.mainWindow ?? NSApp.keyWindow
        let screen = workspace?.screen ?? NSScreen.main
        let available = screen?.visibleFrame.insetBy(dx: 24, dy: 24)
        let parentSize = workspace?.contentView?.bounds.size ?? .zero
        let desired = NSSize(width: max(680, parentSize.width * 0.77), height: max(435, parentSize.height * 0.77))
        let size = NSSize(width: min(desired.width, available?.width ?? desired.width),
                          height: min(desired.height, available?.height ?? desired.height))
        let window = PlannerWindow(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.resizable], backing: .buffered, defer: false, screen: screen)
        window.title = "Interactive Rebase — " + repository.lastPathComponent
        window.appearance = NSAppearance(named: .darkAqua)
        window.acceptsMouseMovedEvents = true
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: min(480, size.width), height: min(390, size.height))
        self.window = window
        self.workspace = workspace
        self.repository = repository
        baseID = base.id
        window.delegate = self
        let session = RebasePlannerSession { [weak self] in self?.finish() }
        let host = NSHostingController(rootView:
            InteractiveRebaseView(model: model, repository: repository, base: base, session: session))
        host.sizingOptions = []
        window.contentViewController = host
        self.session = session
        window.setContentSize(size)
        if let available {
            let anchor = workspace?.frame ?? available
            let x = min(max(available.minX, anchor.midX - window.frame.width / 2), available.maxX - window.frame.width)
            let y = min(max(available.minY, anchor.midY - window.frame.height / 2), available.maxY - window.frame.height)
            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender.attachedSheet == nil, session?.isStarting != true else { return false }
        if session?.hasDraft == true {
            session?.confirmingClose = true
            return false
        }
        return true
    }

    func canQuit() -> Bool {
        guard session?.isStarting != true else { return false }
        guard session?.hasDraft == true else { return true }
        window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "Discard this rebase plan and quit?"
        alert.informativeText = "Your changes to the commit order and actions will be lost."
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard and Quit")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func windowWillClose(_ notification: Notification) {
        let returnFocus = window?.isKeyWindow == true || NSApp.keyWindow == nil
        window = nil
        session = nil
        repository = nil
        baseID = nil
        if returnFocus, let workspace, workspace.isVisible { workspace.makeKeyAndOrderFront(nil) }
        workspace = nil
    }

    private func finish() {
        window?.close()
    }

    private final class PlannerWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }

        override func performClose(_ sender: Any?) {
            guard delegate?.windowShouldClose?(self) != false else { return }
            close()
        }
    }
}

@MainActor
@Observable
final class RebasePlannerSession {
    var confirmingClose = false
    var hasDraft = false
    var isStarting = false
    private let close: () -> Void

    init(close: @escaping () -> Void) { self.close = close }

    func requestClose() {
        guard !isStarting else { return }
        if hasDraft { confirmingClose = true }
        else { close() }
    }

    func finish() { close() }
}
