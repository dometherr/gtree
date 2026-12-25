import CoreGraphics
import Testing
@testable import Gtree

struct IconTooltipPlacementTests {
    private let viewport = CGRect(x: 10, y: 10, width: 300, height: 200)
    private let tooltip = CGSize(width: 70, height: 24)

    @Test func placesTheTooltipJustBelowTheControl() {
        let control = CGRect(x: 90, y: 100, width: 32, height: 32)
        #expect(IconTooltipPlacement.origin(near: control, in: viewport, size: tooltip) == CGPoint(x: 71, y: 73))
    }

    @Test func placesTheTooltipAboveABottomControlAndClampsItAtTheSide() {
        let control = CGRect(x: 278, y: 14, width: 28, height: 32)
        #expect(IconTooltipPlacement.origin(near: control, in: viewport, size: tooltip) == CGPoint(x: 240, y: 49))
    }
}
