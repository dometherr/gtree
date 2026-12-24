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
            Text("Interactive Rebase").font(.title2.bold())
            if let plan {
                Text("\(plan.branch) · Base \(base.short) · Original tip \(plan.head.prefix(8))")
                    .foregroundStyle(Theme.secondary).font(.subheadline.monospaced())
                List {
                    ForEach($todo) { instruction in
                        HStack {
                            Text(verbatim: String(instruction.wrappedValue.id.prefix(8))).font(.caption.monospaced())
                            Text(verbatim: instruction.wrappedValue.subject).lineLimit(1)
                            Spacer()
                            Picker("Action for \(instruction.wrappedValue.subject)", selection: instruction.action) {
                                ForEach(RebaseAction.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                            }.labelsHidden().frame(width: 100)
                            let id = instruction.wrappedValue.id
                            let position = todo.firstIndex(where: { $0.id == id })
                            GlyphButton(symbol: "arrow.up", label: "Move \(instruction.wrappedValue.subject) earlier") {
                                move(id, by: -1)
                            }.disabled(position == 0)
                            GlyphButton(symbol: "arrow.down", label: "Move \(instruction.wrappedValue.subject) later") {
                                move(id, by: 1)
                            }.disabled(position == todo.indices.last)
                        }
                    }
                    .onMove { from, to in todo.move(fromOffsets: from, toOffset: to) }
                }.frame(minHeight: 180, idealHeight: 300)
                if !plan.accepts(todo) {
                    Text("Keep at least one commit, and place a commit before a squash or fixup.")
                        .foregroundStyle(Theme.amber)
                }
                Text("Starting rewrites commits on this branch. Any published history may diverge from the remote.")
                    .foregroundStyle(Theme.secondary)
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
        .padding(20).frame(width: 640).background(Theme.panel)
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

    private func move(_ id: String, by offset: Int) {
        guard let index = todo.firstIndex(where: { $0.id == id }), todo.indices.contains(index + offset) else { return }
        todo.swapAt(index, index + offset)
    }
}
