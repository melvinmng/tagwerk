import CoreGraphics
import Foundation

/// Rules of dragging a task from the "Ohne Uhrzeit" panel into the grid, kept apart from the view so they can be tested.
/// The drag state itself lives in a `@GestureState` of the screen: the system resets it when the gesture ends or is
/// cancelled (for example when a context menu opens), so no lock can outlive the finger.
enum TaskGripDrag {
    /// Distance in points before a touch on the grip counts as a drag (the list behind it keeps scrolling below it).
    static let startDistance: CGFloat = 8
    /// Distance from the top or bottom edge of the visible grid at which the grid scrolls on its own.
    static let edgeMargin: CGFloat = 60

    /// Whether a touch moved far enough to be a drag.
    static func hasStarted(translation: CGSize) -> Bool {
        hypot(translation.width, translation.height) >= startDistance
    }

    /// -1 scrolls the grid up, 1 down, 0 not at all. `lowerLimit` is the top of the panel, `upperLimit` the top of the
    /// visible grid.
    static func edgeScrollDirection(atY y: CGFloat, upperLimit: CGFloat, lowerLimit: CGFloat) -> Int {
        if y > lowerLimit - edgeMargin { return 1 }
        if y < upperLimit + edgeMargin { return -1 }
        return 0
    }

    /// Points per second the grid scrolls while a dragged task rests at its edge (6 pt every 16 ms).
    static let edgeScrollSpeed: CGFloat = 375
    /// The nominal step of one 16 ms tick, `edgeScrollSpeed` over that time.
    static let edgeScrollStep: CGFloat = 6
    /// Longest time one step may cover: after a stall (a loaded device) the grid does not leap, it catches up in a few steps.
    static let longestStepDuration: TimeInterval = 0.1

    /// How far the grid scrolls in `elapsed` seconds since the last step. The speed does not depend on how often the ticks arrive,
    /// so a slow device scrolls as fast as a fast one.
    static func edgeScrollDistance(elapsed: TimeInterval) -> CGFloat {
        CGFloat(min(max(elapsed, 0), longestStepDuration)) * edgeScrollSpeed
    }

    /// The vertical scroll range of the grid in the coordinates of `ScrollPosition.scrollTo(y:)`, where 0 is the top of the content.
    /// The content offset of the scroll geometry is another coordinate: it starts at minus the top inset (the bar above the grid),
    /// so the two differ by that inset. Mixing them up made every step of the edge scrolling jump up by the inset, to the top of
    /// the page. Here `y` is already in the coordinates of `scrollTo(y:)`.
    struct EdgeScrollExtent: Equatable {
        /// The current position: the distance of the top of the visible grid from the top of the content.
        var y: CGFloat = 0
        /// The last position: the end of the content (without the bottom inset, which is no content).
        var maxY: CGFloat = 0

        init(y: CGFloat = 0, maxY: CGFloat = 0) {
            self.y = y
            self.maxY = maxY
        }

        /// From the values of the scroll geometry: its content offset (which includes the top inset), the top inset, the height of the
        /// content and the height of the visible container (which excludes the insets).
        init(contentOffsetY: CGFloat, topInset: CGFloat, contentHeight: CGFloat, containerHeight: CGFloat) {
            self.init(y: contentOffsetY + topInset, maxY: max(0, contentHeight - containerHeight))
        }

        /// The position for the next step towards `direction` (-1 up, 1 down), never beyond the ends; `nil` when there is no step
        /// to take (no direction, or the grid is at that end already).
        func target(direction: Int, step: CGFloat = TaskGripDrag.edgeScrollStep, minimumY: CGFloat = 0) -> CGFloat? {
            if direction > 0, y < maxY { return min(maxY, y + step) }
            if direction < 0, y > minimumY { return max(minimumY, y - step) }
            return nil
        }
    }
}
