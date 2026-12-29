import CoreGraphics
import Observation
import Testing
@testable import Tagwerk

struct TaskGripDragTests {
    @MainActor @Test func scrollingKeepsGestureCoordinatesLiveWithoutInvalidatingLayout() {
        let geometry = DayGridGeometry()
        geometry.canvasFrame = CGRect(x: 0, y: 0, width: 320, height: 2400)
        geometry.update(.init(y: 0, maxY: 1900), aligningDrop: false)
        let layout = ChangeFlag()
        withObservationTracking {
            _ = geometry.contentLimit
            _ = geometry.canvasHeight
            _ = geometry.dropY
        } onChange: { layout.fire() }

        for offset in stride(from: 10, through: 1800, by: 10) {
            geometry.canvasFrame.origin.y = -CGFloat(offset)
            geometry.update(.init(y: CGFloat(offset), maxY: 1900), aligningDrop: false)
        }
        #expect(!layout.fired)
        #expect(geometry.canvasFrame.minY == -1800)
        #expect(geometry.extent.target(direction: 1, step: 200) == 1900)
        geometry.update(.init(y: 1840.7, maxY: 1900), aligningDrop: true)
        #expect(layout.fired)
        #expect(geometry.dropY == 1841)
        geometry.update(.init(y: 1850, maxY: 2000), aligningDrop: false)
        #expect(geometry.dropY == nil)
        #expect(geometry.contentLimit == 2000)
    }

    @Test func hasStarted_belowDistance_isFalse() {
        #expect(!TaskGripDrag.hasStarted(translation: .zero))
        #expect(!TaskGripDrag.hasStarted(translation: CGSize(width: 5, height: 5)))
    }

    @Test func hasStarted_atOrBeyondDistance_isTrue() {
        #expect(TaskGripDrag.hasStarted(translation: CGSize(width: 0, height: 8)))
        #expect(TaskGripDrag.hasStarted(translation: CGSize(width: -6, height: 6)))
    }

    @Test func edgeScrollDirection_nearBottom_scrollsDown() {
        #expect(TaskGripDrag.edgeScrollDirection(atY: 560, upperLimit: 100, lowerLimit: 600) == 1)
        // Past the panel's top the direction still points down.
        #expect(TaskGripDrag.edgeScrollDirection(atY: 700, upperLimit: 100, lowerLimit: 600) == 1)
    }

    @Test func edgeScrollDirection_nearTop_scrollsUp() {
        #expect(TaskGripDrag.edgeScrollDirection(atY: 130, upperLimit: 100, lowerLimit: 600) == -1)
    }

    @Test func edgeScrollDirection_inTheMiddle_doesNotScroll() {
        #expect(TaskGripDrag.edgeScrollDirection(atY: 350, upperLimit: 100, lowerLimit: 600) == 0)
        // Exactly at the margin is still inside.
        #expect(TaskGripDrag.edgeScrollDirection(atY: 540, upperLimit: 100, lowerLimit: 600) == 0)
        #expect(TaskGripDrag.edgeScrollDirection(atY: 160, upperLimit: 100, lowerLimit: 600) == 0)
    }

    // MARK: Edge scrolling in the coordinates of scrollTo(y:)

    /// The numbers of the grid on the pool simulator (measured on CI): the content offset starts at the top inset of 166 pt, the
    /// container (545 pt) excludes the insets, the content is 1506.67 pt high.
    private func extent(offset: CGFloat) -> TaskGripDrag.EdgeScrollExtent {
        TaskGripDrag.EdgeScrollExtent(contentOffsetY: offset, topInset: 166, contentHeight: 1506.67, containerHeight: 545)
    }

    @Test func extent_atTheTop_isZeroAndTheContentOffsetIsTheNegativeInset() {
        #expect(extent(offset: -166).y == 0)
    }

    @Test func extent_addsTheTopInsetToTheContentOffset() {
        #expect(extent(offset: 107).y == 273)
    }

    @Test func extent_endsWhereTheContentEnds() {
        // 1506.67 - 545 = 961.67 in the coordinates of scrollTo(y:); the content offset there is 795.67 (bottom inset 163 pt).
        #expect(abs(extent(offset: 0).maxY - 961.67) < 0.001)
    }

    @Test func extent_contentSmallerThanTheContainer_hasNoRange() {
        let small = TaskGripDrag.EdgeScrollExtent(contentOffsetY: -166, topInset: 166, contentHeight: 300, containerHeight: 545)
        #expect(small.maxY == 0)
        #expect(small.target(direction: 1) == nil)
        #expect(small.target(direction: -1) == nil)
    }

    @Test func target_down_movesByOneStepInTheCoordinatesOfScrollTo() {
        // Not 107 + 6 = 113: that would be a position 166 pt above the current one (the bug).
        #expect(extent(offset: 107).target(direction: 1) == 279)
    }

    @Test func target_up_movesByOneStep() {
        #expect(extent(offset: 107).target(direction: -1) == 267)
    }

    @Test func target_neverLeavesTheRange() {
        let nearEnd = TaskGripDrag.EdgeScrollExtent(y: 960, maxY: 961.67)
        #expect(nearEnd.target(direction: 1) == 961.67)
        let nearTop = TaskGripDrag.EdgeScrollExtent(y: 2, maxY: 961.67)
        #expect(nearTop.target(direction: -1) == 0)
    }

    @Test func target_atAnEnd_hasNoStepInThatDirection() {
        let atEnd = TaskGripDrag.EdgeScrollExtent(y: 961.67, maxY: 961.67)
        #expect(atEnd.target(direction: 1) == nil)
        #expect(abs((atEnd.target(direction: -1) ?? 0) - 955.67) < 0.001)
        let atTop = TaskGripDrag.EdgeScrollExtent(y: 0, maxY: 961.67)
        #expect(atTop.target(direction: -1) == nil)
        #expect(atTop.target(direction: 1) == 6)
    }

    @Test func eventEdgesStopAtTheGridAndNeverJumpFromOutsideIt() {
        var extent = TaskGripDrag.EdgeScrollExtent(y: 204, maxY: 1200)
        #expect(extent.target(direction: -1, minimumY: 200) == 200)
        extent.y = 200
        #expect(extent.target(direction: -1, minimumY: 200) == nil)
        extent.y = 180
        #expect(extent.target(direction: -1, minimumY: 200) == nil)
        extent.y = 1360
        #expect(extent.target(direction: 1) == nil)
        #expect(extent.target(direction: -1) == 1354)
    }

    @Test func target_withoutDirection_hasNoStep() {
        #expect(extent(offset: 107).target(direction: 0) == nil)
    }

    @Test func target_walkingDown_reachesTheEndAndStopsThere() {
        var current = extent(offset: -166)
        var steps = 0
        while let target = current.target(direction: 1) {
            #expect(target > current.y)
            current.y = target
            steps += 1
            if steps > 1000 { break }
        }
        #expect(current.y == current.maxY)
        #expect(steps == 161)  // ceil(961.67 / 6)
    }

    @Test func edgeScrollDistance_isTheSpeedOverTheElapsedTime() {
        #expect(abs(TaskGripDrag.edgeScrollDistance(elapsed: 0.016) - 6) < 0.001)
        #expect(abs(TaskGripDrag.edgeScrollDistance(elapsed: 0.032) - 12) < 0.001)
    }

    @Test func edgeScrollDistance_afterAStall_isCappedAndNeverNegative() {
        #expect(abs(TaskGripDrag.edgeScrollDistance(elapsed: 2) - 37.5) < 0.001)
        #expect(TaskGripDrag.edgeScrollDistance(elapsed: -1) == 0)
        #expect(TaskGripDrag.edgeScrollDistance(elapsed: 0) == 0)
    }
}
