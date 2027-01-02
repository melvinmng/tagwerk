import Foundation

// The decoder of the rule-based day planner (design §5.7): it turns one order of the candidates into a plan by putting each
// task into the first gap that fits (variant "direct") or into the start that adds the fewest overrun quarter hours
// (variant "spread"). Everything counts elapsed minutes since the start of the day. Nothing here reads a clock, a random
// source or the collation of a language, and no step depends on the iteration order of a dictionary.

/// A free stretch of the day in elapsed minutes. Unlike `Range` it may be empty.
struct DayGap: Sendable, Hashable {
    var start: Int
    var end: Int
    var length: Int { end - start }
}

enum DecodeVariant: Sendable {
    /// The earliest start that fits.
    case direct
    /// For a task with load the start that raises the overrun the least (the earlier one on a tie); the earliest otherwise.
    case spread
}

/// One placement of the decoder, kept to explain it.
struct DecodeStep: Sendable, Hashable {
    /// Rank index of the candidate.
    var candidate: Int
    var start: Int
    /// Start of the gap the block went into, as it was when the block was placed.
    var gapStart: Int
    /// Gaps of at least the minimum block length lay before the block, and every one of them was shorter than the block.
    var earlierGapsAllShorter: Bool
}

/// The result of one decoding.
struct DecodedPlan: Sendable {
    /// Start per rank index; -1 when the candidate is not placed.
    var starts: [Int]
    /// Started overrun quarter hours over all stretches, existing blocks included.
    var excessQuarterHours: Int
    var inversions: Int
    /// The free gaps that are left after the last placement.
    var remainingGaps: [DayGap]
    var steps: [DecodeStep]
}

struct DayPlanSolver: Sendable {
    /// In rank order.
    let candidates: [DayPlanCandidate]
    /// The free gaps of the day, rounded up to the grid and at least the minimum block long.
    let initialGaps: [DayGap]
    /// Existing blocks with their load, in time order.
    let fixedSlots: [StrainSlot]
    /// Events and the lunch break.
    let breakers: StrainBreakers
    let breakerRanges: [Range<Int>]
    let separation: Int
    let focusMinutes: Int
    let recoveryMinutes: Int
    let varietyWeight: Int

    init(request: DayPlanRequest) {
        let input = request.input
        candidates = DayPlannerRank.candidates(input: input, loads: request.loads.taskLoads)
        focusMinutes = request.rules.focusMinutes
        recoveryMinutes = request.rules.recoveryMinutes
        separation = recoveryMinutes > 0 ? recoveryMinutes : DayPlannerConstants.defaultSeparationMinutes
        varietyWeight = request.rules.variety.weight
        if input.scope == .day, let day = input.days.first, day.day >= input.today {
            let from = day.day == input.today ? input.nowMinutes : nil
            let minimum = min(DayPlannerConstants.minimumBlockMinutes, candidates.map(\.minutes).min() ?? .max)
            initialGaps = freeGaps(day, fromMinutes: from).compactMap { range in
                let start = DayPlanSolver.roundedUp(range.lowerBound)
                return range.upperBound - start >= minimum
                    ? DayGap(start: start, end: range.upperBound) : nil
            }
            fixedSlots = day.blocks.map { range in
                let load = request.loads.fixedBlocks.first { $0.range == range }?.load
                return StrainSlot(start: range.lowerBound, end: range.upperBound, weight: StrainSlot.weight(of: load))
            }.sorted(by: StrainSlot.isBefore)
            let ranges = day.eventBusy + (day.elapsedLunch.map { [$0] } ?? [])
            breakerRanges = ranges
            breakers = StrainBreakers(ranges)
        } else {
            initialGaps = []
            fixedSlots = []
            breakerRanges = []
            breakers = StrainBreakers([])
        }
    }

    /// The next grid point at or after `minutes`.
    static func roundedUp(_ minutes: Int) -> Int {
        let grid = DayPlannerConstants.gridMinutes
        return (minutes + grid - 1) / grid * grid
    }

    /// True when `lhs` is the better plan: the overflow in rank order decides first (placing a higher-ranked task beats any
    /// number of lower-ranked ones), then the cost, then the start times in rank order (design §5.6). The three steps
    /// are a total order on plans, so no two different plans tie.
    func isBetter(_ lhs: DecodedPlan, than rhs: DecodedPlan) -> Bool {
        for index in lhs.starts.indices {
            let left = lhs.starts[index] < 0, right = rhs.starts[index] < 0
            if left != right { return !left }
        }
        let leftCost = cost(lhs), rightCost = cost(rhs)
        if leftCost != rightCost { return leftCost < rightCost }
        for index in lhs.starts.indices {
            let left = lhs.starts[index] < 0 ? Int.max : lhs.starts[index]
            let right = rhs.starts[index] < 0 ? Int.max : rhs.starts[index]
            if left != right { return left < right }
        }
        return false
    }

    func cost(_ plan: DecodedPlan) -> Int { varietyWeight * plan.excessQuarterHours + plan.inversions }

    /// Places the candidates in the given order (rank indices). A candidate that fits nowhere stays unplaced. The steps are
    /// only recorded on request, because the search decodes tens of thousands of orders and needs the steps of one.
    func decode(order: [Int], variant: DecodeVariant, recordSteps: Bool = false) -> DecodedPlan {
        var gaps = initialGaps
        var slots = fixedSlots
        var scratch: [StrainSlot] = []
        var starts = [Int](repeating: -1, count: candidates.count)
        var steps: [DecodeStep] = []
        let minimum = DayPlannerConstants.minimumBlockMinutes

        for index in order {
            let candidate = candidates[index]
            if candidate.limitIsUnreachable { continue }
            let length = candidate.minutes
            let weight = StrainSlot.weight(of: candidate.load)
            let weighs = variant == .spread && weight > 0
            var baseExcess: Int?
            var chosenStart = -1
            var chosenGap = -1
            var chosenDelta = Int.max

            search: for gapIndex in gaps.indices {
                let gap = gaps[gapIndex]
                // The second start of a gap: right after the pause that the preceding block still lacks.
                var second: Int?
                if variant == .spread && recoveryMinutes > 0 {
                    var latestEnd = Int.min
                    for slot in slots where slot.end <= gap.start && gap.start - slot.end < recoveryMinutes {
                        latestEnd = max(latestEnd, slot.end)
                    }
                    if latestEnd != Int.min { second = DayPlanSolver.roundedUp(latestEnd + recoveryMinutes) }
                }
                for attempt in 0..<(second == nil ? 1 : 2) {
                    let start = attempt == 0 ? gap.start : (second ?? gap.start)
                    guard start >= gap.start, start + length <= gap.end else { continue }
                    if let limit = candidate.limit, start + length > limit { continue }
                    if !weighs {
                        chosenStart = start
                        chosenGap = gapIndex
                        break search
                    }
                    if baseExcess == nil {
                        baseExcess = strainExcess(of: slots, breakers: breakers, separation: separation,
                                                  focusMinutes: focusMinutes)
                    }
                    scratch.removeAll(keepingCapacity: true)
                    scratch.append(contentsOf: slots)
                    let slot = StrainSlot(start: start, end: start + length, weight: weight)
                    scratch.insert(slot, at: DayPlanSolver.insertionIndex(of: slot, in: scratch))
                    let delta = strainExcess(of: scratch, breakers: breakers, separation: separation,
                                             focusMinutes: focusMinutes) - (baseExcess ?? 0)
                    if delta < chosenDelta {
                        chosenDelta = delta
                        chosenStart = start
                        chosenGap = gapIndex
                    }
                }
            }
            guard chosenGap >= 0 else { continue }

            let gap = gaps[chosenGap]
            if recordSteps {
                let earlier = gaps[..<chosenGap].filter { $0.length >= minimum }
                steps.append(DecodeStep(candidate: index, start: chosenStart, gapStart: gap.start,
                                        earlierGapsAllShorter: !earlier.isEmpty && earlier.allSatisfy { $0.length < length }))
            }
            starts[index] = chosenStart
            let placed = StrainSlot(start: chosenStart, end: chosenStart + length, weight: weight)
            slots.insert(placed, at: DayPlanSolver.insertionIndex(of: placed, in: slots))
            var replacement: [DayGap] = []
            if chosenStart > gap.start { replacement.append(DayGap(start: gap.start, end: chosenStart)) }
            let tail = DayPlanSolver.roundedUp(chosenStart + length)
            if tail < gap.end { replacement.append(DayGap(start: tail, end: gap.end)) }
            gaps.replaceSubrange(chosenGap...chosenGap, with: replacement)
        }

        let chronological = starts.indices.filter { starts[$0] >= 0 }.sorted { starts[$0] < starts[$1] }
        var inversions = 0
        for first in chronological.indices {
            for later in chronological.indices where later > first && chronological[first] > chronological[later] {
                inversions += 1
            }
        }
        return DecodedPlan(
            starts: starts,
            excessQuarterHours: strainExcess(of: slots, breakers: breakers, separation: separation, focusMinutes: focusMinutes),
            inversions: inversions, remainingGaps: gaps, steps: steps)
    }

    /// The index at which `slot` keeps `slots` sorted.
    static func insertionIndex(of slot: StrainSlot, in slots: [StrainSlot]) -> Int {
        var low = 0, high = slots.count
        while low < high {
            let middle = (low + high) / 2
            if StrainSlot.isBefore(slots[middle], slot) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

// MARK: - Search

/// What the search found.
struct DaySearchResult: Sendable {
    var plan: DecodedPlan
    /// The order of the candidates (rank indices) that produced the plan.
    var order: [Int]
    var variant: DecodeVariant
    /// The smallest overrun among all tried plans that leave the same candidates unplaced. `nil` when the search did not try
    /// every order, or when the variety setting is off.
    var smallestExcessWithSameOverflow: Int?
}

extension DayPlanSolver {
    /// Up to `exhaustiveLimit` candidates every order is decoded in both variants (only the direct one when variety is off);
    /// from one more on, an improvement search starts at the rank order (design §5.7). Both are deterministic: orders are
    /// visited in lexicographic order of their rank indices, moves by position, and the comparison of plans is a total order.
    func search(exhaustiveLimit: Int, maximumPasses: Int? = nil) -> DaySearchResult {
        let variants: [DecodeVariant] = varietyWeight > 0 ? [.direct, .spread] : [.direct]
        if candidates.count <= exhaustiveLimit { return exhaustiveSearch(variants: variants) }
        return improvementSearch(variants: variants, maximumPasses: maximumPasses)
    }

    private static func overflowKey(_ plan: DecodedPlan) -> [UInt8] {
        plan.starts.map { $0 < 0 ? UInt8(1) : UInt8(0) }
    }

    private func exhaustiveSearch(variants: [DecodeVariant]) -> DaySearchResult {
        var order = Array(candidates.indices)
        var best: DaySearchResult?
        var smallest: [[UInt8]: Int] = [:]
        repeat {
            for variant in variants {
                let plan = decode(order: order, variant: variant)
                if varietyWeight > 0 {
                    let key = DayPlanSolver.overflowKey(plan)
                    smallest[key] = min(smallest[key] ?? .max, plan.excessQuarterHours)
                }
                if let current = best {
                    if isBetter(plan, than: current.plan) {
                        best = DaySearchResult(plan: plan, order: order, variant: variant, smallestExcessWithSameOverflow: nil)
                    }
                } else {
                    best = DaySearchResult(plan: plan, order: order, variant: variant, smallestExcessWithSameOverflow: nil)
                }
            }
        } while DayPlanSolver.advance(&order)
        guard var result = best else {
            return DaySearchResult(plan: decode(order: [], variant: .direct), order: [], variant: .direct,
                                   smallestExcessWithSameOverflow: nil)
        }
        if varietyWeight > 0 { result.smallestExcessWithSameOverflow = smallest[DayPlanSolver.overflowKey(result.plan)] }
        return result
    }

    private func improvementSearch(variants: [DecodeVariant], maximumPasses: Int?) -> DaySearchResult {
        let count = candidates.count
        let passes = min(count, maximumPasses ?? count)
        var best: DaySearchResult?
        for variant in variants {
            var order = Array(candidates.indices)
            var current = decode(order: order, variant: variant)
            for _ in 0..<passes {
                var improvedOrder: [Int]?
                var improvedPlan: DecodedPlan?
                for from in 0..<count {
                    for to in 0..<count where from != to {
                        var moved = order
                        let element = moved.remove(at: from)
                        moved.insert(element, at: to)
                        let plan = decode(order: moved, variant: variant)
                        guard isBetter(plan, than: current) else { continue }
                        if let known = improvedPlan, !isBetter(plan, than: known) { continue }
                        improvedOrder = moved
                        improvedPlan = plan
                    }
                }
                guard let nextOrder = improvedOrder, let nextPlan = improvedPlan else { break }
                order = nextOrder
                current = nextPlan
            }
            if let known = best {
                if isBetter(current, than: known.plan) {
                    best = DaySearchResult(plan: current, order: order, variant: variant, smallestExcessWithSameOverflow: nil)
                }
            } else {
                best = DaySearchResult(plan: current, order: order, variant: variant, smallestExcessWithSameOverflow: nil)
            }
        }
        return best ?? DaySearchResult(plan: decode(order: [], variant: .direct), order: [], variant: .direct,
                                       smallestExcessWithSameOverflow: nil)
    }

    /// Moves `order` to the next permutation in lexicographic order; false after the last one.
    static func advance(_ order: inout [Int]) -> Bool {
        var pivot = order.count - 2
        while pivot >= 0, order[pivot] >= order[pivot + 1] { pivot -= 1 }
        guard pivot >= 0 else { return false }
        var swap = order.count - 1
        while order[swap] <= order[pivot] { swap -= 1 }
        order.swapAt(pivot, swap)
        order[(pivot + 1)...].reverse()
        return true
    }
}
