import Foundation
import Testing
@testable import Gtree

struct ConflictRegionsTests {
    @Test func tracksMarkerRangesInTheEditedTextUsingTextKitOffsets() {
        let first = "<<<<<<< HEAD\r\none\r\n=======\r\ntwo\r\n>>>>>>> incoming\r\n"
        let second = "<<<<<<< HEAD\nthree\n=======\nfour\n>>>>>>> incoming"
        let edited = "🙂\n" + first + "\nextra\n" + second
        let ranges = ConflictRegions.ranges(in: edited, markerSize: 7)
        #expect(ranges.map { (edited as NSString).substring(with: $0) } == [first, second])
        #expect(ranges.first?.location == 3)
        #expect(ConflictRegions.ranges(in: "Resolved text\n" + second, markerSize: 7).count == 1)
    }

    @Test func keepsAnOpenRegionWhileItsMarkersAreBeingEdited() {
        let edited = "loose >>> text\n<<< HEAD\nvalue"
        let ranges = ConflictRegions.ranges(in: edited, markerSize: 3)
        #expect(ranges.map { (edited as NSString).substring(with: $0) } == ["<<< HEAD\nvalue"])
        #expect(ConflictRegions.ranges(in: edited, markerSize: 7).isEmpty)
    }
}
