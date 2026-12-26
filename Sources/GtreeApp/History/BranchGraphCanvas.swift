import AppKit
import GtreeCore
import SwiftUI

struct BranchGraphCanvas: View {
    let layout: BranchGraphLayout
    let labels: [String: [Ref]]
    let checkoutID: String?
    let checkoutName: String
    let topic: Ref?
    let base: Ref?
    let mergeBases: Set<String>
    let inspectorViewport: CGSize
    @Binding var selectedID: String?
    @State private var savedCamera: BranchGraphCamera?
    @State private var pointer: CGPoint?
    @State private var zoomControlsWidth: CGFloat = 0
    @State private var zoomText = ""
    @FocusState private var editingZoom: Bool
    @State private var previewTarget: BranchGraphCanvasGeometry.CommitTarget?
    @Environment(\.translucentWorkspace) private var translucent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let controlHeight = BranchGraphCanvasMetrics.zoomControlHeight
    private static let topicColor = Color(hex: 0x82D7DC)
    private static let zoomStep: CGFloat = 1.24
    private static let palette = [
        Color(hex: 0x86A0AA), Color(hex: 0xCBAB78), Color(hex: 0xBB839D),
        Color(hex: 0x72AAA9), Color(hex: 0xA1AC83)
    ]

    var body: some View {
        GeometryReader { geometry in
            let viewport = BranchGraphCanvasMetrics.viewport(in: geometry.size)
            let controlsFrames = BranchGraphCanvasMetrics.controlsFrames(zoomWidth: zoomControlsWidth, in: viewport)
            let fitted = BranchGraphCanvasMetrics.fittedCamera(for: layout.bounds, in: viewport)
            let camera = savedCamera ?? fitted
            let scene = BranchGraphCanvasGeometry(layout: layout, camera: camera, viewport: viewport,
                                                  captions: captions(scale: camera.scale), controlsFrames: controlsFrames)
            let hovered = pointer.flatMap { scene.commitTarget(at: $0) }
            Panel(translucentOpacity: 0) {
                Canvas { context, _ in
                    drawGraph(context, scene: scene, camera: camera, hovered: hovered?.id)
                }
                .frame(width: viewport.width, height: viewport.height)
                .background {
                    let material = translucent && !reduceTransparency
                    LinearGradient(colors: [Theme.panelRaised.opacity(material ? 0.42 : 1),
                                            Theme.panel.opacity(material ? 0.24 : 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay {
                    BranchGraphPointerView(outline: scene.outline, controlsFrames: controlsFrames, input: { value in
                        handle(value, fitted: fitted, scene: scene, viewport: viewport)
                    }, isCommit: { scene.commit(at: $0) != nil })
                    .help("Drag or use trackpad scrolling to pan. Use the mouse wheel or pinch to zoom.")
                    .accessibilityHidden(true)
                }
                .focusable()
                .onKeyPress(.leftArrow) {
                    step(-1, camera: camera, viewport: viewport)
                    return .handled
                }
                .onKeyPress(.rightArrow) {
                    step(1, camera: camera, viewport: viewport)
                    return .handled
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Branch Graph canvas")
                .accessibilityHint("Use left and right arrow keys or the commit actions to inspect commits.")
                .accessibilityValue(selectedID.map(commitDescription) ?? "No commit selected")
                .accessibilityAction(named: Text("Previous commit")) { step(-1, camera: camera, viewport: viewport) }
                .accessibilityAction(named: Text("Next commit")) { step(1, camera: camera, viewport: viewport) }
                .overlay(alignment: .topLeading) {
                    if let hovered, previewTarget == hovered {
                        commitPreview(for: hovered, scene: scene)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    zoomControls(camera, fitted: fitted, viewport: viewport)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { zoomControlsWidth = $0 }
                        .padding(BranchGraphCanvasMetrics.controlsInset)
                }
            }
            .padding(.horizontal, BranchGraphCanvasMetrics.surfaceInset)
            .padding(.bottom, BranchGraphCanvasMetrics.surfaceInset)
            .task(id: hovered) {
                previewTarget = nil
                guard let hovered else { return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                previewTarget = hovered
            }
            .onChange(of: camera.scale, initial: true) { _, scale in
                zoomText = BranchGraphZoomPercentage.display(scale)
            }
            .onChange(of: editingZoom) { _, editing in
                if editing { clearHover() }
                else { zoomText = BranchGraphZoomPercentage.display((savedCamera ?? fitted).scale) }
            }
            .onChange(of: viewport) { _, _ in clearHover() }
            .onChange(of: labels) { _, _ in clearHover() }
            .onChange(of: [topic, base]) { _, _ in clearHover() }
            .onChange(of: selectedID) { _, _ in clearHover() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                clearHover()
            }
        }
    }

    @ViewBuilder
    private func commitPreview(for target: BranchGraphCanvasGeometry.CommitTarget, scene: BranchGraphCanvasGeometry) -> some View {
        if let node = layout.nodesByID[target.id] {
            let context = commitContext(for: node, showRefs: true)
            let preview = BranchGraphCommitPreview(commit: node.commit,
                context: context.isEmpty ? nil : context.joined(separator: " · "),
                translucent: translucent && !reduceTransparency)
            // On a compact canvas, try the pointer itself when the full label
            // leaves no room for a card beside it.
            let pointerAnchor = pointer.map { CGRect(x: $0.x - 2, y: $0.y - 2, width: 4, height: 4) }
            let frame = BranchGraphCommitPreview.frame(height: preview.height, near: target.anchor, in: scene.bounds,
                                                       avoiding: scene.controlsFrames)
                ?? pointerAnchor.flatMap { BranchGraphCommitPreview.frame(height: preview.height, near: $0, in: scene.bounds,
                                                                           avoiding: scene.controlsFrames) }
            if let frame {
                preview.frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func clearHover() {
        pointer = nil
        previewTarget = nil
    }

    private func zoomControls(_ camera: BranchGraphCamera, fitted: BranchGraphCamera, viewport: CGSize) -> some View {
        HStack(spacing: 5) {
            zoomButton("minus", label: "Zoom out") {
                zoom(camera, factor: 1 / Self.zoomStep, viewport: viewport)
            }.disabled(camera.scale <= BranchGraphCamera.minimumScale)
                .keyboardShortcut("-", modifiers: .command)
            TextField("Zoom percentage", text: $zoomText)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.text)
                .tint(Theme.accent)
                .frame(width: 56, height: Self.controlHeight)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(editingZoom ? Theme.accent : Theme.border)
                    .allowsHitTesting(false))
                .focused($editingZoom)
                .help("Enter a percentage and press Return. Press Escape to cancel.")
                .onSubmit {
                    if let scale = BranchGraphZoomPercentage.scale(from: zoomText) {
                        setZoom(scale, camera: camera, viewport: viewport)
                    }
                    finishZoomEditing(camera: savedCamera ?? camera)
                }
                .onExitCommand { finishZoomEditing(camera: savedCamera ?? camera) }
            zoomButton("plus", label: "Zoom in") {
                zoom(camera, factor: Self.zoomStep, viewport: viewport)
            }.disabled(camera.scale >= BranchGraphCamera.maximumScale)
                .keyboardShortcut("=", modifiers: .command)
            Button {
                clearHover()
                savedCamera = fitted
                finishZoomEditing(camera: fitted)
            } label: {
                Label("Fit", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(SoftButton(active: true, compact: true, minimumHeight: Self.controlHeight))
            .keyboardShortcut("0", modifiers: .command)
            .accessibilityLabel("Fit full loaded graph")
        }
        .fixedSize()
        .frame(height: Self.controlHeight)
        .padding(BranchGraphCanvasMetrics.controlPadding)
        .modifier(BranchGraphControlSurface())
    }

    private func finishZoomEditing(camera: BranchGraphCamera) {
        zoomText = BranchGraphZoomPercentage.display(camera.scale)
        editingZoom = false
    }

    private func zoomButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 16)
        }
        .buttonStyle(SoftButton(compact: true, minimumHeight: Self.controlHeight))
        .iconAction(label)
    }

    private func handle(_ value: BranchGraphPointerView.Input, fitted: BranchGraphCamera,
                        scene: BranchGraphCanvasGeometry, viewport: CGSize) {
        let camera = savedCamera ?? fitted
        switch value {
        case .pan(let delta):
            clearHover()
            savedCamera = camera.panned(by: delta)
        case .scroll(let scroll, let point):
            clearHover()
            savedCamera = scroll.applying(to: camera, at: point, in: viewport)
        case .magnify(let factor, let point):
            clearHover()
            savedCamera = camera.zoomed(by: factor, around: point, in: viewport)
        case .hover(let point):
            pointer = point
            if point.flatMap({ scene.commitTarget(at: $0) }) != previewTarget { previewTarget = nil }
        case .select(let point):
            if let id = scene.commit(at: point) { select(id, camera: camera, viewport: viewport, reveal: false) }
        case .step(let direction):
            step(direction, camera: camera, viewport: viewport)
        }
    }

    private func zoom(_ camera: BranchGraphCamera, factor: CGFloat, viewport: CGSize) {
        setZoom(camera.scale * factor, camera: camera, viewport: viewport)
    }

    private func setZoom(_ scale: CGFloat, camera: BranchGraphCamera, viewport: CGSize) {
        clearHover()
        savedCamera = camera.zoomed(to: scale, around: CGPoint(x: viewport.width * 0.5, y: viewport.height * 0.5), in: viewport)
    }

    private func select(_ id: String, camera: BranchGraphCamera, viewport: CGSize, reveal: Bool) {
        guard let node = layout.nodesByID[id] else { return }
        clearHover()
        if selectedID == nil {
            let centered = camera.centeredKeepingVisible(node.position, graphBounds: layout.bounds, in: inspectorViewport)
            let controls = BranchGraphCanvasMetrics.controlsFrames(zoomWidth: zoomControlsWidth, in: inspectorViewport)
            savedCamera = centered.revealing(node.position, avoiding: controls, in: inspectorViewport)
        } else if reveal {
            let visible = CGRect(origin: .zero, size: viewport).insetBy(dx: 18, dy: 18)
            let screen = camera.screenPoint(node.position, in: viewport)
            let controls = BranchGraphCanvasMetrics.controlsFrames(zoomWidth: zoomControlsWidth, in: viewport)
            if !visible.contains(screen) || controls.contains(where: { $0.insetBy(dx: -14, dy: -14).contains(screen) }) {
                savedCamera = BranchGraphCamera(center: node.position, scale: camera.scale)
                    .revealing(node.position, avoiding: controls, in: viewport)
            }
        }
        selectedID = id
    }

    private func step(_ direction: Int, camera: BranchGraphCamera, viewport: CGSize) {
        if let selectedID, let index = layout.nodes.firstIndex(where: { $0.id == selectedID }) {
            let next = index + direction
            if layout.nodes.indices.contains(next) {
                select(layout.nodes[next].id, camera: camera, viewport: viewport, reveal: true)
            }
        } else if let first = checkoutID.flatMap({ layout.nodesByID[$0] }) ?? layout.nodes.last {
            select(first.id, camera: camera, viewport: viewport, reveal: true)
        }
    }

    private func commitDescription(_ id: String) -> String {
        guard let node = layout.nodesByID[id] else { return "" }
        var parts = [String(id.prefix(8)), node.commit.subject]
        if checkoutID == id { parts.append("\(checkoutName) checked out") }
        if let topic, topic.commit == id { parts.append("Topic \(topic.name)") }
        if let base, base.commit == id { parts.append("Base \(base.name)") }
        parts += labels[id, default: []].filter { $0.id != topic?.id && $0.id != base?.id }.map(\.name)
        if mergeBases.contains(id) { parts.append("Merge base") }
        if node.commit.parents.count > 1 { parts.append("Merge") }
        return parts.joined(separator: " · ")
    }

    private func drawGraph(_ context: GraphicsContext, scene: BranchGraphCanvasGeometry,
                           camera: BranchGraphCamera, hovered: String?) {
        let viewport = scene.bounds.size
        let visible = scene.bounds.insetBy(dx: -12, dy: -12)
        drawGrid(context, camera: camera, viewport: viewport)
        let topicLine = layout.firstParentLine(from: topic?.commit)
        let baseLine = layout.firstParentLine(from: base?.commit)
        let checkoutLine = layout.firstParentLine(from: checkoutID)
        let highlight: (String) -> Color? = { id in
            let onTopic = topicLine.contains(id), onBase = baseLine.contains(id)
            if onTopic && onBase { return Theme.secondary }
            if onTopic { return Self.topicColor }
            if onBase { return base?.commit == checkoutID ? Theme.accent : Theme.violet }
            return checkoutLine.contains(id) ? Theme.accent : nil
        }

        // Paint connecting edges before the first-parent lines so the active lineage stays continuous.
        for isMainPass in [false, true] {
            for edge in layout.edges {
                let color = edge.isFirstParent ? highlight(edge.child.id) : nil
                let emphasis = edge.child.id == selectedID || edge.parent.id == selectedID
                let prominent = color != nil || emphasis
                guard prominent == isMainPass else { continue }
                let start = camera.screenPoint(edge.parent.position, in: viewport)
                let end = camera.screenPoint(edge.child.position, in: viewport)
                let edgeBounds = CGRect(x: start.x, y: min(start.y, end.y), width: end.x - start.x,
                                        height: abs(end.y - start.y)).insetBy(dx: -3, dy: -3)
                guard visible.intersects(edgeBounds) else { continue }
                let stroke = color ?? Self.palette[edge.color % Self.palette.count].opacity(emphasis ? 1 : 0.86)
                let weight: CGFloat = prominent ? (emphasis ? 4.6 : 3.8) : 2.6
                let width = camera.scale < 0.30 ? weight * 0.58 : weight
                let path = edgePath(edge, camera: camera, viewport: viewport, start: start, end: end)
                if prominent && camera.scale >= 0.30 {
                    context.stroke(path, with: .color(Theme.canvas.opacity(0.60)),
                                   style: StrokeStyle(lineWidth: width + 2.6, lineCap: .round, lineJoin: .round))
                }
                context.stroke(path, with: .color(stroke),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        }

        for node in scene.nodes {
            guard let item = layout.nodesByID[node.id] else { continue }
            let selected = node.id == selectedID
            let checkout = node.id == checkoutID
            let hovering = node.id == hovered
            let mergeBase = mergeBases.contains(node.id)
            let color = highlight(node.id) ?? Self.palette[item.color % Self.palette.count]
            let radius: CGFloat = selected || checkout || hovering ? 7 : camera.scale < 0.36 ? 2.8 : 5
            let rect = CGRect(x: node.point.x - radius, y: node.point.y - radius, width: radius * 2, height: radius * 2)
            if hovering || selected {
                context.fill(Path(ellipseIn: rect.insetBy(dx: -5, dy: -5)),
                             with: .color((selected ? Theme.accent : Theme.text).opacity(0.16)))
            }
            context.fill(Path(ellipseIn: rect), with: .color(selected ? Theme.accent : Theme.panelRaised))
            context.stroke(Path(ellipseIn: rect), with: .color(mergeBase ? Theme.amber : selected ? Theme.text : color),
                           lineWidth: selected ? 2 : 1.8)
            if checkout {
                context.stroke(Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(Theme.accent), lineWidth: 1.5)
            } else if item.commit.parents.count > 1, camera.scale >= 0.36 {
                context.fill(Path(ellipseIn: rect.insetBy(dx: 2.5, dy: 2.5)), with: .color(color))
            }
        }
        for label in scene.labels {
            let selected = label.id == selectedID
            let hovering = label.id == hovered
            let color = selected || label.id == checkoutID ? Theme.accent : topic?.commit == label.id ? Self.topicColor
                : base?.commit == label.id ? Theme.violet : mergeBases.contains(label.id) ? Theme.amber : Theme.text
            let outline = Path(roundedRect: label.rect, cornerRadius: 6)
            context.fill(outline, with: .color(hovering ? Theme.soft : Theme.panelRaised))
            if selected || label.id == checkoutID {
                context.fill(outline, with: .color(Theme.accent.opacity(selected ? 0.14 : 0.08)))
            }
            context.stroke(outline, with: .color(color.opacity(selected || hovering ? 0.78 : 0.36)), lineWidth: 1)
            let inset = label.rect.insetBy(dx: 8, dy: 3)
            var labelContext = context
            labelContext.clip(to: Path(inset))
            let subject = fittedLine(label.text, width: inset.width, size: 11, weight: .semibold)
            let title = labelContext.resolve(Text(verbatim: subject)
                .font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.text))
            if let metadata = label.context {
                labelContext.draw(title, at: CGPoint(x: inset.minX, y: inset.minY + 2), anchor: .topLeading)
                let line = fittedLine(metadata, width: inset.width, size: 10, weight: .medium)
                let detail = labelContext.resolve(Text(verbatim: line)
                    .font(.system(size: 10, weight: .medium)).foregroundColor(color))
                labelContext.draw(detail, at: CGPoint(x: inset.minX, y: inset.minY + 17), anchor: .topLeading)
            } else {
                labelContext.draw(title, at: CGPoint(x: inset.minX, y: inset.midY), anchor: .leading)
            }
        }
    }

    private func fittedLine(_ text: String, width: CGFloat, size: CGFloat, weight: NSFont.Weight) -> String {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight)]
        guard (text as NSString).size(withAttributes: attributes).width > width else { return text }
        let characters = Array(text)
        var lower = 0
        var upper = characters.count
        while lower < upper {
            let count = (lower + upper + 1) / 2
            let candidate = String(characters.prefix(count)) + "…"
            if (candidate as NSString).size(withAttributes: attributes).width <= width {
                lower = count
            } else {
                upper = count - 1
            }
        }
        return String(characters.prefix(lower)) + "…"
    }

    private func drawGrid(_ context: GraphicsContext, camera: BranchGraphCamera, viewport: CGSize) {
        let origin = camera.screenPoint(.zero, in: viewport)
        let spacing = max(23, camera.scale * 22)
        func offset(_ position: CGFloat) -> CGFloat {
            let remainder = position.truncatingRemainder(dividingBy: spacing)
            return remainder >= 0 ? remainder : remainder + spacing
        }
        var dots = Path()
        for x in stride(from: offset(origin.x), to: viewport.width, by: spacing) {
            for y in stride(from: offset(origin.y), to: viewport.height, by: spacing) {
                dots.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
            }
        }
        context.fill(dots, with: .color(Theme.secondary.opacity(reduceTransparency ? 0.27 : 0.22)))
    }

    private func edgePath(_ edge: BranchGraphLayout.Edge, camera: BranchGraphCamera, viewport: CGSize,
                          start: CGPoint, end: CGPoint) -> Path {
        let curve = edge.transition
        var path = Path()
        path.move(to: start)
        path.addLine(to: camera.screenPoint(curve.start, in: viewport))
        path.addCurve(to: camera.screenPoint(curve.end, in: viewport),
                      control1: camera.screenPoint(curve.control1, in: viewport),
                      control2: camera.screenPoint(curve.control2, in: viewport))
        path.addLine(to: end)
        return path
    }

    private func captions(scale: CGFloat) -> [BranchGraphCanvasGeometry.Caption] {
        let subjectFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let contextFont = NSFont.systemFont(ofSize: 10, weight: .medium)
        return layout.nodes.compactMap { node in
            let id = node.id
            let parts = commitContext(for: node, showRefs: scale >= 0.32)
            guard !parts.isEmpty || scale >= 0.64 || id == selectedID else { return nil }
            let subject = node.commit.subject.isEmpty ? String(id.prefix(7)) : node.commit.subject
            let metadata = parts.isEmpty ? nil : parts.joined(separator: " · ")
            let subjectWidth = (subject as NSString).size(withAttributes: [.font: subjectFont]).width
            let contextWidth = ((metadata ?? "") as NSString).size(withAttributes: [.font: contextFont]).width
            return BranchGraphCanvasGeometry.Caption(id: id, text: subject, width: max(subjectWidth, contextWidth),
                                                     priority: labelPriority(id), context: metadata)
        }
    }

    private func commitContext(for node: BranchGraphLayout.Node, showRefs: Bool) -> [String] {
        let id = node.id
        let topicAtNode = topic?.commit == id
        let baseAtNode = base?.commit == id
        let refs = labels[id, default: []].filter { $0.id != topic?.id && $0.id != base?.id }
        var parts: [String] = []
        if let topic, topicAtNode { parts.append("Topic · \(topic.name)") }
        if let base, baseAtNode { parts.append("Base · \(base.name)") }
        if checkoutID == id {
            let named = (topicAtNode && topic?.name == checkoutName) || (baseAtNode && base?.name == checkoutName)
            parts.append(named ? "Checked out" : "Checked out · \(checkoutName)")
        }
        if showRefs { parts += refs.filter { checkoutID != id || $0.name != checkoutName }.map(\.name) }
        if mergeBases.contains(id) { parts.append("Merge base") }
        if node.commit.parents.count > 1 { parts.append("Merge") }
        return parts
    }

    private func labelPriority(_ id: String) -> Int {
        if id == checkoutID || id == selectedID { return 3 }
        if topic?.commit == id || base?.commit == id { return 2 }
        if labels[id] != nil || mergeBases.contains(id) || (layout.nodesByID[id]?.commit.parents.count ?? 0) > 1 { return 1 }
        return 0
    }
}


struct BranchGraphScopeControl: View {
    @Binding var source: BranchGraphScope.Source

    var body: some View {
        let size = BranchGraphCanvasMetrics.scopeControlSize
        let padding = BranchGraphCanvasMetrics.controlPadding
        let spacing: CGFloat = 2
        let height = size.height - 2 * padding
        HStack(spacing: spacing) {
            ForEach(BranchGraphScope.Source.allCases, id: \.self) { scope in
                Button {
                    source = scope
                } label: {
                    Text(scope.rawValue).frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftButton(active: source == scope, compact: true, minimumHeight: height))
                .frame(width: (size.width - 2 * padding - spacing) / 2, height: height)
                .accessibilityAddTraits(source == scope ? .isSelected : [])
                .help(scope == .local ? "Show local branches" : "Show stored remote-tracking branches")
            }
        }
        .padding(padding)
        .modifier(BranchGraphControlSurface())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Branch scope")
    }
}

private struct BranchGraphControlSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.border).allowsHitTesting(false))
            .contentShape(Rectangle())
    }
}
