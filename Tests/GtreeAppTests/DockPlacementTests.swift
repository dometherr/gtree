import CoreGraphics
import Testing
@testable import Gtree

struct DockPlacementTests {
    @Test func protectsTheDockFromMovingOutsideTheWindow() {
        let placement = DockPlacement(workspace: CGSize(width: 1_000, height: 600), dock: CGSize(width: 450, height: 40))
        let bottomCenter = placement.center(x: 0.5, y: 1)
        #expect(bottomCenter == CGPoint(x: 500, y: 572))
        #expect(placement.clamped(CGPoint(x: -100, y: -100)) == CGPoint(x: 233, y: 28))
        #expect(placement.clamped(CGPoint(x: 1_200, y: 800)) == CGPoint(x: 767, y: 572))
        let restored = placement.fractions(at: bottomCenter)
        #expect(restored == CGPoint(x: 0.5, y: 1))
    }

    @Test func defaultDockPositionStaysNearTopCenterAtDifferentWindowSizes() {
        let dock = CGSize(width: 454, height: 46)
        for workspace in [CGSize(width: 1_400, height: 950), CGSize(width: 850, height: 560)] {
            let placement = DockPlacement(workspace: workspace, dock: dock)
            let center = placement.center(x: DockPlacement.defaultX, y: DockPlacement.defaultY)
            #expect(abs(center.x - workspace.width / 2) < workspace.width * 0.05)
            #expect(center.y > dock.height / 2)
            #expect(center.y < workspace.height * 0.15)
            let restored = placement.fractions(at: center)
            #expect(abs(restored.x - DockPlacement.defaultX) < 0.0001)
            #expect(abs(restored.y - DockPlacement.defaultY) < 0.0001)
        }
    }

    @Test func adaptsASavedLocationToACompactWindow() {
        let large = DockPlacement(workspace: CGSize(width: 1_400, height: 950), dock: CGSize(width: 450, height: 40))
        let saved = large.fractions(at: large.center(x: 1, y: 0))
        let compact = DockPlacement(workspace: CGSize(width: 850, height: 560), dock: CGSize(width: 450, height: 40))
        #expect(compact.center(x: Double(saved.x), y: Double(saved.y)) == CGPoint(x: 617, y: 28))
    }

    @Test func protectsPreviewHeadersOnlyWhenTheDockOverlaps() {
        let placement = DockPlacement(workspace: CGSize(width: 1_200, height: 850), dock: CGSize(width: 450, height: 46))
        let dock = placement.frame(x: DockPlacement.defaultX, y: DockPlacement.defaultY)
        let collapsed = CGRect(x: 260, y: 49, width: 620, height: 120)
        let expanded = collapsed.offsetBy(dx: 0, dy: 120)
        #expect(DockPlacement.headerClearance(header: collapsed, dock: dock) == dock.maxY + 8 - collapsed.minY)
        #expect(DockPlacement.headerClearance(header: expanded, dock: dock) == 0)
        #expect(DockPlacement.headerClearance(header: collapsed, dock: dock.offsetBy(dx: 0, dy: 300)) == 0)
        #expect(DockPlacement.headerClearance(header: collapsed, dock: dock.offsetBy(dx: 900, dy: 0)) == 0)
        #expect(DockPlacement.headerClearance(header: collapsed, dock: .zero) == 0)
    }
}
