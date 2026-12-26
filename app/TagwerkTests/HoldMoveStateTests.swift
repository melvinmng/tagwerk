import CoreGraphics
import Testing
@testable import Tagwerk

/// Hold and drag of a grid entry (plan-tomorrow, SR1): scrolling stays free until the hold is recognised.
struct HoldMoveStateTests {
    private let viewport = CGRect(x: 10, y: 120, width: 350, height: 500)

    @Test func dayStripSidesAndVerticalEdgesNeverCompete() {
        func edge(_ x: CGFloat, _ y: CGFloat) -> HoldMoveState.Edge {
            HoldMoveState.edge(at: CGPoint(x: x, y: y), in: viewport)
        }
        #expect(edge(180, 400) == .none)
        #expect(edge(180, 172) == .weekday(3))
        #expect(edge(10, 140) == .weekday(0))
        #expect(edge(360, 140) == .weekday(6))
        #expect(edge(180, 180) == .scroll(-1))
        #expect(edge(180, 610) == .scroll(1))
        #expect(edge(180, 665) == .scroll(1))
        #expect(edge(20, 180) == .changeDay(-1))
        #expect(edge(345, 610) == .changeDay(1))
        #expect(edge(345, 610).scrollDirection == 0)
        #expect(edge(180, 610) == .scroll(1))
        #expect(HoldMoveState.edge(at: .zero, in: .zero) == .none)
    }

    @Test func diagonalPassesThroughTheScrollBandsKeepTheirTimeUntilTheSideTakesOver() {
        var hold = HoldMoveState()
        hold.begin(at: CGPoint(x: 220, y: 242))
        #expect(hold.move(to: CGPoint(x: 170, y: 226), in: viewport) == .crossing(-1, x: 170))
        #expect(hold.move(to: CGPoint(x: 167, y: 225), in: viewport) == .crossing(-1, x: 170))
        #expect(hold.move(to: CGPoint(x: 80, y: 198), in: viewport) == .crossing(-1, x: 80))
        #expect(hold.move(to: CGPoint(x: 20, y: 178), in: viewport) == .changeDay(-1))
        #expect(hold.translation(gridOffset: 0) == -64)

        hold.begin(at: CGPoint(x: 130, y: 550))
        #expect(hold.move(to: CGPoint(x: 210, y: 570), in: viewport) == .crossing(1, x: 210))
        #expect(hold.move(to: CGPoint(x: 340, y: 614), in: viewport) == .changeDay(1))
        // Turning back into the grid and then moving vertically must scroll without a pause.
        #expect(hold.move(to: CGPoint(x: 210, y: 570), in: viewport) == .crossing(1, x: 210))
        #expect(hold.move(to: CGPoint(x: 211, y: 592), in: viewport) == .scroll(1))
    }

    @Test func firstVisibleEntryCanMoveDownThroughTheNewStripWithoutPagingOrScrollingUp() {
        var hold = HoldMoveState()
        hold.begin(at: CGPoint(x: 180, y: 150))
        for y: CGFloat in [151, 165, 175, 201, 235] {
            #expect(hold.move(to: CGPoint(x: 180, y: y), in: viewport) == .none)
        }
        // The finger can still return to the upper edge and choose a weekday.
        #expect(hold.move(to: CGPoint(x: 180, y: 190), in: viewport) == .scroll(-1))
        #expect(hold.move(to: CGPoint(x: 180, y: 150), in: viewport) == .weekday(3))
    }

    @Test func touchingAnEdgeDoesNotTriggerItUntilTheFingerMovesTowardsIt() {
        var hold = HoldMoveState()
        hold.begin(at: CGPoint(x: 340, y: 610))
        #expect(hold.move(to: CGPoint(x: 341, y: 590), in: viewport) == .none)
        #expect(hold.move(to: CGPoint(x: 314, y: 580), in: viewport) == .none)
        #expect(hold.move(to: CGPoint(x: 313, y: 605), in: viewport) == .scroll(1))
        #expect(hold.move(to: CGPoint(x: 340, y: 605), in: viewport) == .changeDay(1))
        #expect(hold.move(to: CGPoint(x: 20, y: 605), in: viewport) == .changeDay(-1))
    }

    @Test func weekdayColumnsUseThePaddedCanvasWidth() {
        // A 280-point strip starts at x=45, so the second weekday starts at x=85, not at x=60.
        var hold = HoldMoveState()
        hold.begin(at: CGPoint(x: 180, y: 150))
        #expect(hold.move(to: CGPoint(x: 80, y: 150), in: viewport, stripWidth: 280) == .weekday(0))
        #expect(hold.move(to: CGPoint(x: 86, y: 150), in: viewport, stripWidth: 280) == .weekday(1))
        #expect(hold.move(to: CGPoint(x: 22, y: 150), in: viewport, stripWidth: 280) == .changeDay(-1))
        #expect(hold.move(to: CGPoint(x: 348, y: 150), in: viewport, stripWidth: 280) == .changeDay(1))
    }

    @Test func idle_doesNotBlockScroll() {
        let state = HoldMoveState()
        #expect(state.phase == .idle)
        #expect(!state.blocksScroll)
        #expect(state.delta == 0)
    }

    @Test func held_blocksScroll_beforeAnyMovement() {
        var state = HoldMoveState()
        state.begin(at: CGPoint(x: 180, y: 200))
        #expect(state.phase == .held)
        #expect(state.blocksScroll)
        #expect(state.delta == 0)
    }

    @Test func moving_accumulatesDelta() {
        var state = HoldMoveState()
        state.begin(at: CGPoint(x: 180, y: 100))
        _ = state.move(to: CGPoint(x: 180, y: 130), in: viewport)
        #expect(state.phase == .moving)
        #expect(state.delta == 30)
        _ = state.move(to: CGPoint(x: 180, y: 90), in: viewport)
        #expect(state.delta == -10)
        #expect(state.blocksScroll)
    }

    @Test func move_withoutHold_isIgnored() {
        var state = HoldMoveState()
        _ = state.move(to: CGPoint(x: 180, y: 50), in: viewport)
        #expect(state == HoldMoveState())
    }

    @Test func fingerAndGridMovementAreCountedExactlyOnce() {
        var hold = HoldMoveState()
        hold.begin(at: CGPoint(x: 180, y: 400), gridOffset: 500)
        #expect(hold.translation(gridOffset: 520) == 0)
        _ = hold.move(to: CGPoint(x: 180, y: 600), in: viewport)
        #expect(hold.translation(gridOffset: 500) == 200)
        // Moving the finger 200 pt and scrolling 312 pt takes 15:00 to 23:00 at 64 pt per hour.
        let eightHours: CGFloat = 8 * 64
        #expect(hold.translation(gridOffset: 812) == eightHours)
        _ = hold.move(to: CGPoint(x: 180, y: 600), in: viewport)
        #expect(hold.translation(gridOffset: 812) == eightHours)
        _ = hold.move(to: CGPoint(x: 180, y: 300), in: viewport)
        #expect(hold.translation(gridOffset: 280) == -320)
        hold.end()
        #expect(hold.translation(gridOffset: 812) == 0)
    }

    @Test func ended_orCancelled_returnsToIdle() {
        var ended = HoldMoveState()
        ended.begin(at: CGPoint(x: 180, y: 10))
        _ = ended.move(to: CGPoint(x: 180, y: 40), in: viewport)
        ended.end()
        #expect(ended == HoldMoveState())
        #expect(!ended.blocksScroll)

        var cancelled = HoldMoveState()
        cancelled.begin(at: CGPoint(x: 180, y: 10))
        cancelled.end()
        #expect(cancelled == HoldMoveState())
    }
}
