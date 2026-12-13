import Foundation

// Alternatives of the event probe (design section 8): start times worth checking, taken from the free stretches of the days
// without the draft, and the choice of the best two once each candidate has been run through the same pipeline as the draft.
// Free stretches come from `freeGaps`, deadlines and displacement from `probeImpact`; nothing here rules on them itself.
// Pure functions, no I/O.

// MARK: - Candidates

/// The stretch a draft needs: the trip there, the event and the trip back. All in minutes.
private struct Stretch {
    var before: Int
    var minutes: Int
    var after: Int

    var total: Int { before + minutes + after }
}

private let startGridMinutes = 15

/// A day and a start, to tell candidates of different rules apart.
private struct StartKey: Hashable {
    var day: PlanDay
    var start: Int

    init(_ candidate: ProbeCandidate) {
        day = candidate.day
        start = candidate.startWallMinutes
    }
}

private func roundedUp(_ minutes: Int) -> Int { (minutes + startGridMinutes - 1) / startGridMinutes * startGridMinutes }

private func roundedDown(_ minutes: Int) -> Int { minutes / startGridMinutes * startGridMinutes }

/// The free stretches of a day in which a draft may be searched, in elapsed minutes. Inside the working hours these are the
/// free stretches of the day; outside them (an early or late draft, a day off) the stretches between 7:00 and 21:00 that
/// lie outside the working hours, found with the same rules (buffer, lunch, trips, blocks). Today only from now on.
private func searchGaps(of day: ProbeDay, outside: Bool, minimum: Int, context: ProbeContext) -> [Range<Int>] {
    let from = day.day == context.today ? context.nowMinutes : nil
    let gaps: [Range<Int>]
    if outside {
        var windows: [WorkHours] = []
        if let work = day.planInput.hours, work.endMinutes > work.startMinutes {
            if work.startMinutes > WorkdayLimits.earliest {
                windows.append(WorkHours(startMinutes: WorkdayLimits.earliest, endMinutes: min(work.startMinutes, WorkdayLimits.latest)))
            }
            if work.endMinutes < WorkdayLimits.latest {
                windows.append(WorkHours(startMinutes: max(work.endMinutes, WorkdayLimits.earliest), endMinutes: WorkdayLimits.latest))
            }
        } else {
            windows.append(WorkHours(startMinutes: WorkdayLimits.earliest, endMinutes: WorkdayLimits.latest))
        }
        gaps = windows.filter { $0.minutes > 0 }.flatMap { window -> [Range<Int>] in
            var input = day.planInput
            input.hours = window
            return freeGaps(input, fromMinutes: from)
        }
    } else {
        gaps = freeGaps(day.planInput, fromMinutes: from)
    }
    return gaps.filter { $0.count >= minimum }
}

/// The earliest and the latest start on the 15-minute grid (wall-clock minutes) whose whole stretch lies in `gap`.
private func gridStarts(in gap: Range<Int>, on day: PlanInputDay, stretch: Stretch) -> ClosedRange<Int>? {
    let earliest = gap.lowerBound + stretch.before
    let latest = gap.upperBound - stretch.after - stretch.minutes
    guard earliest <= latest else { return nil }
    let low = roundedUp(day.wallMinutes(forElapsed: earliest))
    let high = roundedDown(day.wallMinutes(forElapsed: latest))
    return low <= high ? low...high : nil
}

/// Whether the stretch of an event starting at wall-clock minute `startWall` lies in `gap`. A clock time that the day does
/// not have (2:30 on the day the clocks jump forward) does not fit: it maps to another time of day and back.
private func fits(startWall: Int, in gap: Range<Int>, on day: PlanInputDay, stretch: Stretch) -> Bool {
    guard startWall >= 0, startWall < 24 * 60, startWall.isMultiple(of: startGridMinutes) else { return false }
    let start = day.elapsedMinutes(forWall: startWall)
    guard day.wallMinutes(forElapsed: start) == startWall else { return false }
    return gap.lowerBound <= start - stretch.before && start + stretch.minutes + stretch.after <= gap.upperBound
}

/// Start times worth checking, from the free stretches of the days without the draft. Pure.
///
/// The needed stretch is travel there plus duration plus travel back; the start of the event is on the 15-minute wall-clock
/// grid and the whole stretch lies in one free stretch. Nothing lies in the past, before today or outside the probe range;
/// the search reaches `horizonDays` calendar days after the day of the draft. `days` are the days without the draft, and the
/// day of `original` has to be one of them. Three rules, in this order, until `limit` candidates exist: the start nearest to
/// the original in every free stretch of its day, the same wall-clock time on the following days, and the first free stretch
/// on the following days. A free stretch that already holds the draft gives no candidate of the first rule.
/// A draft inside its working hours is searched in the working hours; any other (early, late, on a day off) at the day edge.
/// An all-day draft has no candidates.
public func probeCandidates(original: ProbeCandidate, minutes: Int, travelBefore: Int, travelAfter: Int,
                            days: [ProbeDay], context: ProbeContext, horizonDays: Int = 7, limit: Int = 6,
                            isAllDay: Bool = false) -> [ProbeCandidate] {
    guard !isAllDay, minutes > 0, limit > 0, horizonDays >= 0,
          let originalDay = days.first(where: { $0.day == original.day }) else { return [] }
    let stretch = Stretch(before: max(0, travelBefore), minutes: minutes, after: max(0, travelAfter))
    let calendar = context.calendar
    let lastDay = min(original.day.adding(days: horizonDays, calendar: calendar), context.coverage.range.upperBound)

    let plan = originalDay.planInput
    let startElapsed = plan.elapsedMinutes(forWall: original.startWallMinutes)
    // The same test as the note "outside the working hours": the draft does not touch the working hours at all.
    let outside: Bool
    if let hours = plan.elapsedHours, hours.endMinutes > hours.startMinutes {
        outside = !(startElapsed..<(startElapsed + minutes)).overlaps(hours.startMinutes..<hours.endMinutes)
    } else {
        outside = true
    }

    let searchable = days.sorted { $0.day < $1.day }
        .filter { $0.day >= context.today && $0.day <= lastDay && context.coverage.range.contains($0.day) }
        .map { (day: $0, gaps: searchGaps(of: $0, outside: outside, minimum: stretch.total, context: context)) }

    func candidate(_ day: ProbeDay, _ start: Int, _ rule: ProbeCandidate.Rule) -> ProbeCandidate {
        ProbeCandidate(day: day.day, startWallMinutes: start, rule: rule)
    }

    // 1. The same day: in every free stretch the start nearest to the original start.
    var sameDay: [ProbeCandidate] = []
    if let own = searchable.first(where: { $0.day.day == original.day }) {
        for gap in own.gaps {
            guard let bounds = gridStarts(in: gap, on: plan, stretch: stretch) else { continue }
            if gap.lowerBound <= startElapsed - stretch.before, startElapsed + stretch.minutes + stretch.after <= gap.upperBound {
                continue
            }
            let target = min(max(original.startWallMinutes, bounds.lowerBound), bounds.upperBound)
            let floor = roundedDown(target)
            let start = target - floor <= floor + startGridMinutes - target ? floor : floor + startGridMinutes
            guard start >= bounds.lowerBound, start <= bounds.upperBound,
                  fits(startWall: start, in: gap, on: plan, stretch: stretch) else { continue }
            sameDay.append(candidate(own.day, start, .sameDayNearest))
        }
        sameDay.sort {
            (abs($0.startWallMinutes - original.startWallMinutes), $0.startWallMinutes)
                < (abs($1.startWallMinutes - original.startWallMinutes), $1.startWallMinutes)
        }
    }

    let following = searchable.filter { $0.day.day > original.day }

    // 2. The same wall-clock time on the following days.
    var sameTime: [ProbeCandidate] = []
    for item in following {
        let input = item.day.planInput
        if item.gaps.contains(where: { fits(startWall: original.startWallMinutes, in: $0, on: input, stretch: stretch) }) {
            sameTime.append(candidate(item.day, original.startWallMinutes, .sameTimeOtherDay))
        }
    }

    // 3. The first free stretch on the following days that no earlier rule has used.
    let taken = Set((sameDay + sameTime).map(StartKey.init))
    var nextFree: [ProbeCandidate] = []
    search: for item in following {
        let input = item.day.planInput
        for gap in item.gaps {
            guard let bounds = gridStarts(in: gap, on: input, stretch: stretch),
                  fits(startWall: bounds.lowerBound, in: gap, on: input, stretch: stretch) else { continue }
            let found = candidate(item.day, bounds.lowerBound, .nextFreeSlot)
            if taken.contains(StartKey(found)) { continue }
            nextFree.append(found)
            break search
        }
    }

    var result: [ProbeCandidate] = []
    // The draft itself is no candidate, and a start found by two rules counts once (the first rule wins).
    var keys: Set<StartKey> = [StartKey(original)]
    for item in sameDay + sameTime + nextFree {
        guard keys.insert(StartKey(item)).inserted else { continue }
        result.append(item)
        if result.count == limit { break }
    }
    return result
}

// MARK: - Choice

/// Calendar days between two days, without a time zone: a day is a date here, so a fixed calendar counts them.
private let dayCounter: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
}()

/// A candidate with the impact the pipeline found for it.
public typealias CheckedProbeCandidate = (candidate: ProbeCandidate, impact: ProbeImpact)

/// Nearer places first (design 8.4 from the second criterion on): the same day before another day, the smaller distance in
/// days, then in minutes, then the earlier one.
private func isNearer(_ lhs: ProbeCandidate, _ rhs: ProbeCandidate, to original: ProbeCandidate) -> Bool {
    func key(_ candidate: ProbeCandidate) -> [Int] {
        let days = abs(original.day.days(to: candidate.day, calendar: dayCounter))
        return [days == 0 ? 0 : 1, days, abs(candidate.startWallMinutes - original.startWallMinutes),
                candidate.day.year, candidate.day.month, candidate.day.day, candidate.startWallMinutes]
    }
    return key(lhs).lexicographicallyPrecedes(key(rhs))
}

private func isInThePast(_ impact: ProbeImpact) -> Bool {
    impact.days.contains { $0.notes.contains(.inThePast) }
}

/// The best two of the checked candidates that are strictly better than the original. Pure.
///
/// A candidate counts when it puts no deadline at risk, displaces no block and has a smaller score than the original; with
/// an original without consequences there is nothing to improve and the result is empty. The candidates are ordered by
/// score, then the same day before another day, the smaller distance (days, then minutes) and the earlier start. Of those
/// the best two are shown that differ: another day or at least 60 minutes apart. Never filled up: fewer than two found
/// means fewer than two shown.
public func probeAlternatives(_ checked: [CheckedProbeCandidate], original: CheckedProbeCandidate) -> [CheckedProbeCandidate] {
    guard original.impact.hasConsequences else { return [] }
    let good = checked.filter { item in
        item.impact.score.newDeadlineRisks == 0 && item.impact.score.displacedBlockMinutes == 0
            && item.impact.score < original.impact.score && !isInThePast(item.impact)
    }
    let ranked = good.sorted { lhs, rhs in
        if lhs.impact.score != rhs.impact.score { return lhs.impact.score < rhs.impact.score }
        return isNearer(lhs.candidate, rhs.candidate, to: original.candidate)
    }
    guard let first = ranked.first else { return [] }
    let second = ranked.dropFirst().first { item in
        item.candidate.day != first.candidate.day
            || abs(item.candidate.startWallMinutes - first.candidate.startWallMinutes) >= 60
    }
    return [first] + (second.map { [$0] } ?? [])
}

/// The checked candidates that only fail at a deadline: a new deadline at risk, no displaced block. They are named in the
/// footnote "geprüft und verworfen", so that the nearest place is seen to have been checked. The nearest first. Pure.
public func probeRejected(_ checked: [CheckedProbeCandidate], original: CheckedProbeCandidate) -> [CheckedProbeCandidate] {
    guard original.impact.hasConsequences else { return [] }
    return checked.filter { item in
        item.impact.score.newDeadlineRisks > 0 && item.impact.score.displacedBlockMinutes == 0 && !isInThePast(item.impact)
    }.sorted { isNearer($0.candidate, $1.candidate, to: original.candidate) }
}
