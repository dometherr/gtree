import SwiftUI
import GtreeCore
import AppKit

struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    @State private var previewMode: PreviewMode = .unified
    @State private var diffScrollCache = DiffScrollCache()
    @StateObject private var terminals = TerminalSessions()
    @State private var sidebarWidth = UserDefaults.standard.object(forKey: "sidebarWidth") as? Double ?? 224.0
    @State private var inspectorWidth = UserDefaults.standard.object(forKey: "inspectorWidth") as? Double ?? 354.0
    @State private var terminalHeight = UserDefaults.standard.object(forKey: "terminalHeight") as? Double ?? TerminalPanelSizing.defaultHeight
    @State private var dockFrames = DockFrames()
    @State private var dockSize = CGSize(width: 454, height: 46)
    @AppStorage("controlDockX") private var dockX: Double?
    @AppStorage("controlDockY") private var dockY: Double?
    @AppStorage("translucentWindow") private var translucentWindow = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var translucent: Bool { translucentWindow && !reduceTransparency }
    private var motion: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.20) }
    var body: some View {
        GeometryReader { geometry in
            workspaceContent(size: geometry.size)
        }
        .background { WorkspaceBackdrop(translucent: translucent) }
        .environment(\.translucentWorkspace, translucent)
        .animation(motion, value: model.sidebarVisible)
        .animation(motion, value: model.inspectorVisible)
        .animation(motion, value: model.notice)
        .animation(motion, value: terminals.visible)
        .preferredColorScheme(.dark)
        .compactScrollbars()
        .frame(minWidth: 850, minHeight: 560)
        .sheet(isPresented: $model.showingRepositoryPicker) {
            RepositoryFolderPicker(startingAt: model.repositoryPickerStart, onOpen: model.openRepositories)
        }
        .sheet(item: $model.prompt) { prompt in PromptView(prompt: prompt) }
        .sheet(item: $model.branchPrompt) { prompt in BranchPromptView(prompt: prompt) }
        .onChange(of: model.repo?.path, initial: true) { _, path in terminals.selectRepository(path) }
        .onChange(of: model.repositoryTabs) { _, tabs in terminals.retainRepositories(Set(tabs.map(\.path))) }
        .onReceive(NotificationCenter.default.publisher(for: .gtreeHostingAccountsChanged)) { notification in
            if let accounts = notification.object as? [HostingAccount] { model.hostingAccountsChanged(accounts) }
        }
        .onDisappear { terminals.closeAll() }
        .task { await model.start() }
        .task(id: model.localReviewResult.flatMap { $0.stale ? nil : $0.id }) {
            await model.monitorLocalReview()
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(6)) } catch { break }
                await model.refreshIfIdle()
            }
        }
    }

    private func workspaceContent(size: CGSize) -> some View {
        let dockPlacement = DockPlacement(workspace: size, dock: dockSize)
        let automaticDock = dockPlacement.automatic(in: dockFrames, overviewVisible: model.overviewVisible)
        let reservedDockHeight = dockPlacement.savedCenter(x: dockX, y: dockY) == nil ? automaticDock.reservedHeight : 0
        return ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                workspaceHeader
                if let repo = model.repo, !model.showingWelcome {
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        let compactOverview = geometry.size.height < 390
                        let left = model.sidebarVisible ? min(max(180, sidebarWidth), max(180, width * 0.26)) : 52
                        let railGutter: CGFloat = model.sidebarVisible ? 0 : 9
                        let showGitInspector = model.inspectorVisible && model.tab != .files && model.tab != .reviews && model.tab != .compare && model.tab != .branchGraph
                        let inspectorLimit = max(250, width - left - railGutter - 340)
                        let right = showGitInspector ? min(max(250, inspectorWidth), inspectorLimit) : 0
                        HStack(alignment: .top, spacing: 0) {
                            if model.sidebarVisible {
                                Sidebar(model: model, repo: repo).frame(width: left).transition(.move(edge: .leading).combined(with: .opacity))
                                PaneDivider(width: $sidebarWidth, renderedWidth: left, direction: 1, minimum: 180, maximum: min(380, width * 0.31), defaultWidth: 224, onCommit: { UserDefaults.standard.set($0, forKey: "sidebarWidth") })
                            } else {
                                SidebarRail(model: model, repo: repo).frame(width: left).transition(.opacity)
                            }
                            VStack(spacing: 0) {
                                RepositoryHeader(repo: repo, compact: compactOverview)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .measureDockFrame(\.overview, compactOverview: compactOverview)
                                    .animation(motion) { $0.opacity(model.overviewVisible ? 1 : 0) }
                                    .frame(height: model.overviewVisible ? nil : 0, alignment: .top)
                                    .clipped()
                                    .accessibilityHidden(!model.overviewVisible)
                                    .allowsHitTesting(model.overviewVisible)
                                    .padding(.bottom, model.overviewVisible ? DockPlacement.rowSpacing : 0)
                                if reservedDockHeight > 0 {
                                    Color.clear.frame(height: reservedDockHeight)
                                        .accessibilityHidden(true)
                                        .allowsHitTesting(false)
                                }
                                GeometryReader { content in
                                    HStack(alignment: .top, spacing: 0) {
                                        center(repo).frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                                            .transition(.identity)
                                        if showGitInspector {
                                            PaneDivider(width: $inspectorWidth, renderedWidth: right, direction: -1, minimum: 250, maximum: min(600, inspectorLimit), defaultWidth: 354, onCommit: { UserDefaults.standard.set($0, forKey: "inspectorWidth") })
                                            Inspector(model: model, repo: repo).frame(width: right, height: content.size.height)
                                                .transition(.move(edge: .trailing).combined(with: .opacity))
                                        }
                                    }
                                    .frame(height: content.size.height, alignment: .top)
                                    .clipped()
                                }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                                .measureDockFrame(\.column)
                                .padding(.leading, railGutter)
                        }
                        .frame(height: geometry.size.height, alignment: .top)
                        .clipped()
                    }
                    .padding(.horizontal, 10).padding(.top, 7).padding(.bottom, terminals.visible ? 0 : 7)
                } else {
                    WorkspaceWelcome(model: model)
                }
                if terminals.visible, let repo = model.repo, !model.showingWelcome {
                    let height = TerminalPanelSizing.height(terminalHeight, in: size.height, overviewVisible: model.overviewVisible)
                    VStack(spacing: 0) {
                        TerminalDivider(height: $terminalHeight, renderedHeight: height, availableHeight: size.height, overviewVisible: model.overviewVisible, onCommit: { UserDefaults.standard.set($0, forKey: "terminalHeight") })
                        TerminalPanel(sessions: terminals, repository: repo) {
                            terminals.restart(repository: repo, reference: model.ref, git: model.git)
                        }
                        .frame(height: height)
                    }
                    .padding(.horizontal, 10).padding(.bottom, 7)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                workspaceFooter
            }
            if model.repo != nil && !model.showingWelcome {
                FloatingControlDock(positionX: $dockX, positionY: $dockY, dockSize: $dockSize,
                                    defaultCenter: automaticDock.center) {
                    viewControls
                    dockDivider
                    gitActions
                }
            }
            if let notice = model.notice {
                WorkspaceNoticeContent(message: notice, failed: model.noticeError, dismissLabel: "Dismiss") {
                    model.notice = nil
                }
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
                .frame(maxWidth: 440, alignment: .trailing)
                .padding(.trailing, 24).padding(.bottom, 55)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .coordinateSpace(name: DockFrames.space)
        .onPreferenceChange(DockFrames.self) { [frames = $dockFrames] sample in
            let current = frames.wrappedValue
            let next = current.updating(with: sample)
            if next != current { frames.wrappedValue = next }
        }
    }

    @ViewBuilder private func center(_ repo: Repository) -> some View {
        if let operation = repo.operation, model.tab == .changes || model.tab == .history {
            VStack(spacing: 8) {
                OperationControls(model: model, repository: repo.path, state: operation, showsResolver: model.tab == .changes)
                tabContent(repo)
            }
        } else {
            tabContent(repo)
        }
    }

    @ViewBuilder private func tabContent(_ repo: Repository) -> some View {
        switch model.tab {
        case .history: HistoryView(model: model, repo: repo)
        case .changes: DiffWorkspace(model: model, mode: $previewMode, scrollCache: diffScrollCache)
        case .activity: ActivityView(model: model)
        case .branchGraph:
            BranchGraphView(git: model.git, repository: repo, returnToHistory: { model.navigate(.history) })
                .id(repo.path)
        case .files: BranchFilesView(model: model, repo: repo).id(repo.path)
        case .compare: BranchComparisonView(model: model, repository: repo).id(repo.path)
        case .reviews:
            HostedReviewWorkspace(model: model.reviewSession(for: repo.path), repository: repo, inspectorVisible: $model.inspectorVisible) { remote in
                model.run(.fetchRemote(remote), in: repo.path)
            }.id(repo.path)
        }
    }

    private var workspaceHeader: some View {
        HStack(spacing: 12) {
            repositoryTabs.frame(maxWidth: .infinity, alignment: .leading)
            WindowDragRegion().frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12).frame(height: 42)
    }

    private var viewControls: some View {
        Group {
            DockIconButton(symbol: "sidebar.left", label: model.sidebarVisible ? "Collapse sidebar" : "Expand sidebar",
                           active: model.sidebarVisible) { model.sidebarVisible.toggle() }
                .keyboardShortcut("1", modifiers: [.command, .option])
            DockIconButton(symbol: "magnifyingglass", label: "Quick actions", active: model.palette) { model.palette.toggle() }
                .popover(isPresented: $model.palette, arrowEdge: .top) { PaletteView(model: model) }
                .keyboardShortcut("k", modifiers: .command)
            DockIconButton(symbol: "rectangle.topthird.inset.filled", label: model.overviewVisible ? "Hide overview" : "Show overview",
                           active: model.overviewVisible) { model.overviewVisible.toggle() }
            let inspectorAvailable = model.tab != .files && model.tab != .branchGraph
            DockIconButton(symbol: "sidebar.right", label: model.inspectorVisible ? "Hide inspector" : "Show inspector",
                           active: model.inspectorVisible && inspectorAvailable) {
                model.inspectorVisible.toggle()
            }.disabled(!inspectorAvailable)
            DockIconButton(symbol: "terminal", label: terminals.visible ? "Hide terminal" : "Show terminal", active: terminals.visible) {
                if let repo = model.repo { terminals.toggle(repository: repo, reference: model.ref, git: model.git) }
            }.disabled(model.repo == nil).keyboardShortcut("j", modifiers: .command)
        }
    }

    private var repositoryTabs: some View {
        HStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                repositoryTabItems.fixedSize(horizontal: true, vertical: false)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { repositoryTabItems }
                        .onChange(of: model.repo?.path, initial: true) { _, path in
                            if let path { proxy.scrollTo(path.path, anchor: .center) }
                        }
                }
            }
            DockIconButton(symbol: "plus", label: "Add repository tab", action: model.chooseRepository)
                .disabled(model.busy)
            RecentRepositoryMenu(model: model, compact: true)
        }
    }

    private var repositoryTabItems: some View {
        HStack(spacing: 4) {
            ForEach(model.repositoryTabs) { entry in
                let active = model.repo?.path == entry.path
                HStack(spacing: 0) {
                    Button { model.switchRepository(entry) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: active ? "folder.fill" : "folder")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(active ? Theme.accent : Theme.muted)
                            Text(entry.name)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .foregroundStyle(active ? Theme.text : Theme.secondary)
                        .padding(.leading, 9).padding(.trailing, 5).frame(height: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(InteractiveStyle())
                    .accessibilityLabel(entry.name)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help(entry.path.path)
                    Button { model.closeRepository(entry) } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.muted).frame(width: 24, height: 30)
                            .contentShape(Rectangle())
                    }.buttonStyle(InteractiveStyle()).iconAction("Close \(entry.name)")
                }
                .frame(maxWidth: 148)
                .background(active ? Theme.panelRaised.opacity(translucent ? 0.72 : 1) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottom) {
                    if active { Capsule().fill(Theme.accent).frame(height: 2).padding(.horizontal, 9) }
                }
                .contextMenu {
                    ForEach(RepositoryTabCloseAction.allCases, id: \.self) { action in
                        Button(action.rawValue) { model.closeRepositories(action, clicked: entry) }
                            .disabled(model.busy || action.targets(in: model.repositoryTabs, clicked: entry).isEmpty)
                    }
                }
                .id(entry.id)
                .disabled(model.busy)
            }
        }.padding(.vertical, 3)
    }

    private var gitActions: some View {
        Group {
            DockIconButton(symbol: "arrow.clockwise", label: "Fetch") { model.run(.fetch) }
            DockIconButton(symbol: "arrow.down.to.line", label: "Pull") { model.run(.pull) }
            DockIconButton(symbol: "arrow.up.to.line", label: "Push") {
                model.confirm("Push changes", "Push committed changes to the configured upstream remote.", action: .push)
            }
            dockDivider
            DockIconButton(symbol: "arrow.branch", label: "Branch", action: model.newBranch)
            DockIconButton(symbol: "archivebox", label: "Stash", action: model.newStash)
            Menu {
                Button("Merge branch…", action: model.mergeBranch)
                Button("Open repositories…", action: model.chooseRepository)
                Button("Open sample", action: model.openDemo)
                Button("Refresh", action: model.refresh)
                Button("Welcome & setup") { model.showingWelcome = true }
                SettingsLink { Text("Accounts and AI settings…") }
                Divider()
                Menu("Panel widths") {
                    Button("Compact") { sidebarWidth = 190; inspectorWidth = 275 }
                    Button("Balanced") { sidebarWidth = 224; inspectorWidth = 354 }
                    Button("Wide inspector") { sidebarWidth = 224; inspectorWidth = 510 }
                }
                Button("Zoom window") { WindowZoom.toggle(NSApp.keyWindow) }
                Toggle("Translucent window", isOn: $translucentWindow)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.secondary).frame(width: 32, height: 32)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: 32, height: 32).iconAction("More actions")
        }.disabled(model.repo == nil || model.busy)
    }

    private var dockDivider: some View {
        Rectangle().fill(Theme.muted.opacity(0.2)).frame(width: 1, height: 20).padding(.horizontal, 3)
    }

    private var workspaceFooter: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                if model.busy {
                    ProgressView().controlSize(.mini)
                    Text("Git operation in progress").lineLimit(1)
                } else if let repo = model.repo, let operation = repo.operation, !model.showingWelcome {
                    Button {
                        model.reviewOperation(in: repo.path)
                    } label: {
                        let count = operation.paths.count
                        let conflicts = count == 1 ? "1 conflict" : "\(count) conflicts"
                        Label("\(operation.kind.rawValue) paused · \(conflicts)", systemImage: "pause.circle")
                            .foregroundStyle(Theme.amber)
                            .lineLimit(1)
                    }
                    .buttonStyle(InteractiveStyle())
                    .accessibilityHint("Open \(operation.kind.rawValue.lowercased()) controls in History")
                    .help("Open \(operation.kind.rawValue.lowercased()) controls")
                    .fixedSize()
                } else {
                    EmeraldDot()
                    Text("Ready").foregroundStyle(Theme.accent).lineLimit(1)
                }
                if let repo = model.repo {
                    Text("·").foregroundStyle(Theme.muted)
                    Text(repo.branch).fontDesign(.monospaced).lineLimit(1).truncationMode(.middle)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                if let repo = model.repo { Text(repo.version).lineLimit(1).truncationMode(.tail) }
                Text("·")
                Text("Gtree \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                    .foregroundStyle(Theme.muted).fixedSize(horizontal: true, vertical: false)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, 16).padding(.bottom, 5).frame(height: 45)
    }

}

