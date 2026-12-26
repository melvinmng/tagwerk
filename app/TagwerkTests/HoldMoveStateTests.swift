import CoreGraphics
import Testing
@testable import Tagwerk

/// Hold and drag of a grid entry (plan-tomorrow, SR1): scrolling stays free until the hold is recognised.
struct HoldMoveStateTests {
    @Test func dayStripSidesAndVerticalEdgesNeverCompete() {
        let viewport = CGRect(x: 10, y: 120, width: 350, height: 500)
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
        #expect(edge(180, 610).dayDirection == 0)
        #expect(HoldMoveState.edge(at: .zero, in: .zero) == .none)
    }

    @Test func idle_doesNotBlockScroll() {
        let state = HoldMoveState()
        #expect(state.phase == .idle)
        #expect(!state.blocksScroll)
        #expect(state.delta == 0)
    }

    @Test func held_blocksScroll_beforeAnyMovement() {
        var state = HoldMoveState()
        state.begin(atY: 200)
        #expect(state.phase == .held)
        #expect(state.blocksScroll)
        #expect(state.delta == 0)
    }

    @Test func moving_accumulatesDelta() {
        var state = HoldMoveState()
        state.begin(atY: 100)
        state.move(toY: 130)
        #expect(state.phase == .moving)
        #expect(state.delta == 30)
        state.move(toY: 90)
        #expect(state.delta == -10)
        #expect(state.blocksScroll)
    }

    @Test func move_withoutHold_isIgnored() {
        var state = HoldMoveState()
        state.move(toY: 50)
        #expect(state == HoldMoveState())
    }

    @Test func fingerAndGridMovementAreCountedExactlyOnce() {
        var hold = HoldMoveState()
        hold.begin(atY: 400, gridOffset: 500)
        #expect(hold.translation(gridOffset: 520) == 0)
        hold.move(toY: 600)
        #expect(hold.translation(gridOffset: 500) == 200)
        // Moving the finger 200 pt and scrolling 312 pt takes 15:00 to 23:00 at 64 pt per hour.
        #expect(hold.translation(gridOffset: 812) == 8 * 64)
        hold.move(toY: 600)
        #expect(hold.translation(gridOffset: 812) == 8 * 64)
        hold.move(toY: 300)
        #expect(hold.translation(gridOffset: 280) == -320)
        hold.end()
        #expect(hold.translation(gridOffset: 812) == 0)
    }

    @Test func ended_orCancelled_returnsToIdle() {
        var ended = HoldMoveState()
        ended.begin(atY: 10)
        ended.move(toY: 40)
        ended.end()
        #expect(ended == HoldMoveState())
        #expect(!ended.blocksScroll)

        var cancelled = HoldMoveState()
        cancelled.begin(atY: 10)
        cancelled.end()
        #expect(cancelled == HoldMoveState())
    }
}
