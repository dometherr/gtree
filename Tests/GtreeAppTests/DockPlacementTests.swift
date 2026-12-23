import CoreGraphics
import Testing
@testable import Gtree

struct DockPlacementTests {
    @Test func protectsTheDockFromMovingOutsideTheWindow() {
        let placement = DockPlacement(workspace: CGSize(width: 1_000, height: 600), dock: CGSize(width: 450, height: 40))
        let defaultCenter = placement.center(x: 0.5, y: 1)
        #expect(defaultCenter == CGPoint(x: 500, y: 572))
        #expect(placement.clamped(CGPoint(x: -100, y: -100)) == CGPoint(x: 233, y: 28))
        #expect(placement.clamped(CGPoint(x: 1_200, y: 800)) == CGPoint(x: 767, y: 572))
        let restored = placement.fractions(at: defaultCenter)
        #expect(restored == CGPoint(x: 0.5, y: 1))
    }

    @Test func adaptsASavedLocationToACompactWindow() {
        let large = DockPlacement(workspace: CGSize(width: 1_400, height: 950), dock: CGSize(width: 450, height: 40))
        let saved = large.fractions(at: large.center(x: 1, y: 0))
        let compact = DockPlacement(workspace: CGSize(width: 850, height: 560), dock: CGSize(width: 450, height: 40))
        #expect(compact.center(x: Double(saved.x), y: Double(saved.y)) == CGPoint(x: 617, y: 28))
    }
}
