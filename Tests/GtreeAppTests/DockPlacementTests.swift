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

    @Test func centersOnTheWindowAndAlignsToTheMeasuredTitle() {
        let placement = DockPlacement(workspace: CGSize(width: 1_856, height: 1_050), dock: CGSize(width: 454, height: 46))
        var frames = DockFrames(title: CGRect(x: 250, y: 117, width: 360, height: 30),
                                cards: CGRect(x: 1_396, y: 95, width: 432, height: 75))
        #expect(placement.titleRowCenter(in: frames) == CGPoint(x: 928, y: 132))

        frames.title?.size.width = 455
        #expect(placement.titleRowCenter(in: frames) == CGPoint(x: 944, y: 132))

        frames.title?.size.width = 350
        frames.cards?.origin.x = 1_120
        #expect(placement.titleRowCenter(in: frames) == CGPoint(x: 881, y: 132))
    }

    @Test func allowsRoomForThePathOnlyWhenItIntersectsTheDock() {
        let placement = DockPlacement(workspace: CGSize(width: 1_856, height: 1_050), dock: CGSize(width: 454, height: 46))
        var frames = DockFrames(title: CGRect(x: 250, y: 117, width: 350, height: 30),
                                path: CGRect(x: 250, y: 152, width: 500, height: 13),
                                cards: CGRect(x: 1_396, y: 95, width: 432, height: 75))
        #expect(placement.titleRowCenter(in: frames) == CGPoint(x: 989, y: 132))

        frames.path?.origin.y = 157
        #expect(placement.titleRowCenter(in: frames) == CGPoint(x: 928, y: 132))
    }

    @Test func reservesARowOnlyWhileTheOverviewIsVisible() {
        let placement = DockPlacement(workspace: CGSize(width: 850, height: 560), dock: CGSize(width: 454, height: 46))
        let frames = DockFrames(title: CGRect(x: 248, y: 88, width: 350, height: 30),
                                cards: CGRect(x: 630, y: 63, width: 205, height: 65),
                                column: CGRect(x: 238, y: 49, width: 602, height: 450),
                                overview: CGRect(x: 238, y: 49, width: 602, height: 81))
        #expect(placement.titleRowCenter(in: frames) == nil)
        #expect(placement.titleRowCenter(in: DockFrames()) == nil)
        let shown = placement.automatic(in: frames, overviewVisible: true)
        let hidden = placement.automatic(in: frames, overviewVisible: false)
        #expect(shown.reservedHeight == 55 && hidden.reservedHeight == 0)
        #expect(shown.center == CGPoint(x: 465, y: 162))
        #expect(hidden.center == CGPoint(x: 539, y: 72))
    }

    @Test func titleAndFallbackPositionsSurviveOverviewReversalsAndPartialMeasurements() {
        let placement = DockPlacement(workspace: CGSize(width: 1_856, height: 1_050), dock: CGSize(width: 454, height: 46))
        let complete = DockFrames(title: CGRect(x: 250, y: 117, width: 360, height: 30),
                                  path: CGRect(x: 250, y: 151, width: 160, height: 13),
                                  cards: CGRect(x: 1_396, y: 95, width: 432, height: 75),
                                  column: CGRect(x: 248, y: 49, width: 1_598, height: 900),
                                  overview: CGRect(x: 248, y: 49, width: 1_598, height: 121),
                                  compactOverview: false)
        var missingTitle = complete
        missingTitle.title = nil
        var movingColumn = complete
        movingColumn.column?.origin.y = 0
        var movingHeader = complete
        movingHeader.cards?.origin.y = 0
        var collapsedMeasurement = complete
        collapsedMeasurement.overview?.size.height = 0

        var frames = DockFrames().updating(with: missingTitle)
        #expect(placement.automatic(in: frames, overviewVisible: true).center == nil)
        frames = frames.updating(with: complete)
        for (visible, sample) in [(false, DockFrames()), (true, missingTitle), (false, movingColumn),
                                  (true, movingHeader), (false, collapsedMeasurement), (true, complete)] {
            frames = frames.updating(with: sample)
            let automatic = placement.automatic(in: frames, overviewVisible: visible)
            #expect(automatic.reservedHeight == 0)
            #expect(automatic.center == (visible ? CGPoint(x: 928, y: 132) : CGPoint(x: 1_047, y: 72)))
        }

        var compact = complete
        compact.compactOverview = true
        compact.overview?.size.height = 40
        frames = frames.updating(with: compact)
        for (visible, sample) in [(true, compact), (false, DockFrames()), (true, movingColumn),
                                  (false, collapsedMeasurement), (true, compact)] {
            frames = frames.updating(with: sample)
            let automatic = placement.automatic(in: frames, overviewVisible: visible)
            #expect(automatic.center == (visible ? CGPoint(x: 928, y: 121) : CGPoint(x: 1_047, y: 72)))
            #expect(automatic.reservedHeight == (visible ? 55 : 0))
        }
    }

    @Test func hiddenStartupOverlaysTheWorkspaceWithoutReservingHeight() throws {
        let placement = DockPlacement(workspace: CGSize(width: 850, height: 560), dock: CGSize(width: 454, height: 46))
        let column = CGRect(x: 238, y: 49, width: 602, height: 105)
        let hidden = placement.automatic(in: DockFrames(column: column), overviewVisible: false)
        #expect(hidden.reservedHeight == 0)
        #expect(try #require(hidden.center) == CGPoint(x: 539, y: 72))
        #expect(placement.automatic(in: DockFrames(), overviewVisible: false).reservedHeight == 0)
    }

    @Test func resetAndLegacyDefaultsFollowTheHeaderWhileCustomPositionsPersist() {
        let placement = DockPlacement(workspace: CGSize(width: 850, height: 560), dock: CGSize(width: 454, height: 46))
        #expect(placement.savedCenter(x: nil, y: nil) == nil)
        #expect(placement.savedCenter(x: 0.4692, y: 0.0586) == nil)
        #expect(placement.savedCenter(x: 0.8, y: 0.2) == placement.center(x: 0.8, y: 0.2))
    }

    @Test func adaptsASavedLocationToACompactWindow() {
        let large = DockPlacement(workspace: CGSize(width: 1_400, height: 950), dock: CGSize(width: 450, height: 40))
        let saved = large.fractions(at: large.center(x: 1, y: 0))
        let compact = DockPlacement(workspace: CGSize(width: 850, height: 560), dock: CGSize(width: 450, height: 40))
        #expect(compact.center(x: Double(saved.x), y: Double(saved.y)) == CGPoint(x: 617, y: 28))
    }
}
