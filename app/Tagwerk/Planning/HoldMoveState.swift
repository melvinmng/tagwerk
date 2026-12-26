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
        /// A sideways drag is passing through a scroll band on the way to another day.
        case crossing(Int, x: CGFloat)

        var scrollDirection: Int {
            if case .scroll(let direction) = self { return direction }
            return 0
        }
    }

    /// Only one edge can own the gesture. The strip takes priority over the side edges,
    /// and resting in a corner must never page and scroll at the same time.
    static func edge(at point: CGPoint, in viewport: CGRect, stripWidth: CGFloat? = nil) -> Edge {
        guard !viewport.isEmpty else { return .none }
        let stripBottom = viewport.minY + dayStripHeight
        if point.y <= stripBottom {
            let width = stripWidth ?? viewport.width
            guard width > 0 else { return .none }
            let x = point.x - viewport.midX + width / 2
            // The outside margins beside the strip still belong to previous/next day.
            if x < 0 { return .changeDay(-1) }
            if x > width { return .changeDay(1) }
            return .weekday(min(6, Int(x * 7 / width)))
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
    private var start: CGPoint = .zero
    private var travel = CGRect.null
    private var headingSample: CGPoint = .zero
    private var movingSideways = false
    private var initialGridOffset: CGFloat = 0

    var blocksScroll: Bool { phase != .idle }

    mutating func begin(at point: CGPoint, gridOffset: CGFloat = 0) {
        phase = .held
        start = point
        headingSample = point
        movingSideways = false
        travel = CGRect(origin: point, size: .zero)
        initialGridOffset = gridOffset
        delta = 0
    }

    /// Use the same translation for the live preview, snap line and final drop.
    func translation(gridOffset: CGFloat) -> CGFloat {
        guard phase == .moving else { return 0 }
        return delta + gridOffset - initialGridOffset
    }

    /// The weekday strip appears under a finger that picked up the first visible entry.
    /// Only activate an edge after travelling towards it. Track the extremes so that the
    /// user can also leave an edge and deliberately return to it in the same gesture.
    mutating func move(to point: CGPoint, in viewport: CGRect, stripWidth: CGFloat? = nil) -> Edge {
        guard phase != .idle else { return .none }
        phase = .moving
        delta = point.y - start.y
        travel = travel.union(CGRect(origin: point, size: .zero))
        let edge = Self.edge(at: point, in: viewport, stripWidth: stripWidth)
        let distance = TaskGripDrag.startDistance
        // Use the recent direction so turning up or down after a day change works
        // immediately. Ignore small movements of a resting finger.
        let dx = abs(point.x - headingSample.x)
        let dy = abs(point.y - headingSample.y)
        if max(dx, dy) >= distance {
            movingSideways = dx > dy
            headingSample = point
        }
        switch edge {
        case .weekday:
            let alongStrip = delta <= 0 && abs(point.x - start.x) >= distance
            return alongStrip || travel.maxY - point.y >= distance ? edge : .none
        case .scroll(let direction):
            let approach = direction < 0 ? travel.maxY - point.y : point.y - travel.minY
            guard approach >= distance else { return .none }
            return movingSideways ? .crossing(direction, x: headingSample.x) : edge
        case .changeDay(let direction):
            let approach = direction < 0 ? travel.maxX - point.x : point.x - travel.minX
            return approach >= distance ? edge : .none
        case .none, .crossing:
            return .none
        }
    }

    /// Released or cancelled: back to idle, scrolling is free again.
    mutating func end() {
        self = HoldMoveState()
    }
}
