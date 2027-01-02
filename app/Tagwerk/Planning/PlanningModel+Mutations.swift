import Foundation
import RemindersKit
import TagwerkCore

extension PlanningModel {
    // MARK: Time blocks (design §13.4)

    /// The day timeline as an hour grid instead of rows (switch in the day view, stored in the settings).
    var showsHourGrid: Bool {
        get { !settings.prefersTimelineList }
        set { settings.prefersTimelineList = !newValue }
    }

    /// Resolve the original clock time on the selected day before applying the grid rules.
    func movedBlockInterval(_ block: CalendarEvent, on day: PlanDay) -> DateInterval {
        let parts = calendar.dateComponents([.hour, .minute], from: block.start)
        let wallStart = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let elapsed = day.elapsedMinutes(forWallMinutes: wallStart, calendar: calendar)
        return movedBlockInterval(block, toStartMinutes: elapsed, on: day)
    }

    /// Grid positions are elapsed minutes from midnight, also on 23- and 25-hour days.
    func movedBlockInterval(_ block: CalendarEvent, toStartMinutes: Int, on day: PlanDay) -> DateInterval {
        let dayStart = day.startDate(in: calendar)
        let length = Int(block.end.timeIntervalSince(block.start) / 60)
        let range = clampedBlock(startMinutes: snapped(minutes: toStartMinutes), duration: length, dayLength: dayLength(day))
        let start = dayStart.addingTimeInterval(TimeInterval(range.lowerBound * 60))
        return DateInterval(start: start, duration: TimeInterval(range.count * 60))
    }

    func movedBlockWarning(_ block: CalendarEvent, at target: DateInterval) -> String? {
        switch overlap(start: target.start, end: target.end, excluding: block.id) {
        case .none: nil
        case .one(let title): String(localized: "Der Zeitblock überschneidet sich mit „\(title)“.")
        case .several(let count): String(localized: "Der Zeitblock überschneidet sich mit \(count) Terminen.")
        }
    }

    /// Save the exact preview. The sheet handles a failed write locally and keeps its selection.
    func moveBlockReportingErrors(_ block: CalendarEvent, to target: DateInterval) async throws {
        let moved = try calendarStore.moveBlock(id: block.id, to: target.start, end: target.end,
                                                expectedVersion: block.version)
        let day = PlanDay(date: moved.start, calendar: calendar)
        if PlanDay(date: block.start, calendar: calendar) != day, let taskID = resolvedLinks[block.id]?.taskID
            ?? block.url.flatMap(TaskLinkURL.parse) {
            planStore.assign(taskID, to: day)
        }
        await reload()
    }

    func moveBlock(_ block: CalendarEvent, toStartMinutes: Int, on day: PlanDay) async {
        let target = movedBlockInterval(block, toStartMinutes: toStartMinutes, on: day)
        do {
            try await moveBlockReportingErrors(block, to: target)
        } catch {
            lastError = TaskListModel.message(for: error)
            pendingClearToken &+= 1
            await reload()
        }
    }

    /// Changes the length of a block (snapped to 15 min, at least 15 min), keeping its start.
    func resizeBlock(_ block: CalendarEvent, minutes: Int) async {
        let day = PlanDay(date: block.start, calendar: calendar)
        let startMinutes = Int(block.start.timeIntervalSince(day.startDate(in: calendar)) / 60)
        let range = clampedBlock(startMinutes: startMinutes, duration: snapped(minutes: minutes), dayLength: dayLength(day))
        do {
            _ = try calendarStore.moveBlock(id: block.id, to: block.start,
                                            end: block.start.addingTimeInterval(TimeInterval(range.count * 60)),
                                            expectedVersion: block.version)
        } catch {
            lastError = TaskListModel.message(for: error)
            pendingClearToken &+= 1
        }
        await reload()
    }

    /// Moves the start of a block (snapped to 15 min) and keeps its end; at least 15 minutes remain.
    func resizeBlockStart(_ block: CalendarEvent, toStartMinutes: Int) async {
        let day = PlanDay(date: block.start, calendar: calendar)
        let dayStart = day.startDate(in: calendar)
        let endMinutes = Int(block.end.timeIntervalSince(dayStart) / 60)
        let startMinutes = min(max(0, snapped(minutes: toStartMinutes)), endMinutes - 15)
        do {
            _ = try calendarStore.moveBlock(id: block.id, to: dayStart.addingTimeInterval(TimeInterval(startMinutes * 60)),
                                            end: block.end, expectedVersion: block.version)
        } catch {
            lastError = TaskListModel.message(for: error)
            pendingClearToken &+= 1
        }
        await reload()
    }

    /// Views use the last reload. Actions also see writes made since that reload.
    enum BlockSource { case loaded, current }

    /// Duration of a new block for `task` on `day` (default: the shown day), see `blockMinutes`: remaining
    /// effort (the day's recurring effort for recurring reminders, else the estimate), capped by six hours and
    /// the day's largest free slot; default duration without effort.
    func suggestedBlockMinutes(for task: TaskItem, on day: PlanDay? = nil, using source: BlockSource = .current) -> Int {
        let target = day ?? anchor
        let estimate = source == .loaded ? loadedEffort(of: task, on: target) : effortMinutes(of: task, on: target)
        guard let estimate else { return settings.defaultTaskMinutes }
        let slot = days.first { $0.day == target }?.planInput.map { input in
            largestFreeSlot(input, fromMinutes: target == today ? minutes(now(), from: target.startDate(in: calendar)) : nil)
        } ?? 6 * 60
        let blocked: Int
        switch source {
        case .current:
            blocked = blockedMinutes(of: task.id, on: target)
        case .loaded:
            blocked = loadedBlockedMinutes(of: task.id, on: target)
        }
        return blockMinutes(estimate: estimate, alreadyBlocked: blocked,
                            defaultMinutes: settings.defaultTaskMinutes, largestFreeSlot: slot)
    }

    /// Reuse the reload snapshot, counting only blocks for the occurrence being planned.
    func loadedBlockedMinutes(of id: TaskID, on day: PlanDay) -> Int {
        guard recurrenceRules[id] != nil else { return blockedMinutesByTask[id] ?? 0 }
        let window = blockLookupWindow(of: id, on: day)
        return (recurringBlocks[id] ?? []).reduce(0) { total, block in
            window.contains(block.start) ? total + Int(block.duration / 60) : total
        }
    }

    private func loadedEffort(of task: TaskItem, on day: PlanDay) -> Int? {
        guard task.recurrence != nil || recurringTaskIDs.contains(task.id) else { return task.estimateMinutes }
        guard let minutes = loadedEfforts?.minutes(for: task.id, on: day), minutes > 0 else { return nil }
        return minutes
    }

    /// Match the horizon of a live futureBlocks lookup, including long recurrence intervals.
    private func blockLookupWindow(of id: TaskID, on day: PlanDay) -> Range<Date> {
        let window = sessionWindow(of: id, on: day)
        return window.lowerBound..<min(window.upperBound, window.lowerBound.addingTimeInterval(BlockPlanner.lookahead))
    }

    /// Most pages fit in the shared session read. For distant pages, fetch only uncovered
    /// windows at reload time, sharing each read across all series on the page.
    private func recurringSessionBlocks(from all: [TaskID: [CalendarEvent]], start: Date) -> [TaskID: [DateInterval]] {
        guard !recurrenceRules.isEmpty else { return [:] }
        let covered = start..<start.addingTimeInterval(BlockPlanner.lookahead)
        let page = range
        var result = all.filter { recurrenceRules[$0.key] != nil }
            .mapValues { $0.filter { covered.contains($0.start) } }
        var missing: [Range<Date>] = []
        for id in recurrenceRules.keys {
            let first = blockLookupWindow(of: id, on: page.lowerBound).lowerBound
            let end = blockLookupWindow(of: id, on: page.upperBound).upperBound
            if first < covered.lowerBound { missing.append(first..<min(covered.lowerBound, end)) }
            if end > covered.upperBound { missing.append(max(covered.upperBound, first)..<end) }
        }
        var fetchedUntil = Date.distantPast
        for window in missing.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            var cursor = max(window.lowerBound, fetchedUntil)
            while cursor < window.upperBound {
                let extra = blocks.blocksByTask(after: cursor)
                for (id, events) in extra where recurrenceRules[id] != nil {
                    result[id, default: []] += events.filter { $0.start >= cursor && !covered.contains($0.start) }
                }
                cursor = cursor.addingTimeInterval(BlockPlanner.lookahead)
            }
            fetchedUntil = cursor
        }
        return result.mapValues { events in
            events.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
        }
    }

    /// Count work within the occurrence's session, or from 60 days before today for ordinary tasks.
    func blockedMinutes(of id: TaskID, on day: PlanDay? = nil) -> Int {
        let window = sessionWindow(of: id, on: day ?? today)
        return blockedMinutes(in: blocks.futureBlocks(for: id, after: window.lowerBound), window: window)
    }

    func blockedMinutes(in events: [CalendarEvent], window: Range<Date>) -> Int {
        events.filter { window.contains($0.start) }.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) }
    }

    /// A previous local occurrence closes its session even when completing it advanced the stored rule.
    func sessionWindow(of id: TaskID, on day: PlanDay) -> Range<Date> {
        guard let rule = recurrenceRules[id],
              var start = TagwerkCore.sessionWindowStart(for: rule, today: day, calendar: calendar) else {
            return today.adding(days: -60, calendar: calendar).startDate(in: calendar)..<Date.distantFuture
        }
        if let occurrenceStart = localSessionStarts[id]?[day] {
            start = occurrenceStart
        } else if let previous = previousLocalOccurrences[id], previous < day {
            // Preparation on a day between occurrences also belongs to the new session.
            start = max(start, previous.adding(days: 1, calendar: calendar))
        }
        return start.startDate(in: calendar)..<day.adding(days: 1, calendar: calendar).startDate(in: calendar)
    }

    /// The effort of a task on `day` (default: today): the day's recurring effort for recurring reminders
    /// (`nil` when none is set), else the estimate.
    func effortMinutes(of task: TaskItem, on day: PlanDay? = nil) -> Int? {
        if let recurring = recurringItem(for: task, on: day ?? today) { return recurring.minutes > 0 ? recurring.minutes : nil }
        return task.estimateMinutes
    }

    func updateSessions(open: [TaskItem], all: [TaskID: [CalendarEvent]], start: Date) {
        recurringBlocks = recurringSessionBlocks(from: all, start: start)
        var progress: [TaskID: SessionProgress] = [:]
        var blocked: [TaskID: Int] = [:]
        for task in open {
            guard let events = all[task.id] else { continue }
            let minutes = blockedMinutes(in: events, window: sessionWindow(of: task.id, on: today))
            guard minutes > 0 else { continue }
            blocked[task.id] = minutes
            if let effort = loadedEffort(of: task, on: today), effort > 0 {
                progress[task.id] = SessionProgress(blocked: minutes, estimate: effort)
            }
        }
        sessionProgress = progress
        blockedMinutesByTask = blocked
        toSchedule = sortedTasks(open.filter { progress[$0.id].map { $0.remaining >= 15 } ?? false }, calendar: calendar)
    }

    // MARK: Moving tasks between days (mockup WT1)

    /// Sets the work day by dragging (user rule 2026-11-18): only the blocks on the former day that still lie
    /// ahead move along, at the same time, or into the next free stretch of the new day if that time is taken.
    /// Returns whether the assignment was accepted, independently of later changes to the undo offer.
    @discardableResult
    func moveTask(_ id: TaskID, to day: PlanDay) async -> Bool {
        var taken: [Range<Int>] = []
        var inputs: [PlanDay: PlanInputDay?] = [:]
        let move = await moveTaskWithoutReload(id, to: day, taken: &taken, inputs: &inputs)
        lastMove = move
        await reload()
        return move != nil
    }

    /// The plan of the target day for the collision check. The shown range may not contain it (the day view holds only its
    /// anchor, and a move goes to another day), so it is read like `reload()` would; the batch reads each day once.
    func targetInput(on day: PlanDay, cache: inout [PlanDay: PlanInputDay?]) async -> PlanInputDay? {
        if let cached = cache[day] { return cached }
        let input: PlanInputDay?
        if let shown = days.first(where: { $0.day == day }) {
            input = shown.planInput
        } else {
            input = await planInputs(in: day...day).first
        }
        cache[day] = .some(input)
        return input
    }

    /// `taken` holds the stretches of the target day that blocks moved before this one already occupy; a batch passes the same
    /// array to every call, because the plan of the target day is only read again after the last move.
    /// A rejected assignment makes no changes and must not produce an undo entry.
    func moveTaskWithoutReload(_ id: TaskID, to day: PlanDay, taken: inout [Range<Int>],
                               inputs: inout [PlanDay: PlanInputDay?]) async -> DayMove? {
        guard canAssign(id, to: day) else { return nil }
        let previous = planStore.assignment(for: id)
        var moved: [(id: String, start: Date)] = []
        if let previous, previous != day {
            let current = now()
            let origin = previous.startDate(in: calendar)
            let originEnd = previous.adding(days: 1, calendar: calendar).startDate(in: calendar)
            for block in blocks.futureBlocks(for: id, after: max(current, origin)) where block.start < originEnd {
                let length = Int(block.end.timeIntervalSince(block.start) / 60)
                let startParts = calendar.dateComponents([.hour, .minute], from: block.start)
                let sourceWallMinutes = (startParts.hour ?? 0) * 60 + (startParts.minute ?? 0)
                var targetStart = day.date(wallMinutes: sourceWallMinutes, calendar: calendar)
                var reservedSlot: Range<Int>?
                if var input = await targetInput(on: day, cache: &inputs) {
                    // The plan input converts its wall-clock hours and lunch itself; slots count elapsed minutes.
                    let targetElapsedStart = day.elapsedMinutes(forWallMinutes: sourceWallMinutes, calendar: calendar)
                    var slot = targetElapsedStart..<(targetElapsedStart + length)
                    input.blocks += taken
                    // On today nothing may land before now, neither the kept time nor the next free stretch.
                    let fromMinutes = day == today ? minutes(current, from: day.startDate(in: calendar)) : nil
                    let free = freeGaps(input, fromMinutes: fromMinutes)
                    if !free.contains(where: { $0.contains(slot.lowerBound) && $0.upperBound >= slot.upperBound }),
                       let next = nextFreeSlot(input, after: input.elapsedHours?.startMinutes ?? 0, minutes: length,
                                               fromMinutes: fromMinutes),
                       next.count >= length {
                        slot = next
                        targetStart = day.startDate(in: calendar).addingTimeInterval(TimeInterval(slot.lowerBound * 60))
                    }
                    reservedSlot = slot
                }
                do {
                    try blocks.moveBlock(block, to: targetStart)
                    moved.append((block.id, block.start))
                    // Only a block that was written holds its stretch for the next ones.
                    if let reservedSlot { taken.append(reservedSlot) }
                } catch {
                    lastError = TaskListModel.message(for: error)
                }
            }
        }
        planStore.assign(id, to: day)
        return DayMove(taskID: id, previousDay: previous, blocks: moved)
    }

    // MARK: Planning tomorrow (plan-tomorrow, MP2)

    /// "Überfällig" appears today and tomorrow, not on later days (decision 3).
    func showsOverdue(on day: PlanDay) -> Bool {
        day >= today && day <= today.adding(days: 1, calendar: calendar)
    }

    /// "Von heute übrig" belongs to the next planning day only (decisions 2 and 5): tomorrow, or the next working
    /// day when tomorrow is off.
    func leftovers(on day: PlanDay) -> [TaskItem] {
        isTodayOver && day == nextPlanDay ? leftFromToday : []
    }

    /// The row button of the panel ("Heute", "Morgen", "Einplanen"): commits the task to the shown day.
    func commitToShownDay(_ id: TaskID) async {
        await assign(id, to: anchor)
    }

    /// Whether the capacity card of today offers "Unerledigtes verschieben": open tasks of today and an overbooked day or the late
    /// afternoon (`LeftoverPreview.showsLeftoverLine`). The overbooking is the one of the card (`capacity(_:)`).
    func showsLeftoverLine(overbooked: Bool) -> Bool {
        let today = self.today
        let elapsedEnd = workHours(on: today).map { today.elapsedMinutes(forWallMinutes: $0.endMinutes, calendar: calendar) } ?? 0
        return LeftoverPreview.showsLeftoverLine(leftoverCount: openFromToday.count, isOverCapacity: overbooked,
                                                 minutesOfDay: minutes(now(), from: today.startDate(in: calendar)),
                                                 workdayEndMinutes: elapsedEnd)
    }

    /// "Alle auf morgen": moves every task like `moveTask` (blocks go along) with one undo for all.
    @discardableResult
    func moveTasks(_ ids: [TaskID], to day: PlanDay) async -> [DayMove] {
        var moves: [DayMove] = []
        var taken: [Range<Int>] = []
        var inputs: [PlanDay: PlanInputDay?] = [:]
        for id in ids {
            if let move = await moveTaskWithoutReload(id, to: day, taken: &taken, inputs: &inputs) {
                moves.append(move)
            }
        }
        lastMove = nil
        lastMoveGroup = moves.isEmpty ? nil : moves
        await reload()
        return moves
    }

    /// What "In den nächsten freien Block" did.
    struct LeftoverOutcome: Equatable {
        var placed: Int
        /// Part of `placed`: the block lies after the due day.
        var late: Int
        var unplaced: Int
        /// The tasks counted in `unplaced`, so the result can name them (RO11b).
        var unplacedTaskIDs: [TaskID] = []
    }

    /// What the target day of "Alles auf morgen" has free, for the preview of the sheet (RO9c): the same numbers as the capacity
    /// card (`planInputs`), `nil` while there are none. A day without working time is a day off.
    func leftoverTargetCapacity(on day: PlanDay) async -> (freeMinutes: Int?, isDayOff: Bool) {
        let isDayOff = (workHours(on: day)?.minutes ?? 0) == 0
        guard !isDayOff, let input = await planInputs(in: day...day).first else { return (nil, isDayOff) }
        return (input.freeMinutes, false)
    }

    /// "In den nächsten freien Block" (#163): every task gets a time block in the first free stretch from the next working
    /// day on (today only from now), up to its due day while there is room, never overlapping. One undo for all.
    func placeInFreeBlocks(_ ids: [TaskID]) async -> LeftoverOutcome {
        let tasks = ids.compactMap { id in taskList.items.first { $0.id == id && !$0.isCompleted } }
        guard !tasks.isEmpty else { return LeftoverOutcome(placed: 0, late: 0, unplaced: 0) }
        let today = self.today
        // Today plus the next five working days, looked for within the next two weeks.
        var lastDay = today
        var workingDays = 0
        for offset in 1...14 {
            let day = today.adding(days: offset, calendar: calendar)
            lastDay = day
            if (workHours(on: day)?.minutes ?? 0) > 0 { workingDays += 1 }
            if workingDays == 5 { break }
        }
        let inputs = await planInputs(in: today...lastDay)
        let firstDay = inputs.first { $0.day > today && ($0.hours?.minutes ?? 0) > 0 }?.day ?? today
        let items = tasks.map { task in
            LeftoverPlacement.Item(taskKey: task.id.key, minutes: suggestedBlockMinutes(for: task, on: firstDay),
                                   due: task.due.map { PlanDay($0) }, priority: task.priority,
                                   earliestStartDay: task.earliestStartDay)
        }
        let nowMinutes = minutes(now(), from: today.startDate(in: calendar))
        let result = LeftoverPlacement.place(tasks: items, days: inputs, nowMinutes: nowMinutes, today: today)
        var moves: [DayMove] = []
        var late = 0
        var failed = 0
        var failedIDs: [TaskID] = []
        for placed in result.placed {
            guard let task = tasks.first(where: { $0.id.key == placed.taskKey }) else { continue }
            let previous = planStore.assignment(for: task.id)
            let start = placed.day.startDate(in: calendar).addingTimeInterval(TimeInterval(placed.range.lowerBound * 60))
            do {
                let block = try blocks.createBlock(for: task, start: start, minutes: placed.range.count)
                moves.append(DayMove(taskID: task.id, previousDay: previous, blocks: [], createdBlockIDs: [block.id]))
                if placed.lateForDue { late += 1 }
            } catch {
                lastError = TaskListModel.message(for: error)
                failed += 1
                failedIDs.append(task.id)
            }
        }
        lastMove = nil
        lastMoveGroup = moves.isEmpty ? nil : moves
        await reload()
        let unplacedIDs = tasks.filter { result.unplaced.contains($0.id.key) }.map(\.id) + failedIDs
        return LeftoverOutcome(placed: moves.count, late: late, unplaced: result.unplaced.count + failed, unplacedTaskIDs: unplacedIDs)
    }

    func undoMoveGroup() async {
        guard let moves = lastMoveGroup else { return }
        lastMoveGroup = nil
        for move in moves.reversed() { await undoWithoutReload(move) }
        await reload()
    }

    /// Free time after accepting the day's block suggestions (mockup V1): every block takes its minutes. The tasks of the
    /// day without a time block take no free time, so a block that replaces one of them has nothing to give back.
    static func freeAfterAccepting(free: Int, suggestions: [PlanSuggestion]) -> Int {
        let added = suggestions.filter { $0.kind == .block }.reduce(0) { $0 + ($1.minutes ?? 0) }
        return max(0, free - added)
    }

    func clearMoveGroupUndo() {
        lastMoveGroup = nil
    }

    /// Recomputes the evening state from the real today; independent of the shown range.
    func updateEvening(open: [TaskItem], allAssignments: [TaskID: PlanDay], recurringIDs: Set<TaskID>,
                               series: [RecurringSeries], window: CalendarEventWindow, current: Date,
                       futureBlocks: [TaskID: [CalendarEvent]]) async {
        let currentRange = range
        let today = self.today
        let nowMinutes = minutes(current, from: today.startDate(in: calendar))
        if let hours = workHours(on: today), hours.minutes > 0 {
            let elapsedEnd = today.elapsedMinutes(forWallMinutes: hours.endMinutes, calendar: calendar)
            isTodayOver = nowMinutes >= elapsedEnd
        } else {
            isTodayOver = true
        }
        nextPlanDay = (1...5).lazy.map { today.adding(days: $0, calendar: self.calendar) }
            .first { (self.workHours(on: $0)?.minutes ?? 0) > 0 }
        openFromToday = sortedTasks(open.filter { task in
            if recurringIDs.contains(task.id) { return false }
            let planned = allAssignments[task.id]
            let dueToday = task.due.map { PlanDay($0) == today } ?? false
            guard planned == today || (dueToday && (planned.map { $0 <= today } ?? true)) else { return false }
            return (futureBlocks[task.id] ?? []).isEmpty
        }, calendar: calendar)
        leftFromToday = isTodayOver ? openFromToday : []
        if scope == .day, anchor == today, isTodayOver, let next = nextPlanDay,
           let input = await planInputs(in: next...next, preloadedSeries: series, preloadedAssignments: allAssignments,
                                        window: window).first {
            guard scope == .day, anchor == today, self.range == currentRange else { return }
            eveningEntry = EveningEntry(day: next, freeMinutes: max(0, input.freeMinutes),
                                        leftCount: leftFromToday.count)
        } else {
            eveningEntry = nil
        }
    }

    func undoMove() async {
        guard let move = lastMove else { return }
        lastMove = nil
        await undo(move)
    }

    /// Takes a move back: created blocks are deleted, moved blocks go to their former start, the task to its former day.
    func undo(_ move: DayMove) async {
        await undoWithoutReload(move)
        await reload()
    }

    func undoWithoutReload(_ move: DayMove) async {
        for id in move.createdBlockIDs {
            guard let block = calendarStore.event(id: id) else { continue }
            try? calendarStore.deleteBlock(id: block.id, expectedVersion: block.version)
        }
        for (id, start) in move.blocks {
            guard let block = calendarStore.event(id: id) else { continue }
            try? blocks.moveBlock(block, to: start)
        }
        if let previous = move.previousDay { planStore.restore(move.taskID, to: previous) } else { planStore.unassign(move.taskID) }
    }

    func clearMoveUndo() {
        lastMove = nil
    }

    // MARK: Duplicating blocks (mockup DU1)

    /// Where "Duplizieren" puts a copy (minutes of the block's day): the next free stretch after the
    /// original (with the buffer); the duration is the time still open, or the default duration when the
    /// estimate is already planned (user rule 2026-11-18).
    func duplicateTarget(for block: CalendarEvent) -> Range<Int>? {
        guard let task = linkedTask(eventID: block.id) else { return nil }
        let day = PlanDay(date: block.start, calendar: calendar)
        guard let input = days.first(where: { $0.day == day })?.planInput else { return nil }
        let dayStart = day.startDate(in: calendar)
        let remaining = effortMinutes(of: task, on: day).map { $0 - blockedMinutes(of: task.id, on: day) } ?? 0
        let length = remaining >= 15 ? suggestedBlockMinutes(for: task, on: day) : settings.defaultTaskMinutes
        return nextFreeSlot(input, after: minutes(block.end, from: dayStart), minutes: length,
                            fromMinutes: day == today ? minutes(now(), from: dayStart) : nil)
    }

    /// Recheck the displayed slot against the current calendar before committing the copy.
    func duplicateBlock(_ block: CalendarEvent, target: Range<Int>) async throws {
        await reload()
        guard let task = linkedTask(eventID: block.id), let current = event(id: block.id),
              current.start == block.start, current.end == block.end, current.url == block.url,
              canEditAsBlock(current) else {
            throw TaskWriteError.failed(String(localized: "Der Zeitblock oder seine Aufgabe ist nicht mehr verfügbar oder wurde geändert."))
        }
        guard duplicateTarget(for: current) == target else {
            throw TaskWriteError.failed(String(localized: "Der angezeigte Zeitraum ist nicht mehr verfügbar. Prüfe den freien Platz und versuche es erneut."))
        }
        let dayStart = PlanDay(date: block.start, calendar: calendar).startDate(in: calendar)
        // The copy inherits the alarms of the original, also an empty list (a block without an alarm stays without one, whatever
        // the default for time blocks says). Fixed moments are left out: on a copy at another time they make no sense.
        let inheritedAlarms = calendarStore.alarms(ofEvent: block.id).filter { offset in
            if case .absolute = offset { return false }
            return true
        }
        do {
            lastDuplicate = try blocks.createBlock(for: task, start: dayStart.addingTimeInterval(TimeInterval(target.lowerBound * 60)),
                                                   minutes: target.count, alarms: inheritedAlarms)
        } catch {
            let reason = TaskListModel.message(for: error)
            throw TaskWriteError.failed(String(localized: "Die Kopie konnte nicht gesichert werden. \(reason)"))
        }
        await reload()
    }

    func undoDuplicate() async {
        guard let copy = lastDuplicate else { return }
        lastDuplicate = nil
        await deleteBlock(copy)
    }

    func clearDuplicateUndo() {
        lastDuplicate = nil
    }

    /// Deletes a block; the task keeps its planned day.
    @discardableResult
    func deleteBlock(_ block: CalendarEvent) async -> Bool {
        let deleted: Bool
        do {
            try calendarStore.deleteBlock(id: block.id, expectedVersion: block.version)
            deleted = true
        } catch {
            lastError = TaskListModel.message(for: error)
            deleted = false
        }
        await reload()
        return deleted
    }

    /// Free stretches of the day for dropping tasks (today from now on), around events, blocks, lunch and buffer.
    func gaps(for plan: DayPlan) -> [Range<Int>] {
        guard let wallHours = workHours(on: plan.day) else { return [] }
        let hours = elapsedWorkHours(wallHours, on: plan.day)
        let busy = busyIntervals(events: plan.events + plan.blocks, on: plan.day, calendar: calendar, excluding: [])
            + plan.travel.map(\.range)
        let lunch = elapsedLunch(on: plan.day)
        let from = plan.day == today ? minutes(now(), from: plan.day.startDate(in: calendar)) : nil
        return freeGaps(hours: hours, busy: busy, lunch: lunch, buffer: settings.bufferMinutes, from: from)
    }

    func elapsedWorkHours(_ hours: WorkHours, on day: PlanDay) -> WorkHours {
        WorkHours(
            startMinutes: day.elapsedMinutes(forWallMinutes: hours.startMinutes, calendar: calendar),
            endMinutes: day.elapsedMinutes(forWallMinutes: hours.endMinutes, calendar: calendar)
        )
    }

    func elapsedRange(_ range: Range<Int>, on day: PlanDay) -> Range<Int>? {
        let start = day.elapsedMinutes(forWallMinutes: range.lowerBound, calendar: calendar)
        let end = day.elapsedMinutes(forWallMinutes: range.upperBound, calendar: calendar)
        return start < end ? start..<end : nil
    }

    func dayLength(_ day: PlanDay) -> Int {
        Int(day.adding(days: 1, calendar: calendar).startDate(in: calendar).timeIntervalSince(day.startDate(in: calendar)) / 60)
    }

    // MARK: Events in all calendars (design §13.10)

    var writableCalendars: [ListInfo] { calendarStore.writableCalendars() }

    func calendarTitle(_ id: String) -> String? {
        calendarStore.eventCalendars().first { $0.id == id }?.title
    }

    enum Overlap: Equatable {
        case none
        case one(String)
        case several(Int)

        var fitText: String {
            switch self {
            case .none: String(localized: "passt in die freie Zeit")
            case .one(let title): String(localized: "überschneidet „\(title)“")
            case .several(let count): String(localized: "überschneidet \(count) Termine")
            }
        }
    }

    /// Timed events that overlap the given time, for "passt in die freie Zeit" or "überschneidet …".
    func overlap(start: Date, end: Date, excluding eventID: String?) -> Overlap {
        let interval = DateInterval(start: start, end: max(start, end))
        let overlapping = calendarStore.events(in: interval, calendarIDs: nil)
            .filter { !$0.isAllDay && $0.id != eventID && $0.start < end && $0.end > start }
        switch overlapping.count {
        case 0: return .none
        case 1: return .one(overlapping[0].title)
        default: return .several(overlapping.count)
        }
    }

    func newBlockWarning(start: Date, end: Date) -> String? {
        let conflict = overlap(start: start, end: end, excluding: nil)
        return conflict == .none ? nil : conflict.fitText
    }

    /// The alarms of an event (one occurrence for a series), shown in the event editor.
    func alarms(ofEvent id: String) -> [ReminderOffset] { calendarStore.alarms(ofEvent: id) }

    /// The reminders a new event starts with in the editor ("Termine" in the default reminders).
    func defaultEventReminders(isAllDay: Bool) -> [ReminderOffset] {
        settings.reminderDefaults.offsets(for: .event, isAllDay: isAllDay)
    }

    /// New events go to the plan calendar unless the user picks another one.
    var defaultEventCalendarID: String? { calendarStore.planCalendar(id: settings.planCalendarID)?.id }

    @discardableResult
    func containsCopy(_ draft: EventDraft) -> Bool {
        let interval = DateInterval(start: draft.start, duration: 60)
        return calendarStore.events(in: interval, calendarIDs: [draft.calendarID]).contains {
            $0.start == draft.start && $0.end == draft.end && $0.title == draft.title && !$0.isCancelled
        }
    }

    var importCalendars: [ListInfo] {
        guard calendarStore.calendarAccessState == .fullAccess else { return [] }
        return writableCalendars.filter(\.isWritable)
    }

    /// The preview can be stale. Keep both reads and the write on the main actor without a suspension point.
    func importEvent(_ draft: EventDraft) async throws -> CalendarEvent? {
        guard importCalendars.contains(where: { $0.id == draft.calendarID }), !containsCopy(draft) else { return nil }
        let created = try calendarStore.createEvent(draft)
        await reload()
        return created
    }

    func createEvent(_ draft: EventDraft) async -> CalendarEvent? {
        var created: CalendarEvent?
        do {
            created = try calendarStore.createEvent(draft)
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
        return created
    }

    func updateEvent(_ event: CalendarEvent, with draft: EventDraft, span: EventSpan) async {
        do {
            _ = try calendarStore.updateEvent(id: event.id, with: draft, span: span, expectedVersion: event.version)
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
    }

    func deleteEvent(_ event: CalendarEvent, span: EventSpan) async {
        do {
            try calendarStore.deleteEvent(id: event.id, span: span, expectedVersion: event.version)
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
    }

    // MARK: Events for the assistant (issue #118): errors go back to the model instead of `lastError`.

    var eventCalendars: [ListInfo] { calendarStore.eventCalendars() }

    func event(id: String) -> CalendarEvent? { calendarStore.event(id: id) }

    func createEventReportingErrors(_ draft: EventDraft) async throws -> CalendarEvent {
        let created = try calendarStore.createEvent(draft)
        await reload()
        return created
    }

    func updateEventReportingErrors(_ event: CalendarEvent, with draft: EventDraft, span: EventSpan) async throws -> CalendarEvent {
        let updated = try calendarStore.updateEvent(id: event.id, with: draft, span: span, expectedVersion: event.version)
        await reload()
        return updated
    }

    func deleteEventReportingErrors(_ event: CalendarEvent, span: EventSpan) async throws {
        try calendarStore.deleteEvent(id: event.id, span: span, expectedVersion: event.version)
        await reload()
    }

    /// "Getrennt anzeigen": undoes the merges into this event, so its copies appear again.
    func showSeparately(_ event: CalendarEvent) async {
        for suggestion in appliedMerges[event.id] ?? [] {
            marks.decide(suggestion, merge: false, always: false)
        }
        await reload()
    }

    func cancelBlockDecision() {
        pendingBlockDecision = nil
    }

    func unassign(_ id: TaskID) async {
        planStore.unassign(id)
        await reload()
    }

    func setDayOverride(_ value: DayOverride?, on day: PlanDay) {
        planStore.setOverride(value, on: day)
    }

    /// The day an "Einplanen" option stands for, using the same rules as rescheduling.
    func planDay(for option: RescheduleOption) -> PlanDay {
        PlanDay(rescheduled(nil, option: option, now: now(), calendar: calendar))
    }

    func workHours(on day: PlanDay) -> WorkHours? {
        TagwerkCore.workHours(on: day, schedule: settings.weekSchedule, overrides: planStore.overrides(in: day...day),
                              calendar: calendar)
    }

    func clearError() {
        lastError = nil
    }

}
