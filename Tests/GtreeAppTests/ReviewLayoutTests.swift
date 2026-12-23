import CoreGraphics
import Testing
@testable import Gtree

@MainActor
struct ReviewLayoutTests {
    @Test func requestActionsStayInOrderAndWrapWithoutDuplicatingControls() {
        let sizes = [90.0, 100.0, 64.0, 84.0].map { CGSize(width: $0, height: 30) }
        #expect(ReviewActionLayout.rows(width: 400, sizes: sizes) == [0..<4])
        #expect(ReviewActionLayout.rows(width: 280, sizes: sizes) == [0..<2, 2..<4])
        #expect(ReviewActionLayout.rows(width: 140, sizes: sizes) == [0..<1, 1..<2, 2..<3, 3..<4])
        #expect(ReviewActionLayout.rows(width: 20, sizes: sizes).flatMap(Array.init) == [0, 1, 2, 3])
    }
}
