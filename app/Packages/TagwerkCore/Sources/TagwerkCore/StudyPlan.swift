import Foundation

/// A minute budget across goals. Rebuild from the goals and fresh net capacities after each answer.
public struct StudyPlan: Codable, Equatable, Sendable {
    public enum PlanningError: Error, Equatable {
        case invalidCalendar
        case invalidDay(PlanDay)
        case duplicateDay(PlanDay)
        case duplicateGoal(UUID)
        case duplicateUnit(UUID)
        case conflictingCard(UUID)
        case invalidCard(UUID)
        case negativeBuffer(UUID)
        case invalidEffort(UUID)
        case minuteOverflow
    }

    /// One access-checked snapshot. No card content or review log is needed for planning.
    public typealias VisibleCards = [StudyGoalScope: [Card]]

    public struct Card: Equatable, Sendable {
        public let id: UUID
        fileprivate enum State: Equatable, Sendable {
            case classic(RecallSchedule?)
            case fsrs(FSRS6.State?, last: PlanDay?, retention: Double)
        }
        fileprivate let state: State

        public init(id: UUID, schedule: RecallSchedule? = nil) {
            self.id = id
            state = .classic(schedule)
        }

        public init(id: UUID, fsrsState: FSRS6.State?, lastReviewDay: PlanDay?, retention: Double = 0.9) {
            self.id = id
            state = .fsrs(fsrsState, last: lastReviewDay, retention: retention)
        }
    }

    /// The aggregate for a single goal and day. IDs are local queue inputs, never calendar metadata.
    public struct CardBlock: Codable, Equatable, Sendable {
        public fileprivate(set) var cardIDs: [UUID] = []
        public fileprivate(set) var seconds = 0
        public var minutes: Int { roundedMinutes(seconds) }
    }

    public struct CardLoad: Codable, Equatable, Sendable {
        /// Includes shared cards even when another goal already accounts for all their work.
        public let visibleCount: Int
        /// Measured against actual reviews only, even when a previous exam has already
        /// advanced the shared workload projection. Older plan snapshots omit both values.
        public fileprivate(set) var dueNow: Int?
        public fileprivate(set) var nextDueAfterExam: Int?
        public fileprivate(set) var initialSeconds = 0
        public fileprivate(set) var reviewSeconds = 0
        public fileprivate(set) var shortfallSeconds = 0
        public var shortfallMinutes: Int { roundedMinutes(shortfallSeconds) }
    }

    private static func roundedMinutes(_ seconds: Int) -> Int {
        seconds / 60 + (seconds.isMultiple(of: 60) ? 0 : 1)
    }

    public struct Allocation: Codable, Equatable, Sendable {
        public enum Activity: String, Codable, Sendable {
            case preparation   // Part of the initial effort, no answer yet.
            case firstRecall   // Completes the initial effort.
            case review
            case cards
        }

        public let goalID: UUID
        /// For a card block the local group identity is the goal, in a separate booking namespace.
        public let unitID: UUID
        public let activity: Activity
        public let minutes: Int
        public fileprivate(set) var cards: CardBlock?

        /// Interpret reserved time for a due unit. Callers must first resolve its study window.
        public static func booked(goalID: UUID, unit: StudyUnit, today: PlanDay, minutes: Int) -> Allocation? {
            guard minutes > 0 else { return nil }
            if let schedule = unit.schedule {
                guard schedule.dueDay <= today, unit.reviewMinutes > 0, minutes >= unit.reviewMinutes else { return nil }
                return Allocation(goalID: goalID, unitID: unit.id, activity: .review, minutes: unit.reviewMinutes)
            }
            guard unit.preparedMinutes >= 0, unit.initialMinutes > unit.preparedMinutes else { return nil }
            let remaining = unit.initialMinutes - unit.preparedMinutes
            return Allocation(goalID: goalID, unitID: unit.id,
                              activity: minutes >= remaining ? .firstRecall : .preparation, minutes: min(minutes, remaining))
        }
    }

    public struct Day: Codable, Equatable, Sendable {
        public let day: PlanDay
        public fileprivate(set) var capacityMinutes: Int
        public fileprivate(set) var allocations: [Allocation] = []
        public fileprivate(set) var plannedMinutes = 0
        public var remainingMinutes: Int { capacityMinutes - plannedMinutes }
    }

    public struct Week: Codable, Equatable, Sendable {
        public let start: PlanDay
        public fileprivate(set) var capacityMinutes = 0
        public fileprivate(set) var plannedMinutes = 0
    }

    public struct UnitLoad: Codable, Equatable, Sendable {
        public let unitID: UUID
        /// Nil for a new unit. A lapse has a due date even though its successful streak is zero.
        public let nextDueDay: PlanDay?
        /// Outstanding effort after confirmed preparation, zero once rated.
        public let initialMinutes: Int
        public let plannedInitialMinutes: Int
        public let requiredReviews: Int
        public let plannedReviews: Int
        public let shortfallMinutes: Int
    }

    public struct GoalLoad: Codable, Equatable, Sendable {
        public let goalID: UUID
        public let examDay: PlanDay
        /// Nil when the exam and buffer leave no study window from today.
        public let lastStudyDay: PlanDay?
        /// Missing snapshots provide no minutes. A reported day off counts as covered.
        public let missingCapacityDays: Int
        public let units: [UnitLoad]
        public let cards: CardLoad?
        public let shortfallMinutes: Int
    }

    /// The assumed successful answer for the projection only. Real answers use StudyUnit.recordRecall.
    public static let projectedRating = RecallRating.hard
    public let goals: [GoalLoad]
    /// No reliable date, so no demand or capacity has been attributed to these goals.
    public let unresolvedGoalIDs: [UUID]
    public let days: [Day]
    public let weeks: [Week]
    /// Unplaced work of resolved goals, including whole reviews that did not fit on a single day.
    public let shortfallMinutes: Int

    // Use the same civil arithmetic as RecallSchedule. Local midnight can itself be a DST gap.
    private static let civil: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// Supply DeadlineDayInput.netCapacity snapshots for the same observation time and Gregorian calendar.
    /// The resolver should use resolveEventReference against one consistent calendar read.
    /// Booked minutes are today's pending study blocks already excluded from free time, by unit.
    /// They fund only that unit and never change its actual preparation or answer history.
    public init(goals: [StudyGoal], today: PlanDay, capacities: [DeadlineCapacity], calendar: Calendar,
                taskBudget: StudyTaskBudget? = nil, bookedToday: [UUID: Int] = [:],
                visibleCards: VisibleCards = [:], bookedCardMinutes: [UUID: Int] = [:],
                resolveEvent: (EventReference) -> EventReferenceMatch = { _ in .unknown }) throws {
        guard calendar.identifier == .gregorian else { throw PlanningError.invalidCalendar }
        try Self.validate(today, in: calendar)
        var budget = Budget(bookedToday: bookedToday, visibleCards: visibleCards, bookedCardMinutes: bookedCardMinutes)
        for capacity in capacities.sorted(by: { $0.day < $1.day }) where capacity.day >= today {
            try Task.checkCancellation()
            try Self.validate(capacity.day, in: calendar)
            guard budget.days.last?.day != capacity.day else { throw PlanningError.duplicateDay(capacity.day) }
            let reserved = taskBudget?.reservedMinutes[capacity.day] ?? 0
            budget.days.append(Day(day: capacity.day, capacityMinutes: max(0, capacity.freeMinutes - reserved)))
        }

        var windows: [Window] = []
        var unresolved: [UUID] = []
        var goalIDs = Set<UUID>()
        var unitIDs = Set<UUID>()
        for goal in goals {
            try Task.checkCancellation()
            guard goalIDs.insert(goal.id).inserted else { throw PlanningError.duplicateGoal(goal.id) }
            guard goal.bufferDays >= 0 else { throw PlanningError.negativeBuffer(goal.id) }
            guard goal.cardPace?.isValid != false else { throw PlanningError.invalidEffort(goal.id) }
            for unit in goal.units {
                guard unitIDs.insert(unit.id).inserted else { throw PlanningError.duplicateUnit(unit.id) }
                guard unit.preparedMinutes >= 0, unit.preparedMinutes < unit.initialMinutes, unit.reviewMinutes > 0 else {
                    throw PlanningError.invalidEffort(unit.id)
                }
            }
            guard let exam = goal.exam.day(calendar: calendar, resolve: resolveEvent) else {
                unresolved.append(goal.id)
                continue
            }
            try Self.validate(exam, in: calendar)
            windows.append(Window(goal: goal, exam: exam, today: today, calendar: calendar))
        }

        var loads: [GoalLoad] = []
        var total = 0
        for window in windows.sorted(by: Window.precedes) {
            let load = try budget.plan(window, today: today)
            total = try Self.sum(total, load.shortfallMinutes)
            loads.append(load)
        }
        self.goals = loads
        unresolvedGoalIDs = unresolved.sorted()
        days = budget.days
        weeks = try Self.weeklyLoads(days, calendar: calendar)
        shortfallMinutes = total
    }

    /// Trim calendar lookup margins and common buffer days before reserving competing tasks.
    public static func lastStudyDay(for goals: [StudyGoal], today: PlanDay, calendar: Calendar,
                                    resolveEvent: (EventReference) -> EventReferenceMatch) throws -> PlanDay? {
        guard calendar.identifier == .gregorian else { throw PlanningError.invalidCalendar }
        try validate(today, in: calendar)
        return try goals.compactMap { goal -> PlanDay? in
            try Task.checkCancellation()
            guard goal.bufferDays >= 0 else { throw PlanningError.negativeBuffer(goal.id) }
            guard let exam = goal.exam.day(calendar: calendar, resolve: resolveEvent) else { return nil }
            try validate(exam, in: calendar)
            return Window(goal: goal, exam: exam, today: today, calendar: calendar).last
        }.max()
    }

    static func validate(_ day: PlanDay, in calendar: Calendar) throws {
        guard (1...9999).contains(day.year), (1...12).contains(day.month), (1...31).contains(day.day),
              PlanDay(date: day.startDate(in: calendar), calendar: calendar) == day else {
            throw PlanningError.invalidDay(day)
        }
    }

    private static func sum(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw PlanningError.minuteOverflow }
        return sum
    }

    private static func weeklyLoads(_ days: [Day], calendar: Calendar) throws -> [Week] {
        var weeks: [Week] = []
        for day in days {
            try Task.checkCancellation()
            guard let week = calendar.dateInterval(of: .weekOfYear, for: day.day.startDate(in: calendar)) else {
                throw PlanningError.invalidDay(day.day)
            }
            let start = PlanDay(date: week.start, calendar: calendar)
            if weeks.last?.start != start { weeks.append(Week(start: start)) }
            let index = weeks.count - 1
            weeks[index].capacityMinutes = try sum(weeks[index].capacityMinutes, day.capacityMinutes)
            weeks[index].plannedMinutes = try sum(weeks[index].plannedMinutes, day.plannedMinutes)
        }
        return weeks
    }

    private struct Window {
        let goal: StudyGoal
        let exam: PlanDay
        let last: PlanDay?
        let dayCount: Int

        init(goal: StudyGoal, exam: PlanDay, today: PlanDay, calendar: Calendar) {
            self.goal = goal
            self.exam = exam
            let span = max(0, today.days(to: exam, calendar: civil))
            guard span > goal.bufferDays else {
                dayCount = 0
                last = nil
                return
            }

            // A date-line change can skip a whole date. Check transitions rather than walking
            // every date in a long horizon. Ordinary clock changes leave the civil count intact.
            var skipped: [PlanDay] = []
            var cursor = today.startDate(in: calendar)
            let deadline = exam.startDate(in: calendar)
            while let change = calendar.timeZone.nextDaylightSavingTimeTransition(after: cursor),
                  change > cursor, change <= deadline {
                let before = PlanDay(date: change.addingTimeInterval(-1), calendar: calendar)
                let after = PlanDay(date: change, calendar: calendar)
                if before < after, before.days(to: after, calendar: civil) > 1 {
                    skipped.append(before.adding(days: 1, calendar: civil))
                }
                cursor = change
            }
            dayCount = max(0, span - skipped.count - goal.bufferDays)
            guard dayCount > 0 else {
                last = nil
                return
            }
            var candidate = today.adding(days: dayCount - 1, calendar: civil)
            for date in skipped where date <= candidate {
                candidate = candidate.adding(days: 1, calendar: civil)
            }
            last = candidate
        }

        static func precedes(_ lhs: Self, _ rhs: Self) -> Bool {
            (lhs.dayCount, lhs.exam, lhs.goal.id) < (rhs.dayCount, rhs.exam, rhs.goal.id)
        }
    }
}

extension StudyPlan.Day {
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        day = try values.decode(PlanDay.self, forKey: .day)
        capacityMinutes = try values.decode(Int.self, forKey: .capacityMinutes)
        plannedMinutes = try values.decode(Int.self, forKey: .plannedMinutes)
        allocations = try values.decode([StudyPlan.Allocation].self, forKey: .allocations)
        guard plannedMinutes >= 0, plannedMinutes <= capacityMinutes else {
            throw DecodingError.dataCorruptedError(forKey: .plannedMinutes, in: values,
                                                   debugDescription: "Planned minutes must fit the daily capacity.")
        }
        var unaccounted = plannedMinutes
        for allocation in allocations {
            guard allocation.minutes > 0, allocation.minutes <= unaccounted else {
                throw DecodingError.dataCorruptedError(forKey: .allocations, in: values,
                                                       debugDescription: "Invalid allocation duration.")
            }
            if let block = allocation.cards {
                guard allocation.activity == .cards, allocation.goalID == allocation.unitID,
                      block.seconds > 0, block.minutes == allocation.minutes, !block.cardIDs.isEmpty,
                      Set(block.cardIDs).count == block.cardIDs.count else {
                    throw DecodingError.dataCorruptedError(forKey: .allocations, in: values,
                                                           debugDescription: "Invalid card block.")
                }
            } else if allocation.activity == .cards {
                throw DecodingError.dataCorruptedError(forKey: .allocations, in: values,
                                                       debugDescription: "Missing card block.")
            }
            unaccounted -= allocation.minutes
        }
        guard unaccounted == 0 else {
            throw DecodingError.dataCorruptedError(forKey: .allocations, in: values,
                                                   debugDescription: "Allocations must total the planned minutes.")
        }
    }
}

extension StudyPlan {
    /// Project the earliest possible repetitions before allocating any capacity. Otherwise an empty
    /// calendar would appear to eliminate the need for review. Each gap comes from RecallSchedule.
    private struct Demand {
        let initial: Int
        let start: PlanDay
        var gaps: [Int] = []

        init(unit: StudyUnit, today: PlanDay, window: Window) throws {
            initial = unit.schedule == nil ? unit.initialMinutes - unit.preparedMinutes : 0
            start = max(today, unit.schedule?.dueDay ?? today)
            var previous = unit.schedule
            if let due = previous?.dueDay {
                guard due < window.exam else { return }
                // A real review due inside the buffer stays outstanding. Never silently advance it.
                gaps.append(0)
            }
            guard let last = window.last else { return }
            var day = start
            while day < last {
                let next: RecallSchedule
                do {
                    next = try RecallSchedule.review(projectedRating, on: day, previous: previous)
                } catch RecallSchedule.ScheduleError.invalidDay {
                    // The next due date is beyond the representable calendar and therefore the exam.
                    break
                }
                guard next.dueDay <= last else { break }
                gaps.append(next.intervalDays)
                day = next.dueDay
                previous = next
            }
        }
    }

    private struct Budget {
        let bookedToday: [UUID: Int]
        let visibleCards: VisibleCards
        let bookedCardMinutes: [UUID: Int]
        var projections: [UUID: CardProjection] = [:]
        var days: [Day] = []
        // Windows arrive in increasing deadline order. Each snapshot enters the shared budget once.
        var end = 0

        mutating func plan(_ window: Window, today: PlanDay) throws -> GoalLoad {
            if let last = window.last {
                while end < days.count, days[end].day <= last { end += 1 }
            }
            var loads: [UnitLoad] = []
            var deficit = 0
            let units = window.goal.units.sorted { lhs, rhs in
                switch (lhs.schedule, rhs.schedule) {
                case let (a?, b?): return (a.dueDay, lhs.id) < (b.dueDay, rhs.id)
                case (nil, nil): return lhs.id < rhs.id
                default: return lhs.schedule != nil
                }
            }
            for unit in units {
                try Task.checkCancellation()
                let demand = try Demand(unit: unit, today: today, window: window)
                let load = try allocate(demand, unit: unit, goalID: window.goal.id, today: today)
                deficit = try sum(deficit, load.shortfallMinutes)
                loads.append(load)
            }
            let cards = try planCards(window, today: today)
            deficit = try sum(deficit, cards?.shortfallMinutes ?? 0)
            return GoalLoad(goalID: window.goal.id, examDay: window.exam, lastStudyDay: window.last,
                            missingCapacityDays: window.dayCount - end, units: loads, cards: cards,
                            shortfallMinutes: deficit)
        }

        private mutating func cards(for goal: StudyGoal, today: PlanDay) throws -> [UUID] {
            var ids = Set<UUID>()
            for scope in goal.scopes ?? [] {
                for card in visibleCards[scope] ?? [] {
                    try Task.checkCancellation()
                    if let prior = projections[card.id] {
                        guard prior.original == card else { throw PlanningError.conflictingCard(card.id) }
                    } else {
                        projections[card.id] = try CardProjection(card, today: today)
                    }
                    ids.insert(card.id)
                }
            }
            // Already-due material comes before new cards. Never rely on dictionary or scope order.
            return ids.sorted { lhs, rhs in
                guard let a = projections[lhs], let b = projections[rhs] else { return lhs < rhs }
                if a.isNew != b.isNew { return !a.isNew }
                return (a.due ?? today, lhs) < (b.due ?? today, rhs)
            }
        }

        mutating func planCards(_ window: Window, today: PlanDay) throws -> CardLoad? {
            let goal = window.goal
            let ids = try cards(for: goal, today: today)
            guard !ids.isEmpty else { return nil }
            let pace = goal.cardPace ?? StudyCardPace()
            var dueNow = 0
            var afterExam = 0
            for id in ids {
                guard let original = projections[id]?.original else { continue }
                let actual = try CardProjection(original, today: today)
                if actual.isNew || actual.due == today { dueNow += 1 }
                if !actual.isNew, let due = actual.due, window.exam >= today, due > window.exam { afterExam += 1 }
            }
            var load = CardLoad(visibleCount: ids.count, dueNow: dueNow, nextDueAfterExam: afterExam)
            var blocks: [Int: CardBlock] = [:]
            let booked = bookedCardMinutes[goal.id]
            for id in ids {
                guard var projection = projections[id] else { continue }
                var cursor = 0
                while let due = projection.due, projection.isNew || window.last.map({ due <= $0 }) == true {
                    try Task.checkCancellation()
                    let seconds = projection.isNew ? pace.initialSeconds : pace.reviewSeconds
                    if projection.isNew {
                        load.initialSeconds = try sum(load.initialSeconds, seconds)
                    } else {
                        load.reviewSeconds = try sum(load.reviewSeconds, seconds)
                    }
                    var placed: PlanDay?
                    if let earliest = projection.earliest {
                        while cursor < end {
                            let day = days[cursor]
                            defer { cursor += 1 }
                            guard day.day >= earliest else { continue }
                            // An occupied or expired reservation cannot borrow unrelated free minutes.
                            let available = day.day == today ? (booked ?? day.remainingMinutes) : day.remainingMinutes
                            let total = try sum(blocks[cursor]?.seconds ?? 0, seconds)
                            guard roundedMinutes(total) <= available else { continue }
                            blocks[cursor, default: .init()].seconds = total
                            blocks[cursor, default: .init()].cardIDs.append(id)
                            placed = day.day
                            break
                        }
                    }
                    if placed == nil {
                        load.shortfallSeconds = try sum(load.shortfallSeconds, seconds)
                    }
                    try projection.advance(on: due, placed: placed)
                }
                projections[id] = projection
            }
            for (index, block) in blocks {
                if days[index].day == today, booked != nil {
                    days[index].capacityMinutes = try sum(days[index].capacityMinutes, block.minutes)
                }
                reserve(.init(goalID: goal.id, unitID: goal.id, activity: .cards, minutes: block.minutes, cards: block),
                        at: index)
            }
            return load
        }

        /// These minutes already occupy the calendar. Adding them to both capacity and load
        /// keeps them unavailable to every other unit and avoids crediting an actual answer.
        mutating func reserveBooking(_ demand: Demand, unit: StudyUnit, goalID: UUID, today: PlanDay) throws -> Allocation? {
            guard end > 0, days[0].day == today, demand.start == today, let booked = bookedToday[unit.id],
                  let allocation = Allocation.booked(goalID: goalID, unit: unit, today: today, minutes: booked)
            else { return nil }
            days[0].capacityMinutes = try sum(days[0].capacityMinutes, allocation.minutes)
            reserve(allocation, at: 0)
            return allocation
        }

        mutating func allocate(_ demand: Demand, unit: StudyUnit, goalID: UUID, today: PlanDay) throws -> UnitLoad {
            let booking = try reserveBooking(demand, unit: unit, goalID: goalID, today: today)
            let fixedReview = booking?.activity == .review ? 1 : 0
            let fixedInitial = fixedReview == 0 ? (booking?.minutes ?? 0) : 0
            let begin = booking == nil ? 0 : 1
            var remaining = demand.initial - fixedInitial
            var earliest = demand.start
            if booking != nil, remaining == 0, fixedReview < demand.gaps.count {
                earliest = today.adding(days: demand.gaps[fixedReview], calendar: civil)
            }

            // An earliest pass finds the longest feasible prefix. For previously rated material keep
            // these dates, so an overdue review is never postponed just to align it with the exam.
            var reviews: [Int] = []
            for index in begin..<end {
                let day = days[index]
                guard day.day >= earliest else { continue }
                if remaining > 0 {
                    remaining -= min(remaining, day.remainingMinutes)
                    guard remaining == 0 else { continue }
                } else {
                    guard fixedReview + reviews.count < demand.gaps.count else { break }
                    guard day.remainingMinutes >= unit.reviewMinutes else { continue }
                    reviews.append(index)
                }
                guard fixedReview + reviews.count < demand.gaps.count else { break }
                earliest = day.day.adding(days: demand.gaps[fixedReview + reviews.count], calendar: civil)
            }

            // For unseen material reserve the feasible reviews backwards, then pack the initial work
            // before them. Moving a review later can only widen the window for its predecessors.
            if demand.initial > 0 {
                var cursor = end
                for step in reviews.indices.reversed() {
                    cursor = days[..<cursor].lastIndex { $0.remainingMinutes >= unit.reviewMinutes } ?? reviews[step]
                    reviews[step] = cursor
                    let latest = days[cursor].day.adding(days: -demand.gaps[step], calendar: civil)
                    while cursor > 0, days[cursor - 1].day > latest { cursor -= 1 }
                }
                var minutes = demand.initial - fixedInitial - remaining
                var completes = remaining == 0
                while cursor > begin, minutes > 0 {
                    cursor -= 1
                    let part = min(minutes, days[cursor].remainingMinutes)
                    guard part > 0 else { continue }
                    reserve(Allocation(goalID: goalID, unitID: unit.id, activity: completes ? .firstRecall : .preparation,
                                       minutes: part), at: cursor)
                    completes = false
                    minutes -= part
                }
            }
            for index in reviews {
                reserve(Allocation(goalID: goalID, unitID: unit.id, activity: .review, minutes: unit.reviewMinutes),
                        at: index)
            }
            let missing = demand.gaps.count - fixedReview - reviews.count
            let (minutes, overflow) = missing.multipliedReportingOverflow(by: unit.reviewMinutes)
            guard !overflow else { throw PlanningError.minuteOverflow }
            return UnitLoad(unitID: unit.id, nextDueDay: unit.schedule?.dueDay, initialMinutes: demand.initial,
                            plannedInitialMinutes: demand.initial - remaining, requiredReviews: demand.gaps.count,
                            plannedReviews: fixedReview + reviews.count, shortfallMinutes: try sum(remaining, minutes))
        }

        mutating func reserve(_ allocation: Allocation, at index: Int) {
            days[index].allocations.append(allocation)
            days[index].plannedMinutes += allocation.minutes
        }
    }
}

extension StudyPlan {
    /// Demand follows the earliest civil dates even when the calendar is full. A delayed placement
    /// shifts the next possible slot. A missing predecessor prevents any subsequent phantom bookings.
    private struct CardProjection {
        let original: Card
        var state: Card.State
        var isNew: Bool
        var due: PlanDay?
        var earliest: PlanDay?

        init(_ card: Card, today: PlanDay) throws {
            original = card
            state = card.state
            switch card.state {
            case .classic(let schedule):
                isNew = schedule == nil
                due = max(today, schedule?.dueDay ?? today)
            case let .fsrs(previous, last, retention):
                guard (previous == nil) == (last == nil), retention > 0, retention < 1 else {
                    throw PlanningError.invalidCard(card.id)
                }
                isNew = previous == nil
                if let previous, let last {
                    try validate(last, in: civil)
                    guard (1...36_500).contains(previous.intervalDays) else { throw PlanningError.invalidCard(card.id) }
                    due = max(today, last.adding(days: previous.intervalDays, calendar: civil))
                } else {
                    due = today
                }
            }
            earliest = due
        }

        mutating func advance(on day: PlanDay, placed: PlanDay?) throws {
            isNew = false
            let gap: Int
            switch state {
            case .classic(let previous):
                do {
                    let next = try RecallSchedule.review(projectedRating, on: day, previous: previous)
                    state = .classic(next)
                    gap = next.intervalDays
                } catch RecallSchedule.ScheduleError.invalidDay {
                    due = nil
                    return
                }
            case let .fsrs(previous, last, retention):
                let elapsed = last?.days(to: day, calendar: civil) ?? 0
                let next = try FSRS6.review(.hard, elapsedDays: elapsed, previous: previous, retention: retention)
                state = .fsrs(next, last: day, retention: retention)
                gap = next.intervalDays
            }
            due = day.adding(days: gap, calendar: civil)
            earliest = placed?.adding(days: gap, calendar: civil)
        }
    }
}
