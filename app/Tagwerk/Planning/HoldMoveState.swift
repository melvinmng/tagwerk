import CoreGraphics

/// State of the hold-and-drag gesture on a grid entry (plan-tomorrow, SR1, design §13.15 G1): until the hold is
/// recognised the grid scrolls freely; from the moment it is held, scrolling is blocked, even before the finger
/// moves. During edge scrolling the grid moves under the stationary finger.
struct HoldMoveState: Equatable {
    static let dayStripHeight: CGFloat = 52
    private static let dayEdgeWidth: CGFloat = 36

    enum Edge: Equatable {
        case none
        case weekday(Int)
        case changeDay(Int)
        case scroll(Int)

        var dayDirection: Int {
            if case .changeDay(let direction) = self { return direction }
            return 0
        }

        var scrollDirection: Int {
            if case .scroll(let direction) = self { return direction }
            return 0
        }
    }

    /// Only one edge can own the gesture. The strip takes priority over the side edges,
    /// and resting in a corner must never page and scroll at the same time.
    static func edge(at point: CGPoint, in viewport: CGRect) -> Edge {
        guard !viewport.isEmpty else { return .none }
        let stripBottom = viewport.minY + dayStripHeight
        if point.y <= stripBottom {
            let column = Int((point.x - viewport.minX) * 7 / viewport.width)
            return .weekday(min(6, max(0, column)))
        }
        if point.x < viewport.minX + dayEdgeWidth { return .changeDay(-1) }
        if point.x > viewport.maxX - dayEdgeWidth { return .changeDay(1) }
        let direction = TaskGripDrag.edgeScrollDirection(atY: point.y, upperLimit: stripBottom, lowerLimit: viewport.maxY)
        return direction == 0 ? .none : .scroll(direction)
    }

    enum Phase: Equatable {
        case idle, held, moving
    }

    private(set) var phase: Phase = .idle
    /// Vertical movement since the hold began, in points.
    private(set) var delta: CGFloat = 0
    private var startY: CGFloat = 0
    private var initialGridOffset: CGFloat = 0

    var blocksScroll: Bool { phase != .idle }

    /// The hold was recognised with the finger at `y` (any fixed coordinate space).
    mutating func begin(atY y: CGFloat, gridOffset: CGFloat = 0) {
        phase = .held
        startY = y
        initialGridOffset = gridOffset
        delta = 0
    }

    /// Use the same translation for the live preview, snap line and final drop.
    func translation(gridOffset: CGFloat) -> CGFloat {
        guard phase == .moving else { return 0 }
        return delta + gridOffset - initialGridOffset
    }

    /// The held finger moved to `y`; ignored without a hold.
    mutating func move(toY y: CGFloat) {
        guard phase != .idle else { return }
        phase = .moving
        delta = y - startY
    }

    /// Released or cancelled: back to idle, scrolling is free again.
    mutating func end() {
        self = HoldMoveState()
    }
}
