import GtreeCore
import SwiftUI

struct BranchGraphView: View {
    let git: GitService
    let repository: Repository
    @State private var includeRemote = false
    @State private var focusGraph = false
    @State private var topicID: String?
    @State private var baseID: String?
    @State private var topology: Topology?
    @State private var relationship: BranchGraphRelationship?
    @State private var topologyError: String?
    @State private var relationshipError: String?

    private struct Topology {
        let snapshot: BranchGraphSnapshot
        let rows: [GraphRow]
        let laneWidth: CGFloat

        init(_ snapshot: BranchGraphSnapshot) {
            self.snapshot = snapshot
            rows = graphRows(snapshot.nodes.map { (id: $0.id, parents: $0.parents) })
            let lanes = rows.reduce(1) { max($0, $1.before.count, $1.lane + 1, ($1.links.map(\.target).max() ?? 0) + 1) }
            laneWidth = CGFloat(lanes) * 16 + 14
        }
    }

    private struct Pair: Hashable {
        let topic: Ref
        let base: Ref
    }

    private var branches: [Ref] {
        repository.refs.filter { ref in
            ref.kind == "local" ||
                (includeRemote && ref.kind == "remote" && !ref.name.split(separator: "/").dropFirst().elementsEqual(["HEAD"]))
        }
    }

    private var current: Ref? {
        branches.first { $0.kind == "local" && $0.name == repository.branch }
    }

    var body: some View {
        let refs = branches
        let base = refs.first { $0.id == baseID } ?? refs.first { $0.kind == "local" && $0.name == "main" }
        let topic = refs.first { $0.id == topicID } ?? current.flatMap { $0.id == base?.id ? nil : $0 }
        let pair = topic.flatMap { topic in base.flatMap { $0.id == topic.id ? nil : Pair(topic: topic, base: $0) } }
        let focus = focusGraph ? [topic, base].compactMap { $0 } : []
        let graphRefs = focus.isEmpty ? refs : focus
        let tips = Set(graphRefs.map(\.commit) + [repository.headCommit].compactMap { $0 }).sorted()
        let labels = Dictionary(grouping: refs, by: \.commit)

        Panel {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Branch Graph").font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Toggle("Remote branches", isOn: $includeRemote).toggleStyle(.checkbox)
                            .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            picker("Topic", refs: refs, selected: topic, set: { topicID = $0 }).fixedSize()
                            picker("Base", refs: refs, selected: base, set: { baseID = $0 }).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            picker("Topic", refs: refs, selected: topic, set: { topicID = $0 })
                            picker("Base", refs: refs, selected: base, set: { baseID = $0 })
                        }
                    }
                    Toggle("Focus graph on selected branches", isOn: $focusGraph)
                        .toggleStyle(.checkbox).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        .disabled(topic == nil && base == nil)
                    if let pair {
                        if let relationship {
                            let topic = "\(relationship.topicOnly) only on \(pair.topic.name)"
                            let base = "\(relationship.baseOnly) only on \(pair.base.name)"
                            Text(topic + " · " + base + (relationship.mergeBases.isEmpty ? " · No common ancestor" : ""))
                                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(relationshipError ?? "Checking branch relationship…")
                                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        }
                    }
                }.padding(14)
                Rectangle().fill(Theme.border).frame(height: 1)
                if let topology, !topology.snapshot.nodes.isEmpty {
                    graph(topology, labels: labels)
                    if topology.snapshot.hasMore {
                        Text("Showing the latest \(topology.snapshot.nodes.count) commits in topological order.")
                            .font(.system(size: 10)).foregroundStyle(Theme.muted).padding(10)
                    }
                } else {
                    Text(topologyError ?? (tips.isEmpty ? "No branch commits yet" : "Loading branch graph…"))
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(16)
                }
            }
        }
        .task(id: tips) {
            topology = nil
            topologyError = nil
            do {
                let snapshot = try await git.branchGraph(repository.path, tips: tips)
                guard !Task.isCancelled else { return }
                topology = Topology(snapshot)
            } catch {
                guard !Task.isCancelled else { return }
                topologyError = error.localizedDescription
            }
        }
        .task(id: pair) {
            relationship = nil
            relationshipError = nil
            guard let pair else { return }
            do {
                let result = try await git.branchGraphRelationship(repository.path, topic: pair.topic.commit, base: pair.base.commit)
                guard !Task.isCancelled else { return }
                relationship = result
            } catch {
                guard !Task.isCancelled else { return }
                relationshipError = error.localizedDescription
            }
        }
    }

    private func picker(_ title: String, refs: [Ref], selected: Ref?, set: @escaping (String) -> Void) -> some View {
        ReviewChooser(label: selected.map { "\(title) · \($0.name)" } ?? "Choose \(title.lowercased())",
                      symbol: "arrow.branch", options: refs.map(\.id), selection: selected?.id, action: set,
                      searchText: { id in refs.first { $0.id == id }?.name ?? id },
                      searchPlaceholder: "Filter branches") { id in
            Text(refs.first { $0.id == id }?.name ?? id).font(.system(size: 12)).foregroundStyle(Theme.text)
        }.frame(maxWidth: 240, alignment: .leading).disabled(refs.isEmpty)
    }

    private func graph(_ topology: Topology, labels: [String: [Ref]]) -> some View {
        GeometryReader { geometry in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(topology.snapshot.nodes.enumerated()), id: \.element.id) { index, node in
                        let checkedOut = node.id == repository.headCommit
                        let names = labels[node.id, default: []]
                        let mergeBase = relationship?.mergeBases.contains(node.id) == true
                        HStack(spacing: 8) {
                            GraphCell(row: topology.rows[index], selected: checkedOut)
                                .frame(width: topology.laneWidth, height: 39)
                            Text(String(node.id.prefix(7))).font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                            if checkedOut {
                                Label(current.map { "\($0.name) · Checked out" } ?? "Detached HEAD", systemImage: "checkmark.circle")
                                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                            }
                            ForEach(names.filter { !checkedOut || $0.id != current?.id }) { ref in
                                Text(ref.name).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(Theme.soft, in: RoundedRectangle(cornerRadius: 4))
                            }
                            if mergeBase {
                                Text("Merge base").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.amber)
                            }
                            if node.parents.count > 1 {
                                Label("Merge", systemImage: "arrow.triangle.merge")
                                    .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                            }
                            Text(node.subject).font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer(minLength: 10)
                        }
                        .padding(.horizontal, 6)
                        .frame(minWidth: geometry.size.width, alignment: .leading)
                        .background(checkedOut ? Theme.accent.opacity(0.07) : index.isMultiple(of: 2) ? Theme.canvas.opacity(0.35) : .clear)
                    }
                }
            }.compactScrollbars()
        }
    }
}
