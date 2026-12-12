import Foundation

// Strain stretches of the rule-based day planner (design §5.5): which blocks follow each other without relief and how far
// the demanding work in such a row exceeds the focus length. Pure functions on minutes, no clock, no formatting.

/// A block as the strain rule sees it: its time (elapsed minutes since the start of the day) and the load of its task.
public struct StrainBlock: Sendable, Hashable {
    public var range: Range<Int>
    /// `nil` = not rated.
    public var load: CognitiveLoad?

    public init(range: Range<Int>, load: CognitiveLoad?) {
        self.range = range
        self.load = load
    }
}

/// A row of blocks without relief between them.
public struct StrainStretch: Sendable, Hashable {
    /// In time order. Low-load blocks never belong to a stretch.
    public var blocks: [StrainBlock]
    /// Sum of minutes times weight, counted in half minutes: high 2, medium 1, unrated 0.
    public var loadHalfMinutes: Int
    /// Started quarter hours above the focus length.
    public var excessQuarterHours: Int

    /// The weighted load in minutes: a medium block counts half.
    public var loadMinutes: Double { Double(loadHalfMinutes) / 2 }
    public var start: Int { blocks.first?.range.lowerBound ?? 0 }
    public var end: Int { blocks.map(\.range.upperBound).max() ?? 0 }
}

/// What a plan costs (design §5.6). `total` is what two plans of the same overflow are compared by.
public struct PlanCost: Sendable, Hashable {
    /// Started quarter hours above the focus length, summed over all stretches.
    public var excessQuarterHours: Int
    /// Pairs of placed tasks where the lower-ranked one starts first.
    public var inversions: Int
    /// Weight of the variety setting times the excess, plus the inversions.
    public var total: Int

    public init(excessQuarterHours: Int, inversions: Int, variety: Variety) {
        self.excessQuarterHours = excessQuarterHours
        self.inversions = inversions
        self.total = variety.weight * excessQuarterHours + inversions
    }
}

/// Splits `blocks` into stretches. A stretch ends at a low-load block, at an event or the lunch break (`breakers`) between
/// two blocks, and at free time of at least `recoveryMinutes` (15 minutes when recovery is off) between them. Unrated blocks
/// neither end a stretch nor add load. Blocks may arrive in any order.
public func strainStretches(blocks: [StrainBlock], breakers: [Range<Int>], focusMinutes: Int,
                            recoveryMinutes: Int) -> [StrainStretch] {
    let slots = blocks.map { StrainSlot($0) }.sorted(by: StrainSlot.isBefore)
    let separation = recoveryMinutes > 0 ? recoveryMinutes : DayPlannerConstants.defaultSeparationMinutes
    let index = StrainBreakers(breakers)
    var result: [StrainStretch] = []
    scanStrain(slots, breakers: index, separation: separation) { indices, loadHalfMinutes in
        result.append(StrainStretch(
            blocks: indices.map { slots[$0].block }, loadHalfMinutes: loadHalfMinutes,
            excessQuarterHours: strainExcess(loadHalfMinutes: loadHalfMinutes, focusMinutes: focusMinutes)))
    }
    return result
}

// MARK: - Shared core

/// Started quarter hours above the focus length for a load given in half minutes.
func strainExcess(loadHalfMinutes: Int, focusMinutes: Int) -> Int {
    let over = loadHalfMinutes - 2 * focusMinutes
    return over > 0 ? (over + 29) / 30 : 0
}

/// A block in the hot loop of the planner: weight 2 = high, 1 = medium, 0 = unrated, -1 = low (relief).
struct StrainSlot: Sendable {
    var start: Int
    var end: Int
    var weight: Int

    init(start: Int, end: Int, weight: Int) {
        self.start = start
        self.end = end
        self.weight = weight
    }

    init(_ block: StrainBlock) {
        self.init(start: block.range.lowerBound, end: block.range.upperBound, weight: StrainSlot.weight(of: block.load))
    }

    static func weight(of load: CognitiveLoad?) -> Int {
        switch load {
        case .high: 2
        case .medium: 1
        case .low: -1
        case nil: 0
        }
    }

    var block: StrainBlock {
        let load: CognitiveLoad? = switch weight {
        case 2: .high
        case 1: .medium
        case -1: .low
        default: nil
        }
        return StrainBlock(range: start..<end, load: load)
    }

    /// A total order, so that the input order never matters.
    static func isBefore(_ lhs: StrainSlot, _ rhs: StrainSlot) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.end != rhs.end { return lhs.end < rhs.end }
        return lhs.weight < rhs.weight
    }
}

/// Events and the lunch break, indexed to answer "does one of them lie between two blocks?" in logarithmic time.
struct StrainBreakers: Sendable {
    private var starts: [Int] = []
    private var prefixMaximumEnds: [Int] = []

    init(_ ranges: [Range<Int>]) {
        let sorted = ranges.sorted { $0.lowerBound != $1.lowerBound ? $0.lowerBound < $1.lowerBound : $0.upperBound < $1.upperBound }
        var maximum = Int.min
        for range in sorted {
            starts.append(range.lowerBound)
            maximum = max(maximum, range.upperBound)
            prefixMaximumEnds.append(maximum)
        }
    }

    /// True when a breaker starts before `start` and ends after `previousEnd`.
    func separates(after previousEnd: Int, before start: Int) -> Bool {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] < start { low = middle + 1 } else { high = middle }
        }
        return low > 0 && prefixMaximumEnds[low - 1] > previousEnd
    }
}

/// Walks the time-ordered `slots` and reports each stretch as the range of its slot indices and its load in half minutes.
@inline(__always)
func scanStrain(_ slots: [StrainSlot], breakers: StrainBreakers, separation: Int,
                _ visit: (Range<Int>, Int) -> Void) {
    var first = -1
    var load = 0
    var previousEnd = 0
    var hasPrevious = false
    for index in slots.indices {
        let slot = slots[index]
        if slot.weight < 0 {
            if first >= 0 { visit(first..<index, load) }
            first = -1
            load = 0
            previousEnd = slot.end
            hasPrevious = true
            continue
        }
        if first >= 0, hasPrevious,
           slot.start - previousEnd >= separation || breakers.separates(after: previousEnd, before: slot.start) {
            visit(first..<index, load)
            first = -1
            load = 0
        }
        if first < 0 { first = index }
        load += (slot.end - slot.start) * slot.weight
        previousEnd = slot.end
        hasPrevious = true
    }
    if first >= 0 { visit(first..<slots.count, load) }
}

/// Total started quarter hours above the focus length over all stretches of `slots` (sorted by start).
func strainExcess(of slots: [StrainSlot], breakers: StrainBreakers, separation: Int, focusMinutes: Int) -> Int {
    var total = 0
    scanStrain(slots, breakers: breakers, separation: separation) { _, loadHalfMinutes in
        total += strainExcess(loadHalfMinutes: loadHalfMinutes, focusMinutes: focusMinutes)
    }
    return total
}
