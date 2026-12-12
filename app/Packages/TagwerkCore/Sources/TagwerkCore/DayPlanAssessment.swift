import Foundation

// The soft findings about a plan (design §5.10): stretches of demanding work over the focus length and the share of tasks
// without a rating. The planner and the shared validator both use this, so a plan from either shows the same warnings.

/// A new block with its task, as the warnings see it.
struct AssessedBlock: Sendable, Hashable {
    var taskKey: String
    var range: Range<Int>
    var load: CognitiveLoad?
}

enum DayPlanAssessment {
    /// - Parameters:
    ///   - newBlocks: the blocks the plan adds.
    ///   - fixedBlocks: the existing blocks of the day with their load.
    ///   - breakers: events and the lunch break.
    ///   - unrated, total: the candidates without a rating and all candidates.
    ///   - cause: why a long stretch stands, when the caller knows (the planner does, a plan from elsewhere does not).
    static func warnings(newBlocks: [AssessedBlock], fixedBlocks: [StrainBlock], breakers: [Range<Int>],
                         rules: DayPlannerRules, unrated: Int, total: Int, cause: StrainCause?) -> [DayPlanWarning] {
        var result: [DayPlanWarning] = []
        // With variety off nothing is said about stretches (design §5.10); a stretch without a new block is the person's own.
        if rules.variety != .off {
            let all = fixedBlocks + newBlocks.map { StrainBlock(range: $0.range, load: $0.load) }
            let stretches = strainStretches(blocks: all, breakers: breakers, focusMinutes: rules.focusMinutes,
                                            recoveryMinutes: rules.recoveryMinutes)
            for stretch in stretches where stretch.excessQuarterHours > 0 {
                let members = newBlocks
                    .filter { block in stretch.blocks.contains { $0.range == block.range } }
                    .sorted { $0.range.lowerBound < $1.range.lowerBound }
                guard !members.isEmpty else { continue }
                let loadMinutes = (stretch.loadHalfMinutes + 1) / 2
                if stretch.blocks.count >= 2 {
                    result.append(.strainStretch(taskKeys: members.map(\.taskKey), startMinute: stretch.start,
                                                 endMinute: stretch.end, loadMinutes: loadMinutes,
                                                 focusMinutes: rules.focusMinutes, cause: cause))
                } else {
                    result.append(.longBlock(taskKey: members[0].taskKey, loadMinutes: loadMinutes,
                                             focusMinutes: rules.focusMinutes))
                }
            }
        }
        if total > 0, 2 * unrated >= total { result.append(.unratedShare(unrated: unrated, total: total)) }
        return result
    }
}
