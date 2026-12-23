import SwiftUI
import AppKit
import GtreeCore
@preconcurrency import SwiftTerm

/// An embedded PTY and terminal emulator. Hiding the panel preserves the
/// shell; closing its session or repository explicitly terminates the process.
@MainActor
final class RepositoryTerminal: NSObject, ObservableObject, @preconcurrency LocalProcessTerminalViewDelegate {
    let view: LocalProcessTerminalView
    let location: TerminalLocation
    private let outputDelegate: TerminalOutputDelegate
    @Published private(set) var running = true
    @Published private(set) var exitCode: Int32?
    @Published private(set) var currentDirectory: String

    init(location: TerminalLocation) {
        self.location = location
        currentDirectory = location.directory.path
        view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 260))
        outputDelegate = TerminalOutputDelegate(view: view)
        super.init()
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeForegroundColor = NSColor(srgbRed: 0.89, green: 0.92, blue: 0.93, alpha: 1)
        view.nativeBackgroundColor = NSColor(srgbRed: 0.055, green: 0.065, blue: 0.08, alpha: 1)
        view.processDelegate = self
        view.terminalDelegate = outputDelegate
        view.setAccessibilityLabel("Repository terminal")
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let executable = FileManager.default.isExecutableFile(atPath: shell) ? shell : "/bin/zsh"
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["SHELL"] = executable
        // A shell launched from Gtree should use its real working directory,
        // even if Gtree itself was launched by another Git command.
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_PREFIX", "PWD", "OLDPWD"] {
            environment.removeValue(forKey: key)
        }
        view.startProcess(executable: executable, args: ["-l"],
            environment: environment.map { "\($0.key)=\($0.value)" }, currentDirectory: location.directory.path)
        running = view.process.running
    }

    func stop() {
        if view.process.running { view.terminate() }
        running = false
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, let url = URL(string: directory), url.isFileURL else { return }
        currentDirectory = url.path
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        running = false
        self.exitCode = exitCode
    }
}

@MainActor
final class TerminalOutputDelegate: NSObject, @preconcurrency TerminalViewDelegate {
    private weak var view: LocalProcessTerminalView?

    init(view: LocalProcessTerminalView) { self.view = view }

    // Forward terminal I/O to SwiftTerm's local PTY. Program output must not
    // read or overwrite the system clipboard using OSC 52 escape sequences.
    // SwiftTerm's user-initiated Copy and Paste remain available.
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        view?.sizeChanged(source: source, newCols: newCols, newRows: newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        view?.setTerminalTitle(source: source, title: title)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        view?.send(source: source, data: data)
    }

    func scrolled(source: TerminalView, position: Double) {
        view?.scrolled(source: source, position: position)
    }

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {
        view?.rangeChanged(source: source, startY: startY, endY: endY)
    }

    func clipboardRead(source: TerminalView) -> Data? { nil }

    func clipboardCopy(source: TerminalView, content: Data) {}

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(),
              ["https", "http", "mailto"].contains(scheme) else { return }
        NSWorkspace.shared.open(url)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        view?.hostCurrentDirectoryUpdate(source: source, directory: directory)
    }
}

@MainActor
final class TerminalSessions: ObservableObject {
    @Published private(set) var visible = false
    @Published private(set) var session: RepositoryTerminal?
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private var saved: [URL: RepositoryTerminal] = [:]
    private var activeRepository: URL?
    private var generation = UUID()

    func selectRepository(_ path: URL?) {
        guard activeRepository != path else { return }
        generation = UUID()
        activeRepository = path
        loading = false; error = nil
        session = path.flatMap { saved[$0] }
        if session == nil { visible = false }
    }

    func retainRepositories(_ paths: Set<URL>) {
        for path in Array(saved.keys) where !paths.contains(path) {
            saved.removeValue(forKey: path)?.stop()
        }
    }

    func closeAll() {
        generation = UUID()
        saved.values.forEach { $0.stop() }
        saved.removeAll()
        session = nil; visible = false; loading = false; error = nil
    }

    func toggle(repository: Repository, reference: Ref?, git: GitService) {
        selectRepository(repository.path)
        if visible { visible = false; return }
        visible = true
        if session == nil && !loading { start(repository: repository, reference: reference, git: git) }
    }

    func hide() { visible = false }

    func close() {
        generation = UUID()
        if let activeRepository { saved.removeValue(forKey: activeRepository)?.stop() }
        session = nil; error = nil; loading = false; visible = false
    }

    func restart(repository: Repository, reference: Ref?, git: GitService) {
        close()
        visible = true
        start(repository: repository, reference: reference, git: git)
    }

    private func start(repository: Repository, reference: Ref?, git: GitService) {
        let path = repository.path
        let request = UUID()
        generation = request
        loading = true; error = nil
        Task {
            do {
                let location = try await git.terminalLocation(path, selected: reference)
                guard generation == request, activeRepository == path else { return }
                let terminal = RepositoryTerminal(location: location)
                saved[path] = terminal
                session = terminal
                loading = false
            } catch {
                guard generation == request else { return }
                loading = false
                self.error = error.localizedDescription
            }
        }
    }
}

struct TerminalPanel: View {
    @ObservedObject var sessions: TerminalSessions
    let repository: Repository
    let restart: () -> Void
    @Environment(\.translucentWorkspace) private var translucent
    @State private var confirmRestart = false
    @State private var confirmClose = false

    var body: some View {
        Panel {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "terminal").foregroundStyle(Theme.accent)
                    Text("Terminal").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                    if let session = sessions.session {
                        TerminalStatus(session: session, repository: repository)
                    }
                    Spacer(minLength: 0)
                    GlyphButton(symbol: "arrow.clockwise", label: "Restart shell") {
                        if sessions.session?.running == true { confirmRestart = true } else { restart() }
                    }
                        .disabled(sessions.loading)
                    GlyphButton(symbol: "stop.circle", label: "Close terminal session") {
                        if sessions.session?.running == true { confirmClose = true } else { sessions.close() }
                    }
                    GlyphButton(symbol: "chevron.down", label: "Hide terminal", action: sessions.hide)
                }
                .padding(.horizontal, 10).frame(height: 36)
                .background(Theme.panelRaised.opacity(0.75))
                Rectangle().fill(Theme.border).frame(height: 1)
                if let session = sessions.session {
                    TerminalSurface(session: session, translucent: translucent)
                        .id(ObjectIdentifier(session))
                } else if let error = sessions.error {
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .confirmationDialog("Restart the shell? Running commands may stop.", isPresented: $confirmRestart) {
            Button("Restart shell", role: .destructive, action: restart)
        }
        .confirmationDialog("Close the shell? Running commands may stop.", isPresented: $confirmClose) {
            Button("Close terminal session", role: .destructive, action: sessions.close)
        }
    }
}

private struct TerminalStatus: View {
    @ObservedObject var session: RepositoryTerminal
    let repository: Repository

    private var branch: String {
        session.location.directory.standardizedFileURL.path == repository.path.standardizedFileURL.path
            ? repository.branch : session.location.branch
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(branch).font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.accent)
            Text(session.currentDirectory.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                .lineLimit(1).truncationMode(.middle)
            if !session.location.usesSelectedBranch, let requested = session.location.selectedReference {
                Image(systemName: "info.circle").foregroundStyle(Theme.amber)
                    .help("\(requested) has no checked-out worktree. This shell uses \(session.location.branch).")
                    .accessibilityLabel("Selected reference is not checked out; terminal opened in the current checkout")
            }
            if !session.running {
                Text(session.exitCode.map { "Exited (\($0))" } ?? "Shell closed")
                    .font(.system(size: 10)).foregroundStyle(Theme.amber)
            }
        }
    }
}

private struct TerminalSurface: NSViewRepresentable {
    @ObservedObject var session: RepositoryTerminal
    let translucent: Bool

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let view = session.view
        view.backgroundOpacity = translucent ? 0.82 : 1
        DispatchQueue.main.async { [weak view] in
            if let view { view.window?.makeFirstResponder(view) }
        }
        return view
    }

    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {
        let opacity: CGFloat = translucent ? 0.82 : 1
        if view.backgroundOpacity != opacity { view.backgroundOpacity = opacity }
    }
}
