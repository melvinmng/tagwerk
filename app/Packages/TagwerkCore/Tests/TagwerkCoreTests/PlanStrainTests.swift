import Foundation
import Testing
@testable import TagwerkCore

struct PlanStrainTests {
    private func block(_ start: Int, _ end: Int, _ load: CognitiveLoad?) -> StrainBlock {
        StrainBlock(range: start..<end, load: load)
    }

    private func stretches(_ blocks: [StrainBlock], breakers: [Range<Int>] = [], focus: Int = 90,
                           recovery: Int = 0) -> [StrainStretch] {
        strainStretches(blocks: blocks, breakers: breakers, focusMinutes: focus, recoveryMinutes: recovery)
    }

    private func excess(_ result: [StrainStretch]) -> Int { result.reduce(0) { $0 + $1.excessQuarterHours } }

    @Test func twoHighInARow_formOneStretchOverTheFocusLength() {
        let result = stretches([block(540, 600, .high), block(600, 660, .high)])
        #expect(result.count == 1)
        #expect(result[0].loadMinutes == 120)
        #expect(result[0].excessQuarterHours == 2)
    }

    @Test func twoHighWithinTheFocusLength_costNothing() {
        let result = stretches([block(540, 585, .high), block(585, 630, .high)])
        #expect(result.count == 1)
        #expect(result[0].loadMinutes == 90)
        #expect(excess(result) == 0)
    }

    @Test func lowLoad_endsAStretch() {
        let result = stretches([block(540, 600, .high), block(600, 630, .low), block(630, 690, .high)])
        #expect(result.count == 2)
        #expect(excess(result) == 0)
    }

    @Test func lowLoad_isNotPartOfAnyStretch() {
        let result = stretches([block(540, 600, .high), block(600, 630, .low)])
        #expect(result.count == 1)
        #expect(result[0].blocks == [block(540, 600, .high)])
    }

    @Test func unrated_doesNotEndAStretchAndAddsNoLoad() {
        let result = stretches([block(540, 600, .high), block(600, 630, nil), block(630, 690, .high)])
        #expect(result.count == 1)
        #expect(result[0].loadMinutes == 120)
        #expect(result[0].excessQuarterHours == 2)
        #expect(result[0].blocks.count == 3)
    }

    @Test func medium_countsHalf() {
        let result = stretches([block(540, 600, .high), block(600, 660, .medium)])
        #expect(result.count == 1)
        #expect(result[0].loadMinutes == 90)
        #expect(excess(result) == 0)
    }

    @Test func freeTime_ofAtLeastTheDefaultSeparation_endsAStretch() {
        let result = stretches([block(540, 600, .high), block(615, 675, .high)])
        #expect(result.count == 2)
        #expect(excess(result) == 0)
    }

    @Test func shortFreeTime_doesNotEndAStretch() {
        let result = stretches([block(540, 600, .high), block(610, 670, .high)])
        #expect(result.count == 1)
        #expect(result[0].excessQuarterHours == 2)
    }

    @Test func recoveryLength_decidesTheThreshold() {
        // 15 minutes free separate the blocks with the default, but not when the recovery length is 20.
        let blocks = [block(540, 600, .high), block(615, 675, .high)]
        #expect(stretches(blocks, recovery: 0).count == 2)
        let long = stretches(blocks, recovery: 20)
        #expect(long.count == 1)
        #expect(long[0].excessQuarterHours == 2)
        #expect(stretches(blocks, recovery: 15).count == 2)
    }

    @Test func event_endsAStretchEvenWhenTheGapIsShort() {
        // The event lies between the blocks, so only 10 minutes of free time remain around it.
        let blocks = [block(540, 600, .high), block(610, 670, .high)]
        let result = stretches(blocks, breakers: [600..<610])
        #expect(result.count == 2)
        #expect(excess(result) == 0)
    }

    @Test func lunch_endsAStretch() {
        let blocks = [block(660, 720, .high), block(780, 840, .high)]
        #expect(stretches(blocks, breakers: [720..<780]).count == 2)
        // The lunch separates even when the recovery length is longer than the break.
        #expect(stretches(blocks, breakers: [720..<780], recovery: 90).count == 2)
        #expect(stretches(blocks, breakers: [], recovery: 90).count == 1)
    }

    @Test func breakerOutsideTheGap_doesNotSeparate() {
        let blocks = [block(540, 600, .high), block(600, 660, .high)]
        #expect(stretches(blocks, breakers: [500..<540, 660..<700]).count == 1)
    }

    @Test func startedQuarterHour_countsFully() {
        // 91 minutes of load: one started quarter hour above 90.
        let result = stretches([block(540, 631, .high)])
        #expect(result[0].loadMinutes == 91)
        #expect(result[0].excessQuarterHours == 1)
    }

    @Test func mediumLoadInHalfMinutes_roundsUpTheExcess() {
        // 45 high + 61 medium = 75.5 minutes of load: no excess. 120 medium = 60: none either.
        let result = stretches([block(540, 585, .high), block(585, 646, .medium)])
        #expect(result[0].loadMinutes == 75.5)
        #expect(result[0].excessQuarterHours == 0)
        let heavy = stretches([block(540, 600, .high), block(600, 660, .high), block(660, 661, .medium)])
        #expect(heavy[0].loadMinutes == 120.5)
        #expect(heavy[0].excessQuarterHours == 3)
    }

    @Test func inputOrder_doesNotMatter() {
        let blocks = [block(600, 660, .high), block(540, 600, .high), block(660, 690, .low)]
        #expect(stretches(blocks) == stretches(Array(blocks.reversed())))
        #expect(stretches(blocks).first?.blocks.first?.range == 540..<600)
    }

    @Test func noBlocks_giveNoStretches() {
        #expect(stretches([]).isEmpty)
    }

    @Test func cost_combinesExcessAndInversionsWithTheVarietyWeight() {
        let cost = PlanCost(excessQuarterHours: 2, inversions: 1, variety: .light)
        #expect(cost.total == 5)
        #expect(PlanCost(excessQuarterHours: 2, inversions: 1, variety: .strong).total == 13)
        // With variety off only the inversions count.
        #expect(PlanCost(excessQuarterHours: 2, inversions: 1, variety: .off).total == 1)
        #expect(cost.excessQuarterHours == 2)
        #expect(cost.inversions == 1)
    }
}
