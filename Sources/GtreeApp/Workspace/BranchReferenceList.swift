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
        VStack(alignment: .leading, spacing: 2) {
            ForEach(nodes) { node in
                BranchReferenceNodeView(node: node, searching: !term.isEmpty, collapsed: $collapsed, row: row)
            }
            if nodes.isEmpty {
                Text(term.isEmpty ? "None" : "No matching branches")
                    .font(.system(size: 10)).foregroundStyle(Theme.muted).padding(.leading, 15)
            }
        }
    }
}

private struct BranchReferenceNode: Identifiable {
    let id: String
    let title: String
    let reference: Ref?
    let children: [Self]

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

private struct BranchReferenceNodeView<Row: View>: View {
    let node: BranchReferenceNode
    let searching: Bool
    @Binding var collapsed: Set<String>
    let row: (Ref, String) -> Row

    var body: some View {
        if let ref = node.reference {
            row(ref, node.title)
        } else {
            let closed = !searching && collapsed.contains(node.id)
            VStack(alignment: .leading, spacing: 2) {
                Button {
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
                if !closed {
                    ForEach(node.children) { child in
                        Self(node: child, searching: searching, collapsed: $collapsed, row: row)
                    }.padding(.leading, 10)
                }
            }
        }
    }
}
