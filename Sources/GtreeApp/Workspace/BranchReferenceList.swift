import GtreeCore
import SwiftUI

struct BranchSearchField: View {
    @Binding var query: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField("Filter branches", text: $query).textFieldStyle(.plain)
                .accessibilityLabel("Filter branches")
        }.font(.system(size: 11)).padding(7)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6))
    }
}

struct BranchReferenceList<Row: View>: View {
    let references: [Ref]
    let query: String
    @Binding var collapsed: Set<String>
    @ViewBuilder let row: (Ref, String) -> Row

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = references.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) }
        let namespace = references.first?.kind ?? ""
        let nodes = BranchReferenceNode.group(matches, namespace: namespace)
        var visible: [BranchReferenceNode.Visible] = []
        for node in nodes { node.appendVisible(to: &visible, collapsed: term.isEmpty ? collapsed : []) }
        return LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(visible) { item in
                let node = item.node
                Group {
                    if let ref = node.reference {
                        row(ref, node.title)
                    } else {
                        folder(node, searching: !term.isEmpty)
                    }
                }.padding(.leading, CGFloat(min(item.depth, 6) * 10))
            }
            if nodes.isEmpty {
                Text(term.isEmpty ? "None" : "No matching branches")
                    .font(.system(size: 10)).foregroundStyle(Theme.muted).padding(.leading, 15)
            }
        }
    }

    private func folder(_ node: BranchReferenceNode, searching: Bool) -> some View {
        let closed = !searching && collapsed.contains(node.id)
        return Button {
            if closed { collapsed.remove(node.id) } else { collapsed.insert(node.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: closed ? "chevron.right" : "chevron.down").frame(width: 9)
                Image(systemName: "folder")
                Text(node.title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondary).padding(5).contentShape(Rectangle())
        }.buttonStyle(InteractiveStyle())
            .accessibilityLabel((closed ? "Expand " : "Collapse ") + node.title)
            .disabled(searching)
    }
}

private struct BranchReferenceNode: Identifiable {
    let id: String
    let title: String
    let reference: Ref?
    let children: [Self]

    struct Visible: Identifiable {
        let node: BranchReferenceNode
        let depth: Int
        var id: String { node.id }
    }

    func appendVisible(to rows: inout [Visible], collapsed: Set<String>, depth: Int = 0) {
        rows.append(Visible(node: self, depth: depth))
        guard !collapsed.contains(id) else { return }
        for child in children { child.appendVisible(to: &rows, collapsed: collapsed, depth: depth + 1) }
    }

    static func group(_ refs: [Ref], namespace: String, prefix: String = "") -> [Self] {
        var folders: [String: [Ref]] = [:]
        var leaves: [Self] = []
        for ref in refs {
            let remainder = ref.name.dropFirst(prefix.count)
            if let slash = remainder.firstIndex(of: "/") {
                folders[String(remainder[..<slash]), default: []].append(ref)
            } else {
                leaves.append(Self(id: ref.id, title: String(remainder), reference: ref, children: []))
            }
        }
        return folders.keys.sorted().map { component in
            let path = prefix + component + "/"
            return Self(id: namespace + ":" + path, title: component, reference: nil,
                        children: group(folders[component] ?? [], namespace: namespace, prefix: path))
        } + leaves
    }
}
