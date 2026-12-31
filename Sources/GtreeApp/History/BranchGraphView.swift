import GtreeCore
import SwiftUI

struct BranchGraphView: View {
    let git: GitService
    let repository: Repository
    let returnToHistory: () -> Void
    @State private var source = BranchGraphScope.Source.local
    @State private var focusGraph = false
    @State private var topicID: String?
    @State private var baseID: String?
    @State private var topology: Topology?
    @State private var relationship: BranchGraphRelationship?
    @State private var topologyError: String?
    @State private var relationshipError: String?

    @State private var selectedID: String?
    @State private var inspectedFile: String?
    @State private var wrapDiff = true
    @State private var inspectorWidth: Double = 0
    @State private var inspectorHeight: Double = 0

    private struct Topology {
        let request: GraphRequest
        let snapshot: BranchGraphSnapshot
        let layout: BranchGraphLayout
    }

    private struct GraphRequest: Equatable {
        let source: BranchGraphScope.Source
        let tips: [String]
        let preferredTips: [String]
    }

    var body: some View {
        let scope = BranchGraphScope(repository: repository, topicID: topicID, baseID: baseID,
                                     source: source, focus: focusGraph)
        let tips = scope.tips
        let pair = scope.pair
        let preferredTips = [repository.headCommit, scope.focusedPair?.base.commit].compactMap { $0 }
        let request = GraphRequest(source: source, tips: tips, preferredTips: preferredTips)
        let labels = Dictionary(grouping: scope.branches, by: \.commit)

        let displayed = topology.flatMap { result in
            result.request == request && !result.snapshot.nodes.isEmpty ? result : nil
        }
        let message = tips.isEmpty ? emptyMessage : topologyError ?? "Loading branch graph…"

        Panel {
            VStack(alignment: .leading, spacing: 0) {
                controls(scope)
                graph(displayed?.layout, labels: labels, scope: scope, message: message)
                if let snapshot = displayed?.snapshot, snapshot.hasMore {
                    DetailLabel("Showing the latest \(snapshot.nodes.count) commits in topological order.")
                        .padding(10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: pair == nil) { _, pairMissing in
            if pairMissing { focusGraph = false }
        }
        .task(id: request) {
            topology = nil
            topologyError = nil
            guard !tips.isEmpty else { return }
            do {
                let snapshot = try await git.branchGraph(repository.path, tips: tips)
                guard !Task.isCancelled else { return }
                let layout = BranchGraphLayout(snapshot: snapshot, preferredTips: request.preferredTips)
                topology = Topology(request: request, snapshot: snapshot, layout: layout)
                if let selectedID, !snapshot.nodes.contains(where: { $0.id == selectedID }) {
                    self.selectedID = nil
                }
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

    private func controls(_ scope: BranchGraphScope) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Branch Graph").font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: returnToHistory) {
                    Label("Back to History", systemImage: "chevron.left")
                }.buttonStyle(SoftButton(compact: true))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    branchChoices(scope).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    focusControl(scope).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        branchChoices(scope).fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 6) {
                            branchPicker("Topic to inspect", refs: scope.branches, selected: scope.topic) { topicID = $0 }
                            branchPicker("Base to compare against", refs: scope.branches, selected: scope.base) { baseID = $0 }
                        }
                    }
                    focusControl(scope)
                }
            }

            Text(scopeTitle(scope)).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let pair = scope.pair {
                DetailLabel("Focused history includes commits reachable from either branch, including branches already merged into them.")
                if let relationship {
                    let topic = "\(relationship.topicOnly) only on \(pair.topic.name)"
                    let base = "\(relationship.baseOnly) only on \(pair.base.name)"
                    DetailLabel(topic + " · " + base + (relationship.mergeBases.isEmpty ? " · No common ancestor" : ""))
                } else {
                    DetailLabel(relationshipError ?? "Checking branch relationship…")
                }
            } else if !scope.branches.isEmpty {
                DetailLabel("Choose two different branches to compare and focus.")
            }
            if let head = repository.headCommit, let topology, topology.request.source == scope.source,
               !topology.snapshot.nodes.contains(where: { $0.id == head }) {
                DetailLabel(scope.current.map { "Checked out · \($0.name) is outside the displayed history." }
                            ?? "Detached HEAD is outside the displayed history.")
            }
        }.padding(14)
    }

    private func branchChoices(_ scope: BranchGraphScope) -> some View {
        HStack(alignment: .top, spacing: 12) {
            branchPicker("Topic to inspect", refs: scope.branches, selected: scope.topic) { topicID = $0 }
            branchPicker("Base to compare against", refs: scope.branches, selected: scope.base) { baseID = $0 }
        }
    }

    private var sourceSelection: Binding<BranchGraphScope.Source> {
        Binding(get: { source }, set: { next in
            guard source != next else { return }
            topicID = nil
            baseID = nil
            focusGraph = false
            selectedID = nil
            relationship = nil
            relationshipError = nil
            topologyError = nil
            source = next
        })
    }

    private func emptyCanvas(_ message: String) -> some View {
        Panel {
            Text(message)
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 16)
                .padding(.top, BranchGraphCanvasMetrics.scopeControlSize.height + 2 * BranchGraphCanvasMetrics.controlsInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, BranchGraphCanvasMetrics.surfaceInset)
        .padding(.bottom, BranchGraphCanvasMetrics.surfaceInset)
    }

    private var emptyMessage: String {
        switch source {
        case .local: "No local branch commits yet."
        case .remote: "No remote-tracking branches are stored in this repository."
        }
    }

    private func focusControl(_ scope: BranchGraphScope) -> some View {
        Toggle("Focus graph on topic and base", isOn: $focusGraph)
            .toggleStyle(ScopeCheckboxStyle())
            .disabled(scope.pair == nil)
    }

    private struct ScopeCheckboxStyle: ToggleStyle {
        @Environment(\.isEnabled) private var enabled

        func makeBody(configuration: Configuration) -> some View {
            let mark = RoundedRectangle(cornerRadius: 3)
            let tint = enabled ? Theme.accent : Theme.muted
            return Button {
                configuration.isOn.toggle()
            } label: {
                HStack(spacing: 6) {
                    mark.fill(configuration.isOn ? tint : Theme.canvas)
                        .overlay {
                            if configuration.isOn {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Theme.window)
                            } else {
                                mark.strokeBorder(enabled ? Theme.muted : Theme.border)
                            }
                        }
                        .frame(width: 14, height: 14)
                    configuration.label.font(.system(size: 11))
                        .foregroundStyle(enabled ? Theme.secondary : Theme.muted)
                }.contentShape(Rectangle())
            }
            .buttonStyle(InteractiveStyle(radius: 4))
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
                    .toggleStyle(.checkbox)
            }
        }
    }

    private func scopeTitle(_ scope: BranchGraphScope) -> String {
        if let pair = scope.focusedPair { return "Showing \(pair.topic.name) and \(pair.base.name) history" }
        return scope.source == .remote ? "Showing remote-tracking branches" : "Showing local branches"
    }

    private struct DetailLabel: View {
        let text: String

        init(_ text: String) { self.text = text }

        var body: some View {
            Text(text).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func branchPicker(_ title: String, refs: [Ref], selected: Ref?, set: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.secondary)
            ReviewChooser(label: selected?.name ?? "Choose branch",
                          symbol: "arrow.branch", options: refs.map(\.id), selection: selected?.id, action: set,
                          searchText: { id in refs.first { $0.id == id }?.name ?? id },
                          searchPlaceholder: "Filter branches") { id in
                Text(refs.first { $0.id == id }?.name ?? id).font(.system(size: 12))
                    .foregroundStyle(id == selected?.id ? Theme.accent : Theme.text)
            }
            .accessibilityLabel("\(title), \(selected?.name ?? "Choose branch")")
            .frame(maxWidth: 220, alignment: .leading)
            .disabled(refs.isEmpty)
        }
    }

    private func graph(_ layout: BranchGraphLayout?, labels: [String: [Ref]], scope: BranchGraphScope,
                       message: String) -> some View {
        GeometryReader { geometry in
            let sizing = BranchGraphInspectorSplit(viewport: geometry.size, preferredWidth: inspectorWidth,
                                                   preferredHeight: inspectorHeight)
            let wide = sizing.horizontal
            let occupied = sizing.occupied
            let canvasWithInspector = CGSize(width: geometry.size.width - (wide ? occupied : 0),
                                             height: geometry.size.height - (wide ? 0 : occupied))
            let split = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            split {
                ZStack {
                    if let layout {
                        BranchGraphCanvas(layout: layout, labels: labels, checkoutID: repository.headCommit,
                                          checkoutName: scope.current?.name ?? "Detached HEAD",
                                          topic: scope.topic, base: scope.base, mergeBases: relationship?.mergeBases ?? [],
                                          inspectorViewport: BranchGraphCanvasMetrics.viewport(in: canvasWithInspector),
                                          selectedID: $selectedID)
                    } else {
                        emptyCanvas(message)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    BranchGraphScopeControl(source: sourceSelection)
                        .padding(.top, BranchGraphCanvasMetrics.controlsInset)
                        .padding(.trailing, BranchGraphCanvasMetrics.controlsInset + BranchGraphCanvasMetrics.surfaceInset)
                }
                if let selectedID, let node = layout?.nodesByID[selectedID] {
                    let height = wide ? geometry.size.height : sizing.size
                    let preference = Binding(get: { Double(sizing.size) }, set: { value in
                        if wide { inspectorWidth = value } else { inspectorHeight = value }
                    })
                    PaneDivider(width: preference, renderedWidth: sizing.size, direction: wide ? -1 : 1, minimum: sizing.minimum, maximum: sizing.maximum,
                                defaultWidth: Double(sizing.defaultSize), axis: wide ? .horizontal : .vertical,
                                accessibilityName: "Resize commit inspector")
                    ReadOnlyCommitInspector(repository: repository.path, commitID: node.id, subject: node.commit.subject,
                                            git: git, localOnly: true, messageHeightLimit: max(32, min(102, height * 0.24)),
                                            rememberedPath: $inspectedFile, wrap: $wrapDiff, close: { self.selectedID = nil })
                        .id(node.id)
                        .frame(width: wide ? sizing.size : nil,
                               height: wide ? nil : height)
                        .padding(wide ? .leading : .top, BranchGraphInspectorSplit.inspectorInset)
                }
            }
        }
        .onChange(of: selectedID) { _, _ in inspectedFile = nil }
    }
}
