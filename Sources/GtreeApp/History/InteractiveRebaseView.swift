import GtreeCore
import SwiftUI
import UniformTypeIdentifiers

struct InteractiveRebaseView: View {
    let repository: URL
    let base: Commit
    let git: GitService
    let start: (InteractiveRebasePlan, [RebaseInstruction]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.translucentWorkspace) private var translucent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var plan: InteractiveRebasePlan?
    @State private var todo: [RebaseInstruction] = []
    @State private var error: String?
    @State private var reviewedCommit: RebaseInstruction?
    @State private var reviewedFiles: [String: String] = [:]
    @State private var firstVisibleCommit: String?
    @State private var dropTarget: String?
    @State private var dragSession = UUID()

    private var useMaterial: Bool { translucent && !reduceTransparency }
    private var minimumSize: CGSize { CGSize(width: 480, height: 390) }

    var body: some View {
        GeometryReader { geometry in
            let showSideBySide = geometry.size.width >= 1_030
            let showPlan = reviewedCommit == nil || showSideBySide
            VStack(spacing: 14) {
                header
                HStack(spacing: 14) {
                    if showPlan {
                        planner
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    if let commit = reviewedCommit {
                        RebaseCommitInspector(repository: repository, commit: commit, git: git, detailOnly: !showPlan,
                                              rememberedPath: $reviewedFiles[commit.id]) {
                            reviewedCommit = nil
                        }
                        .id(commit.id)
                        .frame(width: showSideBySide ? floor(geometry.size.width * 0.49) : nil)
                    }
                }
                if showPlan { footer }
            }
            .padding(18)
        }
        .frame(minWidth: minimumSize.width, idealWidth: 680, maxWidth: .infinity,
               minHeight: minimumSize.height, idealHeight: 435, maxHeight: .infinity)
        .background {
            WorkspaceBackdrop(translucent: useMaterial, opaqueFill: Theme.panel, translucentTitlebar: nil)
        }
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .presentationBackground(.clear)
        .background(ResizableSheet(minimum: minimumSize, initial: CGSize(width: 680, height: 435),
                                  initialParentWidthFraction: 0.65))
        .task {
            do {
                let loaded = try await git.interactiveRebasePlan(repository, base: base.id)
                try Task.checkCancellation()
                plan = loaded
                todo = loaded.instructions
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label {
                Text("Interactive Rebase").foregroundStyle(Theme.text)
            } icon: {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.accent)
            }
            .font(.system(size: 21, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
            if let plan {
                let boundaries = Text("Base ") + Text(base.short).foregroundColor(Theme.accent)
                    + Text(" · Original tip ") + Text(plan.head.prefix(8)).foregroundColor(Theme.accent)
                HStack(spacing: 8) {
                    Text(plan.branch).lineLimit(1).truncationMode(.middle)
                    boundaries.fixedSize()
                }
                .font(.subheadline.monospaced()).foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            if plan != nil {
                Text("Starting rewrites commits on this branch. Any published history may diverge from the remote.")
                    .font(.caption).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Cancel").frame(width: 104)
                }
                .buttonStyle(SoftButton(minimumHeight: 36))
                .keyboardShortcut(.cancelAction)
                if let plan {
                    Button {
                        start(plan, todo)
                        dismiss()
                    } label: {
                        Text("Start Rebase").frame(width: 100)
                    }
                    .buttonStyle(AccentButton(minimumHeight: 36))
                    .disabled(!plan.accepts(todo))
                }
            }
        }
    }

    private func instructionRow(_ instruction: RebaseInstruction) -> some View {
        let actionLabel = instruction.action.rawValue.capitalized
        let isInspected = reviewedCommit?.id == instruction.id
        let rowHeight: CGFloat = 46
        let canMoveEarlier = todo.first?.id != instruction.id
        let canMoveLater = todo.last?.id != instruction.id
        return HStack(spacing: 8) {
            dragHandle(instruction)
            Text(instruction.id.prefix(8))
                .font(.caption.monospaced()).foregroundStyle(Theme.accent)
                .fixedSize()
            Text(verbatim: instruction.subject)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                .help(instruction.subject)
            GlyphButton(symbol: "doc.text.magnifyingglass", label: "Inspect changes in \(instruction.subject)") {
                reviewedCommit = instruction
            }
            .background(isInspected ? Theme.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityAddTraits(isInspected ? .isSelected : [])
            ReviewChooser(label: actionLabel, options: RebaseAction.allCases, selection: instruction.action,
                          action: { action in
                guard let current = todo.firstIndex(where: { $0.id == instruction.id }) else { return }
                todo[current].action = action
            }, expanded: true, compact: true, minimumHeight: 30) { action in
                Text(action.rawValue.capitalized).font(.system(size: 12)).foregroundStyle(Theme.text)
            }
            .frame(width: 91)
            .accessibilityLabel("Action for \(instruction.subject)")
            .accessibilityValue(actionLabel)

            HStack(spacing: 2) {
                GlyphButton(symbol: "arrow.up", label: "Move \(instruction.subject) earlier") {
                    move(instruction.id, by: -1)
                }
                .disabled(!canMoveEarlier)
                .opacity(canMoveEarlier ? 1 : 0.4)
                GlyphButton(symbol: "arrow.down", label: "Move \(instruction.subject) later") {
                    move(instruction.id, by: 1)
                }
                .disabled(!canMoveLater)
                .opacity(canMoveLater ? 1 : 0.4)
            }
            .padding(2)
            .background(Theme.panelRaised.opacity(0.87), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 6).frame(height: rowHeight)
        .background(isInspected ? Theme.accent.opacity(0.07) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1).allowsHitTesting(false) }
        .overlay {
            if dropTarget == instruction.id {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent.opacity(0.65), lineWidth: 1).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: RebaseCommitDrag.self) { items, location in
            dropTarget = nil
            guard items.count == 1, let drag = items.first, drag.session == dragSession else { return false }
            return drop(drag.commit, relativeTo: instruction.id, after: location.y >= rowHeight / 2)
        } isTargeted: { active in
            if active { dropTarget = instruction.id }
            else if dropTarget == instruction.id { dropTarget = nil }
        }
    }

    private func dragHandle(_ instruction: RebaseInstruction) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted)
            .frame(width: 28, height: 30)
            .contentShape(Rectangle())
            .draggable(RebaseCommitDrag(session: dragSession, commit: instruction.id)) {
                Label(instruction.subject, systemImage: "line.3.horizontal")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                    .padding(9).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 8))
            }
            .help("Drag to reorder \(instruction.subject)")
            .accessibilityHidden(true)
    }

    private func move(_ id: String, by offset: Int) {
        guard let index = todo.firstIndex(where: { $0.id == id }), todo.indices.contains(index + offset) else { return }
        todo.swapAt(index, index + offset)
    }

    private func drop(_ id: String, relativeTo target: String, after: Bool) -> Bool {
        guard id != target, let source = todo.firstIndex(where: { $0.id == id }),
              let destination = todo.firstIndex(where: { $0.id == target }) else { return false }
        todo.move(fromOffsets: IndexSet(integer: source), toOffset: destination + (after ? 1 : 0))
        return true
    }
}

private struct RebaseCommitDrag: Codable, Transferable {
    let session: UUID
    let commit: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "dev.gtree.workspace.rebase-row", conformingTo: .data))
            .visibility(.ownProcess)
    }
}
