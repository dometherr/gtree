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

    struct DraftReplacement {
        let session: RebasePlannerSession
        let revision: UUID
        let nextPlan: InteractiveRebasePlan
    }

    private var window: NSWindow?
    private weak var workspace: NSWindow?
    private var plan: InteractiveRebasePlan?
    private var session: RebasePlannerSession?

    func open(model: WorkspaceModel, repository: URL, plan: InteractiveRebasePlan, workspace parent: NSWindow?,
              replacing replacement: DraftReplacement?) {
        if let replacement, self.session !== replacement.session { return }
        let mayReplaceDraft = replacement.map { $0.revision == $0.session.draftRevision && $0.nextPlan == plan } ?? false
        if let window {
            guard let session else { return }
            if (self.plan == plan && !mayReplaceDraft) || session.isStarting {
                window.makeKeyAndOrderFront(nil)
                return
            }
            if session.hasDraft && !mayReplaceDraft {
                window.makeKeyAndOrderFront(nil)
                guard session.closePrompt == nil else { return }
                session.closePrompt = .init(
                    title: "Open a different rebase plan?",
                    message: "Discard the current changes to the commit order and actions to open \(repository.lastPathComponent) from \(plan.base.prefix(8)).",
                    discardTitle: "Discard and Open"
                ) { [weak self, weak session, weak model, weak parent] in
                    Task { @MainActor in
                        guard let self, let session, self.session === session else { return }
                        // Keep the existing draft until the new range passes a fresh check.
                        let replacement = DraftReplacement(session: session, revision: session.draftRevision, nextPlan: plan)
                        model?.openRebasePlanner(from: plan.base, in: repository, workspace: parent, replacing: replacement)
                    }
                }
                return
            }
            finish()
        }

        let workspace = parent ?? NSApp.mainWindow ?? NSApp.keyWindow
        let screen = workspace?.screen ?? NSScreen.main
        let available = screen?.visibleFrame.insetBy(dx: 24, dy: 24)
        let parentSize = workspace?.contentView?.bounds.size ?? .zero
        let desired = NSSize(width: max(680, parentSize.width * 0.77), height: max(435, parentSize.height * 0.71))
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
        self.plan = plan
        window.delegate = self
        let session = RebasePlannerSession { [weak window] in window?.close() }
        let host = NSHostingController(rootView:
            InteractiveRebaseView(model: model, repository: repository, plan: plan, session: session))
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
            session?.requestClose()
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
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        let returnFocus = window?.isKeyWindow == true || NSApp.keyWindow == nil
        let target = workspace
        window = nil
        session = nil
        plan = nil
        workspace = nil
        if returnFocus {
            Task { @MainActor [weak self, weak target] in
                if self?.window == nil, let target, target.isVisible { target.makeKeyAndOrderFront(nil) }
            }
        }
    }

    func returnToWorkspace(at parent: NSWindow?) {
        let target = parent ?? workspace
        if session?.hasDraft == true {
            window?.orderOut(nil)
        } else {
            finish()
        }
        target?.makeKeyAndOrderFront(nil)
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
    struct ClosePrompt {
        let title: String
        let message: String
        let discardTitle: String
        let discard: () -> Void
    }

    var closePrompt: ClosePrompt?
    var hasDraft = false
    var draftRevision = UUID()
    var isStarting = false
    private let close: () -> Void

    init(close: @escaping () -> Void) { self.close = close }

    func requestClose() {
        guard !isStarting, closePrompt == nil else { return }
        if hasDraft {
            closePrompt = ClosePrompt(title: "Discard this rebase plan?",
                                      message: "Your changes to the commit order and actions will be lost.",
                                      discardTitle: "Discard Plan") { [weak self] in
                Task { @MainActor in self?.finish() }
            }
        } else { close() }
    }

    func finish() { close() }
}
