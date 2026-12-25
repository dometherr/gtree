import GtreeCore
import SwiftUI

struct InteractiveRebaseView: View {
    @ObservedObject var model: WorkspaceModel
    let repository: URL
    let base: Commit
    @Bindable var session: RebasePlannerSession

    @AppStorage("translucentWindow") private var translucent = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var plan: InteractiveRebasePlan?
    @State private var todo: [RebaseInstruction] = []
    @State private var error: String?
    @State private var startError: String?
    @State private var blockedOperation: GitOperationState.Kind?
    @State private var inspectedCommitID: String?
    @State private var compactInspectorVisible = false
    @State private var inspectorExpanded = true
    @State private var preferredInspectorWidth: Double?
    @State private var reviewedFiles: [String: String] = [:]
    @State private var firstVisibleCommit: String?
    @State private var draggedCommit: String?
    @State private var destination: Insertion?
    @State private var wrapDiff = true

    private var useMaterial: Bool { translucent && !reduceTransparency }
    private var git: GitService { model.git }
    private var isCurrent: Bool {
        guard let plan, let repo = model.repo else { return false }
        return repo.path == repository && repo.headCommit == plan.head && repo.branch == plan.branch
            && repo.changes.isEmpty && repo.operation == nil && !model.busy
    }

    private var operationToReview: GitOperationState.Kind? {
        if model.repo?.path == repository, let active = model.repo?.operation { return active.kind }
        return blockedOperation
    }

    private var canStart: Bool { isCurrent && operationToReview == nil && plan?.accepts(todo) == true }
    private var selectedCommitID: String? { inspectedCommitID ?? plan?.instructions.first?.id }
    private var inspectedCommit: RebaseInstruction? {
        plan?.instructions.first { $0.id == selectedCommitID }
    }

    var body: some View {
        GeometryReader { geometry in
            let isWide = geometry.size.width >= 1_030
            let showPlan = isWide || !compactInspectorVisible
            let showInspector = (isWide ? inspectorExpanded : compactInspectorVisible) && inspectedCommit != nil
            let split = RebaseInspectorSplit(workspaceWidth: geometry.size.width, preferredWidth: preferredInspectorWidth)
            VStack(spacing: 0) {
                header(showInspectorControl: isWide && plan != nil)
                VStack(spacing: 12) {
                    HStack(spacing: 0) {
                        if showPlan {
                            planner
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        if isWide && showInspector {
                            PaneDivider(width: Binding(get: { split.width }, set: { preferredInspectorWidth = $0 }),
                                        renderedWidth: split.width, direction: -1,
                                        minimum: split.minimum, maximum: split.maximum, defaultWidth: split.defaultWidth,
                                        accessibilityName: "Resize rebase inspector")
                        }
                        if showInspector, let commit = inspectedCommit {
                            RebaseCommitInspector(repository: repository, commit: commit, git: git, detailOnly: !showPlan,
                                                  rememberedPath: $reviewedFiles[commit.id], wrap: $wrapDiff) {
                                compactInspectorVisible = false
                            }
                            .id(commit.id)
                            .frame(width: isWide ? split.width : nil)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    if showPlan { footer }
                }
                .padding(.horizontal, RebaseInspectorSplit.bodyInset).padding(.vertical, 12)
            }
        }
        .background {
            WorkspaceBackdrop(translucent: useMaterial, opaqueFill: Theme.panel,
                              translucentTitlebar: nil, showsGradients: false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .environment(\.translucentWorkspace, useMaterial)
        .preferredColorScheme(.dark)
        .alert(session.closePrompt?.title ?? "Rebase plan", isPresented: Binding(
            get: { session.closePrompt != nil }, set: { if !$0 { session.closePrompt = nil } }
        ), presenting: session.closePrompt) { prompt in
            Button("Keep Editing", role: .cancel) {}
            Button(prompt.discardTitle, role: .destructive, action: prompt.discard)
        } message: { prompt in
            Text(prompt.message)
        }
        .task {
            do {
                let loaded = try await git.interactiveRebasePlan(repository, base: base.id)
                try Task.checkCancellation()
                plan = loaded
                todo = loaded.instructions
            } catch {
                if !Task.isCancelled { self.error = capturePlanningError(error) }
            }
        }
    }

    private func header(showInspectorControl: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Interactive Rebase")
                    .font(.system(size: 19, weight: .semibold)).tracking(-0.5)
                    .foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                if let plan {
                    let boundaries = Text("Base ") + Text(base.short).foregroundColor(Theme.accent)
                        + Text(" · Original tip ") + Text(plan.head.prefix(8)).foregroundColor(Theme.accent)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Text(plan.branch).fixedSize()
                            boundaries.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(plan.branch).lineLimit(1).truncationMode(.middle)
                            boundaries
                        }
                    }
                    .font(.subheadline.monospaced()).foregroundStyle(Theme.secondary)
                }
            }
            WindowDragRegion()
                .frame(height: 47)
                .frame(minWidth: 42, maxWidth: .infinity)
                .accessibilityHidden(true)
            if showInspectorControl {
                Button {
                    inspectorExpanded.toggle()
                    if !inspectorExpanded { compactInspectorVisible = false }
                } label: {
                    Label(inspectorExpanded ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right")
                }
                .buttonStyle(SoftButton(active: inspectorExpanded, compact: true))
            }
            GlyphButton(symbol: "xmark", label: "Close rebase planner") { session.requestClose() }
                .keyboardShortcut("w", modifiers: .command)
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
        .background(Theme.panelRaised.opacity(useMaterial ? 0.92 : 1))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1).allowsHitTesting(false) }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var planner: some View {
        if let plan {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionTitle(text: "Commit order and actions")
                    CountBadge(value: todo.count)
                    Spacer(minLength: 0)
                    Text("Replay top to bottom").font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 6)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(todo) { instruction in
                            instructionRow(instruction)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $firstVisibleCommit)
                .compactScrollbars()
                .accessibilityLabel("Commit order and actions")
                if !plan.accepts(todo) {
                    Label("Keep at least one commit, and place a commit before a squash or fixup.",
                          systemImage: "exclamationmark.circle")
                        .foregroundStyle(Theme.amber).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if let error {
            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Theme.red)
        } else {
            ProgressView("Reading the commit range…")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            Rectangle().fill(Theme.border).frame(height: 1)
            if let operation = operationToReview {
                Button {
                    model.reviewOperation(in: repository)
                } label: {
                    Label("Show \(operation.rawValue) Controls", systemImage: "arrow.turn.up.left")
                }
                .buttonStyle(SoftButton(active: true))
                .disabled(model.repo?.path != repository || model.busy)
            } else if plan != nil {
                Text(isCurrent
                     ? "Starting rewrites commits on this branch. Any published history may diverge from the remote."
                     : "Return to this worktree with the original branch tip, a clean working tree, and no Git operation in progress.")
                    .font(.caption).foregroundStyle(isCurrent ? Theme.secondary : Theme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let startError {
                Text(startError).font(.caption).foregroundStyle(Theme.red).lineLimit(3)
            }
            HStack(spacing: 8) {
                Spacer()
                Button {
                    session.requestClose()
                } label: {
                    Text("Cancel").frame(width: 104)
                }
                .buttonStyle(SoftButton(minimumHeight: 36))
                .disabled(session.isStarting)
                .keyboardShortcut(.cancelAction)
                if let plan {
                    Button {
                        guard canStart else { return }
                        startError = nil
                        session.isStarting = true
                        model.run(.interactiveRebase(plan, todo), in: repository, onFailure: { error in
                            session.isStarting = false
                            startError = capturePlanningError(error)
                        }, onSuccess: {
                            session.finish()
                            model.navigate(.history)
                        })
                    } label: {
                        Text("Start Rebase").frame(width: 100)
                    }
                    .buttonStyle(AccentButton(minimumHeight: 36))
                    .disabled(!canStart)
                }
            }
        }
    }

    private func capturePlanningError(_ error: Error) -> String {
        if case .operationInProgress(let kind) = error as? InteractiveRebasePlanningError {
            blockedOperation = kind
        }
        return error.localizedDescription
    }

    private func instructionRow(_ instruction: RebaseInstruction) -> some View {
        let rowHeight: CGFloat = 52
        let isInspected = selectedCommitID == instruction.id
        return HStack(spacing: 8) {
            Capsule()
                .fill(draggedCommit == instruction.id ? Theme.accent : Theme.muted.opacity(0.65))
                .frame(width: 2, height: 16).frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: instruction.subject)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                    .lineLimit(1).help(instruction.subject)
                HStack(spacing: 8) {
                    Text(instruction.id.prefix(8)).font(.caption.monospaced()).foregroundStyle(Theme.accent)
                    Text(instruction.authorDate?.formatted(.dateTime.year().month(.abbreviated).day()) ?? "—")
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                }.lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            rowControls(instruction)
        }
        .padding(.horizontal, 6)
        .frame(height: rowHeight)
        .overlay(alignment: .leading) {
            if isInspected {
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 2, height: 24).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border.opacity(0.75)).frame(height: 1).allowsHitTesting(false) }
        .overlay(alignment: destination?.after == true ? .bottom : .top) {
            if destination?.target == instruction.id {
                Capsule().fill(Theme.accent).frame(height: 3).allowsHitTesting(false)
            }
        }
        .overlayPreferenceValue(RebaseRowControlBounds.self) { controls in
            if !controls.isEmpty {
                GeometryReader { row in
                    RebaseRowDragSource(excluded: controls.map { row[$0] }) {
                        inspect(instruction)
                    } didStart: {
                        draggedCommit = instruction.id
                    } didEnd: {
                        draggedCommit = nil
                        destination = nil
                    }
                    .accessibilityHidden(true)
                }
            }
        }
        .contentShape(Rectangle())
        .onDrop(of: [RebaseRowDragSource.type], delegate: RowDrop(
            target: instruction.id, rowHeight: rowHeight, draggedCommit: $draggedCommit, insertion: $destination, perform: drop
        ))
    }

    private func rowControls(_ instruction: RebaseInstruction) -> some View {
        let actionLabel = instruction.action.rawValue.capitalized
        let isInspected = selectedCommitID == instruction.id
        let canMoveEarlier = todo.first?.id != instruction.id
        let canMoveLater = todo.last?.id != instruction.id
        return HStack(spacing: 8) {
            GlyphButton(symbol: "doc.text.magnifyingglass", label: "Inspect changes in \(instruction.subject)") {
                inspect(instruction)
            }
            .background(isInspected ? Theme.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityAddTraits(isInspected ? .isSelected : [])
            .anchorPreference(key: RebaseRowControlBounds.self, value: .bounds) { [$0] }
            ReviewChooser(label: actionLabel, options: RebaseAction.allCases, selection: instruction.action,
                          action: { action in
                guard let current = todo.firstIndex(where: { $0.id == instruction.id }) else { return }
                todo[current].action = action
                updateDraft()
            }, expanded: true, compact: true, minimumHeight: 30) { action in
                Text(action.rawValue.capitalized).font(.system(size: 12)).foregroundStyle(Theme.text)
            }
            .frame(width: 91)
            .accessibilityLabel("Action for \(instruction.subject)")
            .accessibilityValue(actionLabel)
            .anchorPreference(key: RebaseRowControlBounds.self, value: .bounds) { [$0] }

            HStack(spacing: 2) {
                GlyphButton(symbol: "arrow.up", label: "Move \(instruction.subject) earlier") {
                    move(instruction.id, by: -1)
                }
                .disabled(!canMoveEarlier)
                .opacity(canMoveEarlier ? 1 : 0.4)
                .anchorPreference(key: RebaseRowControlBounds.self, value: .bounds) { [$0] }
                GlyphButton(symbol: "arrow.down", label: "Move \(instruction.subject) later") {
                    move(instruction.id, by: 1)
                }
                .disabled(!canMoveLater)
                .opacity(canMoveLater ? 1 : 0.4)
                .anchorPreference(key: RebaseRowControlBounds.self, value: .bounds) { [$0] }
            }
            .padding(2)
            .background(Theme.panelRaised.opacity(0.87), in: RoundedRectangle(cornerRadius: 8))
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func inspect(_ instruction: RebaseInstruction) {
        inspectedCommitID = instruction.id
        inspectorExpanded = true
        compactInspectorVisible = true
    }

    private func move(_ id: String, by offset: Int) {
        guard let index = todo.firstIndex(where: { $0.id == id }), todo.indices.contains(index + offset) else { return }
        todo.swapAt(index, index + offset)
        updateDraft()
    }

    private func updateDraft() {
        session.hasDraft = plan.map { $0.instructions != todo } ?? false
    }

    private func drop(_ id: String, at insertion: Insertion) -> Bool {
        guard id != insertion.target, let source = todo.firstIndex(where: { $0.id == id }),
              let destination = todo.firstIndex(where: { $0.id == insertion.target }) else { return false }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            todo.move(fromOffsets: IndexSet(integer: source), toOffset: destination + (insertion.after ? 1 : 0))
        }
        updateDraft()
        return true
    }

    private struct Insertion: Equatable {
        let target: String
        let after: Bool
    }

    private struct RowDrop: DropDelegate {
        let target: String
        let rowHeight: CGFloat
        @Binding var draggedCommit: String?
        @Binding var insertion: Insertion?
        let perform: (String, Insertion) -> Bool

        func validateDrop(info: DropInfo) -> Bool {
            draggedCommit != nil && draggedCommit != target
        }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard validateDrop(info: info) else { return DropProposal(operation: .forbidden) }
            insertion = placement(info)
            return DropProposal(operation: .move)
        }

        func dropExited(info: DropInfo) {
            if insertion?.target == target { insertion = nil }
        }

        func performDrop(info: DropInfo) -> Bool {
            defer { insertion = nil }
            guard validateDrop(info: info), let draggedCommit else { return false }
            return perform(draggedCommit, placement(info))
        }

        private func placement(_ info: DropInfo) -> Insertion {
            Insertion(target: target, after: info.location.y >= rowHeight / 2)
        }
    }
}

struct RebaseInspectorSplit {
    static let bodyInset: CGFloat = 16
    private let availableWidth: CGFloat
    private let preferredWidth: Double?
    let minimum: CGFloat = 390

    init(workspaceWidth: CGFloat, preferredWidth: Double?) {
        availableWidth = workspaceWidth - 2 * Self.bodyInset - 10 // Native PaneDivider width.
        self.preferredWidth = preferredWidth
    }

    var maximum: CGFloat { max(minimum, availableWidth - 440) }
    var defaultWidth: CGFloat { min(max(minimum, floor(availableWidth * 0.49)), maximum) }
    var width: CGFloat { min(max(minimum, preferredWidth ?? defaultWidth), maximum) }
}

private struct RebaseRowControlBounds: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] { [] }

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}
