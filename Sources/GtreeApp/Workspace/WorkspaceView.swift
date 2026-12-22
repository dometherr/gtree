import SwiftUI
import GtreeCore
import AppKit

struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    @State private var previewMode: PreviewMode = .unified
    @State private var diffScrollCache = DiffScrollCache()
    @StateObject private var terminals = TerminalSessions()
    @AppStorage("sidebarWidth") private var sidebarWidth = 224.0
    @AppStorage("inspectorWidth") private var inspectorWidth = 354.0
    @AppStorage("translucentWindow") private var translucentWindow = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var translucent: Bool { translucentWindow && !reduceTransparency }
    private var motion: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.20) }
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                topbar
                repositoryTabBar
                if let repo = model.repo {
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        let left = model.sidebarVisible ? min(max(180, sidebarWidth), max(180, width * 0.26)) : 52
                        let right = model.inspectorVisible && model.tab != .files ? min(max(250, inspectorWidth), max(250, width - left - 340)) : 0
                        HStack(alignment: .top, spacing: 0) {
                            if model.sidebarVisible {
                                Sidebar(model: model, repo: repo).frame(width: left).transition(.move(edge: .leading).combined(with: .opacity))
                                PaneDivider(width: $sidebarWidth, renderedWidth: left, direction: 1, minimum: 180, maximum: min(380, width * 0.31), defaultWidth: 224)
                            } else {
                                SidebarRail(model: model, repo: repo).frame(width: left).transition(.opacity)
                            }
                            VStack(spacing: 9) {
                                if model.overviewVisible { RepositoryHeader(repo: repo).transition(.opacity.combined(with: .move(edge: .top))) }
                                HStack(alignment: .top, spacing: 0) {
                                    center(repo).frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                                        .transition(.opacity)
                                    if model.inspectorVisible && model.tab != .files {
                                        PaneDivider(width: $inspectorWidth, renderedWidth: right, direction: -1, minimum: 250, maximum: max(250, min(600, width - left - 340)), defaultWidth: 354)
                                        Inspector(model: model, repo: repo).frame(width: right).transition(.move(edge: .trailing).combined(with: .opacity))
                                    }
                                }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .padding(.horizontal, 10).padding(.top, 7).padding(.bottom, 7)
                } else {
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.large).opacity(model.busy ? 1 : 0)
                        Text("Open a repository").font(.system(size: 25, weight: .semibold)).foregroundStyle(Theme.text)
                        Button("Choose repository…", action: model.chooseRepository).buttonStyle(AccentButton())
                        RecentRepositoryMenu(model: model)
                        Button("Explore sample repository", action: model.openDemo).buttonStyle(SoftButton())
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if terminals.visible, let repo = model.repo {
                    TerminalPanel(sessions: terminals, repository: repo) {
                        terminals.restart(repository: repo, reference: model.ref, git: model.git)
                    }
                    .frame(height: 238)
                    .padding(.horizontal, 10).padding(.bottom, 7)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                statusbar
            }
            if let notice = model.notice {
                HStack(spacing: 10) {
                    Image(systemName: model.noticeError ? "exclamationmark.circle" : "checkmark.circle.fill")
                        .foregroundStyle(model.noticeError ? Theme.red : Theme.accent)
                    Text(notice).font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(4)
                    GlyphButton(symbol: "xmark", label: "Dismiss") { model.notice = nil }
                }
                .padding(11).frame(maxWidth: 440, alignment: .leading)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
                .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
                .padding(.trailing, 24).padding(.bottom, 42)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background { WorkspaceBackdrop(translucent: translucent) }
        .environment(\.translucentWorkspace, translucent)
        .animation(motion, value: model.sidebarVisible)
        .animation(motion, value: model.inspectorVisible)
        .animation(motion, value: model.overviewVisible)
        .animation(motion, value: model.tab)
        .animation(motion, value: model.repo?.path)
        .animation(motion, value: model.notice)
        .animation(motion, value: terminals.visible)
        .preferredColorScheme(.dark)
        .frame(minWidth: 850, minHeight: 560)
        .sheet(item: $model.prompt) { prompt in PromptView(prompt: prompt) }
        .sheet(item: $model.branchPrompt) { prompt in BranchPromptView(prompt: prompt) }
        .sheet(isPresented: $model.palette) { PaletteView(model: model) }
        .onChange(of: model.repo?.path, initial: true) { _, path in terminals.selectRepository(path) }
        .onChange(of: model.repositoryTabs) { _, tabs in terminals.retainRepositories(Set(tabs.map(\.path))) }
        .onDisappear { terminals.closeAll() }
        .task { await model.start() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(6)) } catch { break }
                await model.refreshIfIdle()
            }
        }
    }

    @ViewBuilder private func center(_ repo: Repository) -> some View {
        switch model.tab {
        case .history: HistoryView(model: model, repo: repo)
        case .changes: DiffWorkspace(model: model, mode: $previewMode, scrollCache: diffScrollCache)
        case .activity: ActivityView(model: model)
        case .files: BranchFilesView(model: model, repo: repo)
        }
    }

    private var topbar: some View {
        GeometryReader { geometry in
            topbarContent(compact: geometry.size.width < 1050)
        }.frame(height: 44)
    }

    private func topbarContent(compact: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accent)
                Text("gtree").font(.system(size: 21, weight: .semibold)).tracking(-0.8).foregroundStyle(Theme.text)
            }
            GlyphButton(symbol: "sidebar.left", label: model.sidebarVisible ? "Collapse sidebar" : "Expand sidebar") { model.sidebarVisible.toggle() }
            Rectangle().fill(Theme.border).frame(width: 1, height: 22)
            HStack(spacing: 3) {
                toolbarAction("arrow.clockwise", "Fetch", compact: compact) { model.run(.fetch) }
                toolbarAction("arrow.down.to.line", "Pull", compact: compact) { model.run(.pull) }
                toolbarAction("arrow.up.to.line", "Push", compact: compact) { model.confirm("Push changes", "Push committed changes to the configured upstream remote.", action: .push) }
                Rectangle().fill(Theme.border).frame(width: 1, height: 22).padding(.horizontal, 3)
                toolbarAction("arrow.branch", "Branch", compact: compact, action: model.newBranch)
                toolbarAction("archivebox", "Stash", compact: compact, action: model.newStash)
                Menu {
                    Button("Merge branch…", action: model.mergeBranch)
                    Button("Open repositories…", action: model.chooseRepository)
                    Button("Open sample", action: model.openDemo)
                    Button("Refresh", action: model.refresh)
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
                        .foregroundStyle(Theme.secondary).frame(width: 27, height: 28)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .pointerTarget()
            }.fixedSize(horizontal: true, vertical: false)
                .disabled(model.repo == nil || model.busy)
            WindowDragRegion().frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
            Button { model.palette = true } label: {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12))
                    if !compact { Text("Quick actions").font(.system(size: 11)) }
                    Text("⌘ K").font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.muted).padding(.leading, 4)
                }
            }.buttonStyle(GlassToolbarButtonStyle()).keyboardShortcut("k", modifiers: .command)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Quick actions").help("Quick actions · ⌘ K")
            GlyphButton(symbol: model.overviewVisible ? "rectangle.topthird.inset.filled" : "rectangle.topthird.inset", label: "Toggle overview") { model.overviewVisible.toggle() }
            GlyphButton(symbol: "sidebar.right", label: "Toggle inspector") { model.inspectorVisible.toggle() }.disabled(model.tab == .files)
            GlyphButton(symbol: terminals.visible ? "terminal.fill" : "terminal", label: "Toggle terminal") {
                if let repo = model.repo { terminals.toggle(repository: repo, reference: model.ref, git: model.git) }
            }.disabled(model.repo == nil).keyboardShortcut("j", modifiers: .command)
        }
        .frame(height: 44)
        .padding(.horizontal, 15)
    }

    private var repositoryTabBar: some View {
        HStack(spacing: 7) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(model.repositoryTabs) { entry in
                        let active = model.repo?.path == entry.path
                        HStack(spacing: 1) {
                            Button { model.switchRepository(entry) } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "folder").font(.system(size: 11, weight: .medium))
                                    Text(entry.name).font(.system(size: 12, weight: active ? .semibold : .medium)).lineLimit(1)
                                }.foregroundStyle(active ? Theme.text : Theme.secondary)
                                    .padding(.leading, 12).padding(.trailing, 8).frame(height: 31)
                            }.buttonStyle(InteractiveStyle()).help(entry.path.path)
                            Button { model.closeRepository(entry) } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.muted)
                                    .frame(width: 26, height: 31)
                            }.buttonStyle(InteractiveStyle()).help("Close \(entry.name)").accessibilityLabel("Close \(entry.name)")
                        }
                        .background(active ? Theme.panelRaised.opacity(0.85) : Theme.canvas.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(alignment: .bottom) {
                            if active { Capsule().fill(Theme.accent).frame(height: 2).padding(.horizontal, 8) }
                        }
                        .disabled(model.busy)
                    }
                }.padding(.vertical, 3)
            }
            .frame(maxWidth: min(900, CGFloat(max(1, model.repositoryTabs.count)) * 123))
            .fixedSize(horizontal: false, vertical: true)
            GlyphButton(symbol: "plus", label: "Add repository tab", action: model.chooseRepository)
                .disabled(model.busy)
            RecentRepositoryMenu(model: model, compact: true)
            Spacer(minLength: 0)
        }.padding(.horizontal, 12).frame(height: 38)
            .background(Theme.canvas.opacity(translucent ? 0.42 : 1))
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1).allowsHitTesting(false) }
    }

    private func toolbarAction(_ symbol: String, _ title: String, compact: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                if !compact { Text(title).lineLimit(1) }
            }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.secondary).padding(.horizontal, 7).padding(.vertical, 7)
                .contentShape(Rectangle())
        }.buttonStyle(InteractiveStyle()).accessibilityLabel(title).help(title)
    }

    private var statusbar: some View {
        HStack(spacing: 9) {
            if model.busy { ProgressView().controlSize(.mini) } else { EmeraldDot() }
            Text(model.busy ? "Git operation in progress" : "Ready").foregroundStyle(model.busy ? Theme.secondary : Theme.accent)
            if let repo = model.repo {
                Text("·").foregroundStyle(Theme.muted)
                Text(repo.branch).fontDesign(.monospaced)
                Spacer()
                Text(repo.version).lineLimit(1)
            } else { Spacer() }
            Text("·")
            Text("Gtree \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")").foregroundStyle(Theme.muted)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, 20).frame(height: 27)
    }
}

