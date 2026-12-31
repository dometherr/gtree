import SwiftUI
import GtreeCore

struct HistoryView: View {
    @ObservedObject var model: WorkspaceModel
    let repo: Repository
    @FocusState private var searchFocused: Bool
    @State private var squashPlan: CommitSquashPlan?
    @State private var squashCount = 0
    @State private var loadingSquash = false
    @State private var rebaseAnchor = NSView()
    private let rowHeight: CGFloat = 48

    var body: some View {
        let presentation = model.historyPresentation(for: repo)
        Panel {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Commit history").font(.system(size: 19, weight: .semibold)).tracking(-0.5).foregroundStyle(Theme.text)
                        Text("\(presentation.commits.count) commits · " + (model.ref?.name ?? "All references"))
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Button(action: model.openBranchGraph) {
                        Label("Branch Graph", systemImage: WorkspaceTab.branchGraph.icon)
                    }.buttonStyle(SoftButton(compact: true))
                        .disabled(squashPlan != nil || model.busy)
                    GlyphButton(symbol: "arrow.clockwise", label: "Refresh history", action: model.refresh)
                }.padding(16)
                searchControls
                rebaseFeedback
                if let plan = squashPlan { squashBar(plan) }
                GeometryReader { geometry in
                    let graphWidth: CGFloat = 94
                    let showAuthor = geometry.size.width > 590
                    VStack(spacing: 0) {
                        tableHeader(graphWidth: graphWidth, showAuthor: showAuthor)
                        ScrollView(showsIndicators: true) {
                            LazyVStack(spacing: 0) {
                                if squashPlan == nil && model.ref == nil && model.query.isEmpty { workingRow(graphWidth: graphWidth, showAuthor: showAuthor) }
                                let commits = presentation.commits
                                let rows = presentation.rows
                                ForEach(Array(commits.enumerated()), id: \.element.id) { index, commit in
                                    commitRow(commit, graph: rows[index], graphWidth: graphWidth, showAuthor: showAuthor)
                                }
                                if repo.hasMoreCommits {
                                    Button(action: model.loadMoreHistory) {
                                        Label("Load more commits", systemImage: "arrow.down.circle")
                                            .frame(maxWidth: .infinity)
                                    }.buttonStyle(SoftButton()).disabled(model.busy).padding(14)
                                }
                                if commits.isEmpty {
                                    VStack(spacing: 10) {
                                        Image(systemName: "magnifyingglass").font(.system(size: 26)).foregroundStyle(Theme.muted)
                                        Text("No commits found").foregroundStyle(Theme.secondary).font(.system(size: 13))
                                    }.frame(maxWidth: .infinity).padding(35)
                                }
                            }.compactScrollbars()
                        }
                        HStack {
                            HStack(spacing: 6) {
                                Circle().stroke(Theme.accent, lineWidth: 1.5).frame(width: 7, height: 7)
                                Text("Parent lineage")
                            }
                            Spacer()
                            Text("Topological order")
                        }
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 15).frame(height: 34)
                        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(alignment: .topLeading) {
            RebasePlannerWindow.Anchor(view: rebaseAnchor)
                .frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of: repo.path) { _, _ in cancelSquash() }
        .onChange(of: repo.headCommit) { _, _ in cancelSquash() }
        .onChange(of: repo.changes) { _, changes in if !changes.isEmpty { cancelSquash() } }
        .onChange(of: model.ref?.id) { _, reference in if reference != nil { cancelSquash() } }
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).font(.system(size: 13))
                TextField("Search commits, authors, hashes", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.text)
                    .focused($searchFocused)
                    .disabled(squashPlan != nil)
                if !model.query.isEmpty {
                    GlyphButton(symbol: "xmark.circle.fill", label: "Clear search") { model.query = "" }.frame(width: 21, height: 21)
                } else {
                    Text("⌘ F").font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 11).frame(height: 35)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border).allowsHitTesting(false))
            if let ref = model.ref {
                Button { model.ref = nil } label: {
                    HStack(spacing: 6) {
                        Text("Filter: \(ref.name)").lineLimit(1).truncationMode(.middle)
                        Image(systemName: "xmark")
                    }.frame(maxWidth: 220)
                }
                .buttonStyle(SoftButton(compact: true))
                .help("Clear filter: \(ref.name)")
                .accessibilityLabel("Clear filter: \(ref.name)")
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 13)
        .background {
            Button("Search") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden()
        }
    }

    @ViewBuilder private var rebaseFeedback: some View {
        switch model.rebaseFeedback {
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("Checking rebase range…").foregroundStyle(Theme.secondary)
                Spacer()
                Button("Cancel", action: model.clearRebaseCheck).buttonStyle(SoftButton(compact: true))
            }
            .font(.caption).padding(.horizontal, 16).padding(.bottom, 12)
        case .blocked(let message, let reviewChanges):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(Theme.amber).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Interactive Rebase").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                        Text(message).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    GlyphButton(symbol: "xmark", label: "Dismiss rebase guidance", action: model.clearRebaseCheck)
                }
                if reviewChanges {
                    Button("Review Changes", action: model.reviewChangesForRebase)
                        .buttonStyle(SoftButton(active: true, compact: true))
                }
            }
            .padding(10)
            .background(Theme.amber.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 16).padding(.bottom, 12)
        case nil:
            EmptyView()
        }
    }

    private func startSquash(_ anchor: Commit) {
        let path = repo.path
        loadingSquash = true
        Task { @MainActor in
            defer { loadingSquash = false }
            do {
                let plan = try await model.git.squashPlan(path, anchor: anchor.id)
                guard model.repo?.path == path, model.repo?.headCommit == plan.head, model.tab == .history else { return }
                model.ref = nil; model.query = ""
                squashPlan = plan
                squashCount = 0
            } catch { if model.repo?.path == path { model.show(error.localizedDescription, error: true) } }
        }
    }

    private func cancelSquash() {
        squashPlan = nil
        squashCount = 0
    }

    private func squashBar(_ plan: CommitSquashPlan) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.merge").foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("Merge commits · \(squashCount + 1) selected").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Text("Select the newest commit to include on \(plan.branch).")
                    .font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Cancel", action: cancelSquash).buttonStyle(SoftButton(compact: true))
            Button("Merge commits") {
                model.confirmSquash(plan, count: squashCount)
            }.buttonStyle(AccentButton()).disabled(squashCount == 0 || model.busy)
        }.padding(12).background(Theme.accent.opacity(0.06))
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private func tableHeader(graphWidth: CGFloat, showAuthor: Bool) -> some View {
        HStack(spacing: 9) {
            SectionTitle(text: "Graph").frame(width: graphWidth - 5, alignment: .leading)
            SectionTitle(text: "Commit").frame(maxWidth: .infinity, alignment: .leading)
            if showAuthor { SectionTitle(text: "Author").frame(width: 110, alignment: .leading) }
            SectionTitle(text: "Date").frame(width: 65, alignment: .trailing)
        }.padding(.horizontal, 14).frame(height: 31)
            .background(Theme.canvas.opacity(0.43))
            .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private func workingRow(graphWidth: CGFloat, showAuthor: Bool) -> some View {
        let selected = model.commit == nil
        return Button { model.selectWorktree() } label: {
            HStack(spacing: 9) {
                HStack {
                    ZStack {
                        Circle().fill(Theme.accent.opacity(0.12)).frame(width: 20, height: 20)
                        Circle().stroke(Theme.accent, lineWidth: 1.5).frame(width: 9, height: 9)
                    }.padding(.leading, 4)
                    Spacer()
                }.frame(width: graphWidth - 5)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Working directory").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(selected ? Theme.accent : Theme.text)
                    Text(repo.changes.isEmpty ? "Working tree clean" : "\(repo.changes.count) uncommitted changes")
                        .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if showAuthor {
                    HStack(spacing: 5) { EmeraldDot(); Text("Uncommitted").font(.system(size: 10)).foregroundStyle(Theme.secondary) }
                        .frame(width: 110, alignment: .leading)
                }
                Text("Now").font(.system(size: 11)).foregroundStyle(Theme.secondary).frame(width: 65, alignment: .trailing)
            }.padding(.horizontal, 14).frame(height: rowHeight)
                .background(selected ? Theme.panelRaised.opacity(0.88) : Theme.canvas.opacity(0.35))
                .overlay(alignment: .leading) { if selected { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 2, height: 25).padding(.leading, 1) } }
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                .contentShape(Rectangle())
        }.buttonStyle(InteractiveStyle())
    }

    private func commitRow(_ commit: Commit, graph: GraphRow, graphWidth: CGFloat, showAuthor: Bool) -> some View {
        let descendantIndex = squashPlan?.descendants.firstIndex(of: commit.id)
        let anchor = squashPlan?.anchor == commit.id
        let selectedForSquash = anchor || (descendantIndex.map { $0 < squashCount } ?? false)
        let selected = squashPlan == nil ? model.commit?.id == commit.id : selectedForSquash
        return Button {
            if squashPlan != nil {
                if let descendantIndex { squashCount = squashCount == descendantIndex + 1 ? descendantIndex : descendantIndex + 1 }
            } else { model.select(commit) }
        } label: {
            HStack(spacing: 9) {
                GraphCell(row: graph, selected: selected).frame(width: graphWidth - 5, height: rowHeight)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if squashPlan != nil && (anchor || descendantIndex != nil) {
                            Image(systemName: selectedForSquash ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 12)).foregroundStyle(selectedForSquash ? Theme.accent : Theme.muted)
                        }
                        Text(commit.subject).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 6) {
                        Text(commit.short).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                        ForEach(Array(commit.refs.prefix(2)), id: \.self) { ref in RefPill(ref: ref) }
                        if commit.parents.count > 1 { Image(systemName: "arrow.triangle.branch").font(.system(size: 9)).foregroundStyle(Theme.muted) }
                    }.lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).clipped()
                if showAuthor {
                    HStack(spacing: 6) {
                        Avatar(commit: commit)
                        Text(commit.author).font(.system(size: 10.5)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }.frame(width: 110, alignment: .leading)
                }
                Text(commit.date?.formatted(.dateTime.month(.abbreviated).day()) ?? "—")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.muted)
                    .frame(width: 65, alignment: .trailing)
            }.padding(.horizontal, 14)
                .frame(height: rowHeight)
                .background(selectedForSquash ? Theme.accent.opacity(0.12) : selected ? Theme.panelRaised.opacity(0.88) : Theme.canvas.opacity(0.35))
                .overlay(alignment: .leading) { if selected { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 2, height: 25).padding(.leading, 1) } }
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.border.opacity(0.65)).frame(height: 0.5) }
                .contentShape(Rectangle())
        }.buttonStyle(InteractiveStyle())
            .help(commit.subject)
            .contextMenu {
                if let operation = repo.operation {
                    Button("Show \(operation.kind.rawValue) Controls") {
                        model.reviewOperation(in: repo.path, workspace: rebaseAnchor.window)
                    }.disabled(model.busy)
                } else {
                    Button("Interactive Rebase from Here…") {
                        model.openRebasePlanner(from: commit.id, in: repo.path, workspace: rebaseAnchor.window)
                    }.disabled(model.busy)
                }
                Button("Merge with…") { startSquash(commit) }
                    .disabled(model.busy || loadingSquash)
                Divider()
                Button("Copy commit hash") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(commit.id, forType: .string) }
                Button("Cherry-pick") { model.confirm("Cherry-pick commit", "Apply \(commit.short) to \(repo.branch).", action: .cherryPick(commit.id)) }
                Button("Revert") { model.confirm("Revert commit", "Create a new commit reversing \(commit.short).", action: .revert(commit.id)) }
            }
    }
}

struct RefPill: View {
    let ref: String
    var body: some View {
        let current = ref.hasPrefix("HEAD")
        let tag = ref.hasPrefix("tag: ")
        let tint = current ? Theme.accent : tag ? Theme.amber : Theme.secondary
        HStack(spacing: 3) {
            Image(systemName: tag ? "tag" : "arrow.branch").font(.system(size: 8, weight: .medium))
            Text(ref.replacingOccurrences(of: "HEAD -> ", with: "").replacingOccurrences(of: "tag: ", with: ""))
                .font(.system(size: 9, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(tint).padding(.horizontal, 5).padding(.vertical, 2)
        .background(current ? Theme.accent.opacity(0.10) : Theme.soft, in: RoundedRectangle(cornerRadius: 4))
    }
}

struct Avatar: View {
    let commit: Commit
    var body: some View {
        let colors = [Color(hex: 0x63558D), Color(hex: 0x476D88), Color(hex: 0x8A6351), Color(hex: 0x626575)]
        let index = Int(commit.author.utf8.first ?? 0) % colors.count
        Text(commit.initials).font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.text)
            .frame(width: 21, height: 21).background(colors[index], in: Circle())
    }
}
