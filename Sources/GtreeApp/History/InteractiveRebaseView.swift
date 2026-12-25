import GtreeCore
import SwiftUI

struct InteractiveRebaseView: View {
    let repository: URL
    let base: Commit
    let git: GitService
    let start: (InteractiveRebasePlan, [RebaseInstruction]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var plan: InteractiveRebasePlan?
    @State private var todo: [RebaseInstruction] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Interactive Rebase")
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
            if let plan {
                rebaseContext(plan)
                Panel {
                    List {
                        ForEach(Array(todo.enumerated()), id: \.element.id) { index, instruction in
                            instructionRow(instruction, index: index)
                                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 8))
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(Theme.border)
                        }
                        .onMove { from, to in todo.move(fromOffsets: from, toOffset: to) }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .compactScrollbars()
                    .frame(height: min(290, max(72, CGFloat(todo.count) * 43)))
                    .accessibilityLabel("Commit order and actions")
                }
                if !plan.accepts(todo) {
                    Text("Keep at least one commit, and place a commit before a squash or fixup.")
                        .foregroundStyle(Theme.amber).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Starting rewrites commits on this branch. Any published history may diverge from the remote.")
                    .foregroundStyle(Theme.secondary).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let error {
                Text(error).foregroundStyle(Theme.red)
            } else {
                ProgressView("Reading the commit range…")
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
                if let plan {
                    Button("Start Rebase") {
                        start(plan, todo)
                        dismiss()
                    }.buttonStyle(AccentButton()).disabled(!plan.accepts(todo))
                }
            }
        }
        .padding(18)
        .frame(minWidth: 440, idealWidth: 640, maxWidth: 720)
        .background(Theme.panel)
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

    private func rebaseContext(_ plan: InteractiveRebasePlan) -> some View {
        let boundaries = Text("Base ") + Text(base.short).foregroundColor(Theme.accent)
            + Text(" · Original tip ") + Text(plan.head.prefix(8)).foregroundColor(Theme.accent)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(plan.branch).fixedSize()
                boundaries.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.branch).lineLimit(1).truncationMode(.middle)
                boundaries
            }
        }
        .font(.subheadline.monospaced())
        .foregroundStyle(Theme.secondary)
    }

    private func instructionRow(_ instruction: RebaseInstruction, index: Int) -> some View {
        let actionLabel = instruction.action.rawValue.capitalized
        let canMoveEarlier = index > 0
        let canMoveLater = index + 1 < todo.count
        return HStack(spacing: 10) {
            Text(instruction.id.prefix(8))
                .font(.caption.monospaced()).foregroundStyle(Theme.accent)
                .fixedSize()
            Text(verbatim: instruction.subject)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                .help(instruction.subject)
            ReviewChooser(label: actionLabel, options: RebaseAction.allCases, selection: instruction.action,
                          action: { action in
                guard let current = todo.firstIndex(where: { $0.id == instruction.id }) else { return }
                todo[current].action = action
            }, expanded: true, compact: true, minimumHeight: 30) { action in
                Text(action.rawValue.capitalized)
                    .font(.system(size: 12)).foregroundStyle(Theme.text)
            }
            .frame(width: 98)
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
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func move(_ id: String, by offset: Int) {
        guard let index = todo.firstIndex(where: { $0.id == id }), todo.indices.contains(index + offset) else { return }
        todo.swapAt(index, index + offset)
    }
}
