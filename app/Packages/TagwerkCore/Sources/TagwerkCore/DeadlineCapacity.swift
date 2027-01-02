import Foundation

/// A snapshot for one local day. All ranges in the snapshot count elapsed minutes from its start.
public struct DeadlineDayInput: Sendable {
    public let day: PlanDay
    private let input: CapacityInput
    private let linkedBlocks: [TaskID: [Range<Int>]]
    var recurringMinutes: [TaskID: Int]

    /// Use the resolved capacity, blocks and links of the same DayPlan. Pass the remaining effort of
    /// unfinished occurrences by task, before crediting future blocks. Include zero for completed or
    /// waived occurrences so that their session windows close. Untimed assignments are information
    /// only in CapacityInput. Their estimates enter the forecast through the open tasks exactly once.
    public init(day: PlanDay, capacityInput: CapacityInput, calendar: Calendar,
                blocks: [CalendarEvent] = [], links: [String: TaskID] = [:], recurringMinutes: [TaskID: Int] = [:]) {
        self.day = day
        self.recurringMinutes = recurringMinutes
        let start = day.startDate(in: calendar)
        let length = day.dayLengthMinutes(in: calendar)
        var resolved = capacityInput
        var ranges: [TaskID: [Range<Int>]] = [:]
        for block in blocks where !block.isAllDay {
            guard let id = links[block.id] else { continue }
            let lower = max(0, Int(block.start.timeIntervalSince(start) / 60))
            let upper = min(length, Int(block.end.timeIntervalSince(start) / 60))
            guard lower < upper else { continue }
            let range = lower..<upper
            if block.isCancelled {
                // Remove only this copy if the snapshot still includes the cancelled block.
                if let index = resolved.blockIntervals.firstIndex(of: range) {
                    resolved.blockIntervals.remove(at: index)
                }
            } else {
                ranges[id, default: []].append(range)
            }
        }
        linkedBlocks = ranges
        // A linked interval may already be in the snapshot. Capacity takes the union in either case.
        resolved.blockIntervals += ranges.values.flatMap { $0 }
        input = resolved
    }

    /// Build a snapshot without an app day plan. Hours and lunch are wall-clock times. Travel segments
    /// are already elapsed minutes, as in CapacityInput. Supply resolved block links only (exclude deadline
    /// anchors), and the IDs of any calendar copies of those blocks in `excludedEventIDs`.
    public init(day: PlanDay, calendar: Calendar, schedule: WeekSchedule, overrides: [PlanDay: DayOverride] = [:],
                lunch: Range<Int>? = nil, bufferMinutes: Int = 0, events: [CalendarEvent] = [],
                travelIntervals: [Range<Int>] = [], links: [String: TaskID] = [:], excludedEventIDs: Set<String> = [],
                recurringMinutes: [TaskID: Int] = [:]) {
        func elapsed(_ minute: Int) -> Int { day.elapsedMinutes(forWallMinutes: minute, calendar: calendar) }
        let hours = workHours(on: day, schedule: schedule, overrides: overrides, calendar: calendar).map {
            WorkHours(startMinutes: elapsed($0.startMinutes), endMinutes: elapsed($0.endMinutes))
        }
        let lunchStart = lunch.map { elapsed($0.lowerBound) } ?? 0
        let lunchLength = lunch.map { max(0, elapsed($0.upperBound) - lunchStart) } ?? 0
        let busy = busyIntervals(events: events.filter { !$0.isCancelled }, on: day, calendar: calendar,
                                 excluding: excludedEventIDs.union(links.keys))
        let input = CapacityInput(hours: hours, lunchStartMinutes: lunchStart, lunchMinutes: lunchLength,
                                  bufferMinutes: max(0, bufferMinutes), busyIntervals: busy, untimedPlannedMinutes: 0,
                                  estimatedCount: 0, travelIntervals: travelIntervals)
        self.init(day: day, capacityInput: input, calendar: calendar, blocks: events, links: links,
                  recurringMinutes: recurringMinutes)
    }

    /// Minutes of a reserved event that are still usable for its purpose. The ordinary capacity
    /// already excludes the reservation. Skip just its own interval, keeping simultaneous events
    /// even when their times match exactly. No other event details are needed.
    public func uncontestedMinutes(of event: CalendarEvent, asOf now: Date, calendar: Calendar) -> Int {
        guard !event.isCancelled,
              let interval = busyIntervals(events: [event], on: day, calendar: calendar, excluding: []).first,
              let own = input.busyIntervals.firstIndex(of: interval) else { return 0 }
        let end = min(event.end, day.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let remaining = max(0, Int(end.timeIntervalSince(max(event.start, now)) / 60))
        var usable = IndexSet(integersIn: interval.suffix(remaining))
        for (index, busy) in input.busyIntervals.enumerated() where index != own {
            usable.remove(integersIn: busy.clamped(to: interval))
        }
        for block in input.blockIntervals {
            usable.remove(integersIn: block.clamped(to: interval))
        }
        return usable.count
    }

    /// A single day credits only its own blocks. Use DeadlineForecast for cross-day session windows.
    /// Use a single observation time across all snapshots, overriding any stale nowMinutes.
    public func netCapacity(asOf now: Date, calendar: Calendar) -> DeadlineCapacity {
        var window = input
        window.nowMinutes = nil
        if let hours = input.hours {
            let sinceStart = Int(now.timeIntervalSince(day.startDate(in: calendar)) / 60)
            window.hours = WorkHours(startMinutes: max(hours.startMinutes, sinceStart), endMinutes: hours.endMinutes)
        }
        let credits = usableBlocks(in: window)
        var remaining: [TaskID: Int] = [:]
        for (id, minutes) in recurringMinutes {
            remaining[id] = max(0, max(0, minutes) - (credits[id]?.count ?? 0))
        }
        let recurring = remaining.values.reduce(Int128.zero) { $0 + Int128($1) }
        return DeadlineCapacity(day: day, calendarFreeMinutes: max(0, capacity(window).freeMinutes),
                                recurringTotal: recurring, recurringByTask: remaining,
                                recurringBeforeBlocks: recurringMinutes, window: window, credits: credits)
    }

    /// Only minutes that can actually serve a task count as planned work. Match the breakdown order
    /// of capacity(_:) where blocks precede a local reservation. A conflict between different tasks
    /// still occupies the calendar, but the disputed minutes cannot safely be credited to either one.
    private func usableBlocks(in window: CapacityInput) -> [TaskID: IndexSet] {
        guard !linkedBlocks.isEmpty, let hours = window.hours, hours.minutes > 0 else { return [:] }
        let events = bufferedEventIntervals(window.busyIntervals, lunch: window.lunch, travel: window.travelIntervals,
                                            buffer: window.bufferMinutes)
        let bounds = hours.startMinutes..<hours.endMinutes
        var available = IndexSet(integersIn: bounds)
        for range in events + window.travelIntervals { available.remove(integersIn: range.clamped(to: bounds)) }
        if let lunch = window.lunch { available.remove(integersIn: lunch.clamped(to: bounds)) }

        return Self.uncontestedMinutes(linkedBlocks, within: available)
    }

    static func uncontestedMinutes(_ blocks: [TaskID: [Range<Int>]], within available: IndexSet) -> [TaskID: IndexSet] {
        var claimed = IndexSet()
        var conflicts = IndexSet()
        let credits = blocks.mapValues { ranges in
            var minutes = IndexSet()
            for range in ranges { minutes.insert(integersIn: range) }
            minutes.formIntersection(available)
            conflicts.formUnion(minutes.intersection(claimed))
            claimed.formUnion(minutes)
            return minutes
        }
        return credits.mapValues { $0.subtracting(conflicts) }
    }
}

/// Free working minutes from the observation time. Recurring overflow stays visible on its own day.
public struct DeadlineCapacity: Sendable {
    public let day: PlanDay
    /// Remaining time after lunch, travel, buffered events, blocks and local reservations.
    public let calendarFreeMinutes: Int
    /// Uncovered work of unfinished recurring occurrences after usable blocks.
    /// The single-day view caps unrepresentable totals. The multi-day forecast reports an error.
    public var recurringMinutes: Int { Int(clamping: recurringTotal) }
    let recurringTotal: Int128
    /// Per-occurrence remainder after all usable work. Zero entries also close a session.
    public let recurringByTask: [TaskID: Int]
    public var freeMinutes: Int { max(0, calendarFreeMinutes - recurringMinutes) }
    public var recurringOverflowMinutes: Int { max(0, recurringMinutes - calendarFreeMinutes) }

    /// Preparation on earlier days is already credited. Same-day blocks earn credit as time advances.
    let recurringBeforeBlocks: [TaskID: Int]
    fileprivate let window: CapacityInput
    let credits: [TaskID: IndexSet]

    /// Usable future work only. The same minutes have already been removed from calendar capacity.
    public func creditedMinutes(for task: TaskID) -> Int { credits[task]?.count ?? 0 }

    public func creditedMinutes(for task: TaskID, before cutoff: Int) -> Int {
        credits[task]?.count(in: 0..<max(0, cutoff)) ?? 0
    }

    /// Timed occurrences compete for the prefix once due. Later and untimed work can still use
    /// the rest of the day. The daily cap already reserves both, so take the tighter constraint.
    func freeMinutes(before cutoff: Int, recurringDueMinutes: Int = 0) -> Int {
        min(freeMinutes, calendarFreeMinutes(before: cutoff) - recurringDueMinutes)
    }

    /// Preserve the original meeting buffers even when the meeting starts after the cutoff.
    private func calendarFreeMinutes(before cutoff: Int) -> Int {
        guard let hours = window.hours, hours.startMinutes < cutoff else { return 0 }
        guard cutoff < hours.endMinutes else { return calendarFreeMinutes }
        var prefix = window
        prefix.hours = WorkHours(startMinutes: hours.startMinutes, endMinutes: cutoff)
        return capacity(prefix).freeMinutes
    }
}
