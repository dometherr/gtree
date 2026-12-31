import AppKit
import Foundation
import CoreGraphics
import Testing
@testable import Gtree
@testable import GtreeCore

struct BranchGraphLayoutTests {
    private func example() -> BranchGraphLayout {
        BranchGraphLayout(snapshot: BranchGraphSnapshot(nodes: [
            .init(id: "merge", parents: ["main", "topic"], subject: "Merge topic"),
            .init(id: "main", parents: ["fork"], subject: "Base work"),
            .init(id: "topic", parents: ["fork"], subject: "Topic work"),
            .init(id: "fork", parents: [], subject: "Common ancestor")
        ], hasMore: false))
    }

    @Test func actualParentEdgesTravelRightThroughTheSplitAndMerge() throws {
        let graph = example()
        #expect(graph.nodes.map(\.id) == ["fork", "topic", "main", "merge"])
        #expect(graph.edges.count == 4)
        #expect(graph.edges.allSatisfy { $0.parent.position.x < $0.child.position.x })
        let main = try #require(graph.nodesByID["main"])
        let topic = try #require(graph.nodesByID["topic"])
        #expect(main.position.y != topic.position.y)
        #expect(graph.edges.contains { $0.parent.id == "fork" && $0.child.id == "topic" })
        #expect(graph.edges.contains { $0.parent.id == "topic" && $0.child.id == "merge" && !$0.isFirstParent })
        #expect(graph.firstParentLine(from: "merge") == ["merge", "main", "fork"])
        #expect(graph.firstParentLine(from: "topic") == ["topic", "fork"])
    }

    @Test func checkoutLineStaysContinuousWhenUnmergedTipsPrecedeIt() throws {
        // Match the fixture's Git topological walk: unrelated branch tips appear before HEAD.
        let graph = BranchGraphLayout(snapshot: BranchGraphSnapshot(nodes: [
            .init(id: "preview", parents: ["root"], subject: "Preview layout"),
            .init(id: "search-tip", parents: ["search"], subject: "Keep recent searches"),
            .init(id: "search", parents: ["root"], subject: "Add search filters"),
            .init(id: "merge", parents: ["main", "navigation"], subject: "Merge navigation"),
            .init(id: "navigation", parents: ["root"], subject: "Keyboard navigation"),
            .init(id: "main", parents: ["root"], subject: "Workspace defaults"),
            .init(id: "root", parents: [], subject: "Start the workspace")
        ], hasMore: false), preferredTips: ["merge"])

        let root = try #require(graph.nodesByID["root"])
        let main = try #require(graph.nodesByID["main"])
        let checkout = try #require(graph.nodesByID["merge"])
        let searchTip = try #require(graph.nodesByID["search-tip"])
        let navigation = try #require(graph.nodesByID["navigation"])
        let preview = try #require(graph.nodesByID["preview"])
        #expect(navigation.position.y < preview.position.y && navigation.position.y < searchTip.position.y)
        #expect(root.position.y == main.position.y && main.position.y == checkout.position.y)
        let parallel = ["preview", "search", "navigation", "main"].compactMap { graph.nodesByID[$0]?.position }
        #expect(parallel.count == 4 && Set(parallel.map(\.x)).count == 1 && Set(parallel.map(\.y)).count == 4)
        #expect(searchTip.position.x == checkout.position.x)
        #expect(searchTip.position.y != checkout.position.y)
        #expect(graph.edges.count == 7)
        #expect(graph.edges.allSatisfy { $0.parent.position.x < $0.child.position.x })
        let fork = try #require(graph.edges.first { $0.parent.id == "root" && $0.child.id == "navigation" })
        let convergence = try #require(graph.edges.first { $0.parent.id == "navigation" && !$0.isFirstParent })
        #expect(fork.transition.start.y == fork.transition.control1.y)
        #expect(convergence.transition.end.y == convergence.transition.control2.y)
        #expect(fork.transition.start.x - fork.parent.position.x < BranchGraphLayout.columnSpacing * 0.15)
        #expect(convergence.child.position.x - convergence.transition.end.x < BranchGraphLayout.columnSpacing * 0.15)
    }

    @Test func cameraKeepsZoomAnchoredAndHitTestingTracksTheTransformedNodes() throws {
        let graph = example()
        let viewport = CGSize(width: 520, height: 290)
        let fit = BranchGraphCamera.fit(graph.bounds, in: viewport)
        let area = CGRect(origin: .zero, size: viewport)
        #expect(graph.nodes.allSatisfy { area.contains(fit.screenPoint($0.position, in: viewport)) })
        let node = try #require(graph.nodesByID["topic"])
        let point = fit.screenPoint(node.position, in: viewport)
        #expect(BranchGraphCanvasGeometry(layout: graph, camera: fit, viewport: viewport, captions: []).commit(at: point) == node.id)
        let zoomed = fit.zoomed(by: 1.5, around: point, in: viewport)
        let afterZoom = zoomed.screenPoint(node.position, in: viewport)
        #expect(abs(afterZoom.x - point.x) < 0.001)
        #expect(abs(afterZoom.y - point.y) < 0.001)
        let panned = zoomed.panned(by: CGSize(width: 30, height: -14))
        let afterPan = panned.screenPoint(node.position, in: viewport)
        #expect(abs(afterPan.x - point.x - 30) < 0.001)
        #expect(abs(afterPan.y - point.y + 14) < 0.001)
        let pannedScene = BranchGraphCanvasGeometry(layout: graph, camera: panned, viewport: viewport, captions: [])
        #expect(pannedScene.commit(at: afterPan) == node.id)
        #expect(pannedScene.commit(at: CGPoint(x: -100, y: -100)) == nil)
    }

    @Test func fittedOpeningShowsTheFullLoadedHistoryAtWideAndCompactSizes() {
        let commits = (0..<240).reversed().map { index in
            BranchGraphSnapshot.Node(id: String(index), parents: index > 0 ? [String(index - 1)] : [], subject: "Change \(index)")
        }
        let long = BranchGraphLayout(snapshot: BranchGraphSnapshot(nodes: commits, hasMore: true))
        for graph in [example(), long] {
            let wide = BranchGraphCanvasMetrics.fittedCamera(for: graph.bounds, in: CGSize(width: 690, height: 380))
            let compact = BranchGraphCanvasMetrics.fittedCamera(for: graph.bounds, in: CGSize(width: 299, height: 150))
            #expect(wide.scale > compact.scale)
            for viewport in [CGSize(width: 690, height: 380), CGSize(width: 299, height: 150)] {
                let fit = BranchGraphCanvasMetrics.fittedCamera(for: graph.bounds, in: viewport)
                let overlays = BranchGraphCanvasMetrics.controlsFrames(zoomWidth: 184, in: viewport)
                let visible = CGRect(origin: .zero, size: viewport)
                let leading = fit.screenPoint(graph.bounds.origin, in: viewport)
                let trailing = fit.screenPoint(CGPoint(x: graph.bounds.maxX, y: graph.bounds.maxY), in: viewport)
                #expect(visible.contains(leading) && visible.contains(trailing))
                #expect(leading.y > overlays[0].maxY)
                #expect(trailing.y < overlays[1].minY)
                let scene = BranchGraphCanvasGeometry(layout: graph, camera: fit, viewport: viewport, captions: [],
                                                      controlsFrames: overlays)
                #expect(scene.nodes.count == graph.nodes.count)
            }
        }
    }

    @Test func unmodifiedMouseWheelZoomsAroundPointerWhileTrackpadPans() {
        let viewport = CGSize(width: 600, height: 360)
        let initial = BranchGraphCamera(center: CGPoint(x: 150, y: 60), scale: 1)
        let node = CGPoint(x: 180, y: 98)
        let pointer = initial.screenPoint(node, in: viewport)
        let scroll = BranchGraphScroll(delta: CGSize(width: 0, height: 2), precise: false, gesture: false, command: false)
        let zoomed = scroll.applying(to: initial, at: pointer, in: viewport)
        #expect(zoomed.scale > initial.scale)
        let afterZoom = zoomed.screenPoint(node, in: viewport)
        #expect(abs(afterZoom.x - pointer.x) < 0.001)
        #expect(abs(afterZoom.y - pointer.y) < 0.001)
        let trackpad = BranchGraphScroll(delta: CGSize(width: 14, height: -9), precise: true, gesture: true, command: false)
        let panned = trackpad.applying(to: initial, at: pointer, in: viewport)
        #expect(panned.scale == initial.scale)
        #expect(panned.screenPoint(node, in: viewport) == CGPoint(x: pointer.x + 14, y: pointer.y - 9))
        let horizontalWheel = BranchGraphScroll(delta: CGSize(width: -2, height: 0), precise: false, gesture: false, command: false)
        let zoomedOut = horizontalWheel.applying(to: initial, at: pointer, in: viewport)
        #expect(zoomedOut.scale < initial.scale)
        #expect(abs(zoomedOut.screenPoint(node, in: viewport).y - pointer.y) < 0.001)
        let highResolutionWheel = BranchGraphScroll(delta: trackpad.delta, precise: true, gesture: false, command: false)
        #expect(highResolutionWheel.applying(to: initial, at: pointer, in: viewport).scale < initial.scale)
        let commandTrackpad = BranchGraphScroll(delta: trackpad.delta, precise: true, gesture: true, command: true)
        #expect(commandTrackpad.applying(to: initial, at: pointer, in: viewport).scale < initial.scale)
    }

    @Test func onlyDrawnLabelRectsSelectAfterPanningAndZooming() throws {
        let graph = example()
        let viewport = CGSize(width: 620, height: 360)
        let captions: [BranchGraphCanvasGeometry.Caption] = [
            .init(id: "topic", text: "Topic label", width: 70, priority: 2),
            .init(id: "topic", text: "Second position", width: 90, priority: 1),
            .init(id: "topic", text: "Suppressed label", width: 70, priority: 0)
        ]
        let fit = BranchGraphCamera.fit(graph.bounds, in: viewport)
        let initial = BranchGraphCanvasGeometry(layout: graph, camera: fit, viewport: viewport, captions: captions)
        #expect(initial.labels.count == 2)
        #expect(!initial.labels.contains { $0.text == "Suppressed label" })
        let label = try #require(initial.labels.first)
        let oldCenter = CGPoint(x: label.rect.midX, y: label.rect.midY)
        #expect(initial.commit(at: oldCenter) == "topic")
        #expect(initial.commitTarget(at: oldCenter)?.anchor == label.rect)
        let topic = try #require(initial.nodes.first(where: { $0.id == "topic" }))
        #expect(initial.commitTarget(at: topic.point)?.id == "topic")
        let moved = fit.zoomed(by: 1.18, around: .zero, in: viewport).panned(by: CGSize(width: 92, height: 70))
        let updated = BranchGraphCanvasGeometry(layout: graph, camera: moved, viewport: viewport, captions: captions)
        let newLabel = try #require(updated.labels.first)
        #expect(updated.commit(at: CGPoint(x: newLabel.rect.midX, y: newLabel.rect.midY)) == "topic")
        #expect(updated.commitTarget(at: CGPoint(x: newLabel.rect.midX, y: newLabel.rect.midY))?.anchor == newLabel.rect)
        #expect(updated.commit(at: oldCenter) != "topic")
        let away = moved.panned(by: CGSize(width: -1_000, height: -1_000))
        let empty = BranchGraphCanvasGeometry(layout: graph, camera: away, viewport: viewport, captions: captions)
        #expect(empty.labels.isEmpty)
        #expect(empty.commit(at: oldCenter) == nil)
    }

    @Test @MainActor func hoverPreviewFitsInsideTheCanvasWithoutCoveringItsAnchor() throws {
        let wide = CGRect(x: 0, y: 0, width: 620, height: 360)
        let compact = CGRect(x: 0, y: 0, width: 299, height: 150)
        let anchors = [CGRect(x: 3, y: 17, width: 16, height: 16),
                       CGRect(x: 279, y: 114, width: 16, height: 16),
                       CGRect(x: 140, y: 67, width: 16, height: 16)]
        for bounds in [wide, compact] {
            let safeArea = bounds.insetBy(dx: BranchGraphCanvasMetrics.cornerRadius,
                                         dy: BranchGraphCanvasMetrics.cornerRadius)
            for anchor in anchors {
                let preview = try #require(BranchGraphCommitPreview.frame(height: 84, near: anchor, in: bounds))
                #expect(safeArea.contains(preview))
                #expect(!preview.intersects(anchor))
            }
        }
        let narrow = try #require(BranchGraphCommitPreview.frame(height: 84, near: anchors[2], in: compact))
        #expect(narrow.width < 256)
        #expect(BranchGraphCommitPreview.frame(height: 84, near: anchors[2],
                                               in: CGRect(x: 0, y: 0, width: 299, height: 70)) == nil)
    }

    @Test func canvasViewportUsesFullHeightExceptForPanelInsets() {
        let wide = BranchGraphCanvasMetrics.viewport(in: CGSize(width: 896, height: 440))
        let narrow = BranchGraphCanvasMetrics.viewport(in: CGSize(width: 315, height: 216))
        #expect(wide == CGSize(width: 880, height: 432))
        #expect(narrow == CGSize(width: 299, height: 208))

        let graph = example()
        for viewport in [wide, narrow] {
            let camera = BranchGraphCamera.fit(graph.bounds, in: viewport)
            let scene = BranchGraphCanvasGeometry(layout: graph, camera: camera, viewport: viewport, captions: [])
            #expect(scene.nodes.count == graph.nodes.count)
            #expect(scene.commit(at: CGPoint(x: 1, y: 1)) == nil)
            let outline = BranchGraphCanvasMetrics.outline(in: scene.bounds)
            #expect(!outline.contains(CGPoint(x: 1, y: 1)))
            #expect(outline.contains(CGPoint(x: viewport.width / 2, y: 1)))
        }
    }

    @Test func typedZoomUsesPercentagesAndClampsToCameraBounds() {
        let english = Locale(identifier: "en_US")
        let french = Locale(identifier: "fr_FR")
        #expect(BranchGraphZoomPercentage.scale(from: " 125.5 % ", locale: english) == 1.255)
        #expect(BranchGraphZoomPercentage.scale(from: "125,5 %", locale: french) == 1.255)
        #expect(BranchGraphZoomPercentage.scale(from: "150", locale: english) == 1.5)
        #expect(BranchGraphZoomPercentage.scale(from: "0", locale: english) == BranchGraphCamera.minimumScale)
        #expect(BranchGraphZoomPercentage.scale(from: "275%", locale: english) == BranchGraphCamera.maximumScale)
        for invalid in ["", "%%", "NaN", "150% text", "1e3", "150%%"] {
            #expect(BranchGraphZoomPercentage.scale(from: invalid, locale: english) == nil)
        }
        for scale in [BranchGraphCamera.minimumScale, 1.5, BranchGraphCamera.maximumScale] {
            let displayed = BranchGraphZoomPercentage.display(scale, locale: french)
            #expect(BranchGraphZoomPercentage.scale(from: displayed, locale: french) == scale)
        }
    }

    @MainActor @Test func canvasControlsAvoidCommitTargetsAndHoverPreviewOnCompactCanvas() throws {
        let graph = example()
        let viewport = CGSize(width: 299, height: 175)
        let bounds = CGRect(origin: .zero, size: viewport)
        let controls = BranchGraphCanvasMetrics.controlsFrames(zoomWidth: 184, in: viewport)
        let node = try #require(graph.nodesByID["topic"])
        let centered = BranchGraphCamera(center: node.position, scale: 1)
        let captions: [BranchGraphCanvasGeometry.Caption] = [.init(id: node.id, text: "Topic", width: 80, priority: 1)]
        let surface = BranchGraphPointerView.Surface(frame: bounds)
        let container = NSView(frame: bounds)
        container.addSubview(surface)
        surface.outline = BranchGraphCanvasMetrics.outline(in: bounds)
        surface.controlsFrames = controls
        #expect(controls.count == 2)

        for control in controls {
            let pointer = CGPoint(x: control.midX, y: control.midY)
            let camera = centered.panned(by: CGSize(width: pointer.x - viewport.width / 2, height: pointer.y - viewport.height / 2))
            let scene = BranchGraphCanvasGeometry(layout: graph, camera: camera, viewport: viewport, captions: captions,
                                                  controlsFrames: controls)
            #expect(surface.hitTest(surface.convert(pointer, to: container)) == nil)
            #expect(scene.commit(at: pointer) == nil)
            #expect(scene.labels.allSatisfy { label in !controls.contains { $0.intersects(label.rect) } })
            let revealed = camera.revealing(node.position, avoiding: controls, in: viewport)
            #expect(revealed.scale == camera.scale)
            #expect(!controls.contains { $0.contains(revealed.screenPoint(node.position, in: viewport)) })

            let anchorY = control.midY < viewport.height / 2 ? control.maxY + 4 : control.minY - 21
            let anchor = CGRect(x: control.midX, y: anchorY, width: 16, height: 16)
            let preview = try #require(BranchGraphCommitPreview.frame(height: 76, near: anchor, in: bounds,
                                                                     avoiding: controls))
            #expect(bounds.contains(preview) && !preview.intersects(anchor))
            #expect(!controls.contains { $0.intersects(preview) })
        }

        let graphPoint = CGPoint(x: 52, y: 80)
        #expect(surface.hitTest(surface.convert(graphPoint, to: container)) === surface)
    }

    @Test func subjectAndContextShareOneClickableCallout() throws {
        let graph = example()
        let viewport = BranchGraphCanvasMetrics.viewport(in: CGSize(width: 550, height: 410))
        let camera = BranchGraphCamera.fit(graph.bounds, in: viewport)
        let captions: [BranchGraphCanvasGeometry.Caption] = [
            .init(id: "topic", text: "Topic work", width: 112, priority: 1, context: "feature/topic"),
            .init(id: "merge", text: "Merge topic", width: 152, priority: 3, context: "Checked out · main · Merge")
        ]
        let scene = BranchGraphCanvasGeometry(layout: graph, camera: camera, viewport: viewport, captions: captions)
        let merge = try #require(scene.labels.first(where: { $0.id == "merge" }))
        #expect(merge.text == "Merge topic")
        #expect(merge.context == "Checked out · main · Merge")
        #expect(scene.commit(at: CGPoint(x: merge.rect.midX, y: merge.rect.minY + 8)) == "merge")
        #expect(scene.commit(at: CGPoint(x: merge.rect.midX, y: merge.rect.maxY - 8)) == "merge")
        let topic = try #require(scene.labels.first(where: { $0.id == "topic" }))
        #expect(topic.text == "Topic work" && topic.context == "feature/topic")
        #expect(!topic.rect.intersects(merge.rect))
    }

    @Test func inspectorOpeningRecentersAPannedGraphWithoutChangingZoom() throws {
        let graph = example()
        let full = BranchGraphCanvasMetrics.viewport(in: CGSize(width: 800, height: 440))
        let open = BranchGraphCanvasMetrics.viewport(in: CGSize(width: 320, height: 440))
        let node = try #require(graph.nodesByID["fork"])
        let before = BranchGraphCamera(center: CGPoint(x: graph.bounds.midX, y: graph.bounds.midY), scale: 1.66)
            .panned(by: CGSize(width: -140, height: 0))
        #expect(CGRect(origin: .zero, size: full).contains(before.screenPoint(node.position, in: full)))
        #expect(!CGRect(origin: .zero, size: open).contains(before.screenPoint(node.position, in: open)))
        let adjusted = before.centeredKeepingVisible(node.position, graphBounds: graph.bounds, in: open)
        #expect(adjusted.scale == before.scale)
        #expect(CGRect(origin: .zero, size: open).insetBy(dx: 22, dy: 22)
            .contains(adjusted.screenPoint(node.position, in: open)))
        #expect(adjusted.center != node.position)

        let zoomedOut = BranchGraphCamera(center: before.center, scale: 0.40)
        let centered = zoomedOut.centeredKeepingVisible(node.position, graphBounds: graph.bounds, in: open)
        #expect(centered.scale == zoomedOut.scale)
        #expect(centered.center == CGPoint(x: graph.bounds.midX, y: graph.bounds.midY))
    }

    @Test func inspectorFitsAndCanResizeInBothOrientations() {
        let wide = BranchGraphInspectorSplit(viewport: CGSize(width: 960, height: 480),
                                            preferredWidth: 420, preferredHeight: 900)
        #expect(wide.horizontal && wide.size == 420)
        #expect(wide.minimum == 260 && wide.maximum == 627)
        #expect(wide.occupied == 438)
        let compact = BranchGraphInspectorSplit(viewport: CGSize(width: 560, height: 310),
                                               preferredWidth: 420, preferredHeight: 900)
        #expect(!compact.horizontal)
        #expect(abs(compact.maximum - 198.56) < 0.001 && compact.size == compact.maximum)
        #expect(abs(compact.occupied - 216.56) < 0.001)
        let short = BranchGraphInspectorSplit(viewport: CGSize(width: 560, height: 190),
                                             preferredWidth: 0, preferredHeight: 0)
        #expect(short.maximum > short.minimum)
        #expect(short.size == short.defaultSize && short.size <= short.maximum)
    }
}
