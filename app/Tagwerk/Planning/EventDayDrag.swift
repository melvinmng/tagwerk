import Foundation
import Observation
import TagwerkCore

/// A held appointment has one owner for the entire gesture. Its destination is a read-only day page
/// until the drop, so switching days never removes the view that owns the long-press recognizer.
@MainActor
@Observable
final class EventDayDrag {
    struct Page {
        let plan: DayPlan
        let extras: DayPageExtras
        let offset: Int
        /// The row at the original wall time on this day, measured in elapsed minutes since midnight.
        let reference: Int
    }

    let model: PlanningModel
    let entry: DayEntry
    let origin: PlanDay
    let original: Range<Int>
    /// Initial top of the card relative to the visible grid. Summary cards and work hours differ by day.
    let startY: CGFloat
    let viewportHeight: CGFloat
    var delta: CGFloat = 0
    private(set) var page: Page?
    private(set) var choosingDay = false
    private(set) var isHeld = true
    private(set) var scrollDirection = 0
    private(set) var scrollDistance: CGFloat = 0
    @ObservationIgnored private var navigation: Task<Void, Never>?
    @ObservationIgnored private var activeEdge: HoldMoveState.Edge = .none

    init(model: PlanningModel, entry: DayEntry, origin: PlanDay, original: Range<Int>, startY: CGFloat,
         viewportHeight: CGFloat) {
        self.model = model
        self.entry = entry
        self.origin = origin
        self.original = original
        self.startY = startY
        self.viewportHeight = viewportHeight
    }

    var offset: Int { page?.offset ?? 0 }
    var day: PlanDay { page?.plan.day ?? origin }
    var weekStart: Int { offset - (day.weekday(in: model.calendar) + 5) % 7 }
    var reference: Int { page?.reference ?? original.lowerBound }

    /// Keep a drop inside its day even when it is shorter than the source day.
    private func range(snapping: Bool) -> Range<Int> {
        let minutes = Int(((delta + scrollDistance) / TimelineGridMetrics.hourHeight * 60).rounded())
        let shift = snapping ? TimelineGridMetrics.snappedMoveDelta(from: reference, by: minutes) : minutes
        let projected = reference..<(reference + original.count)
        let canSpanMidnight = entry.calendarEvent.map { !model.canEditAsBlock($0) } ?? false
        return TimelineGridMetrics.movedRange(projected, by: shift, dayLength: day.dayLengthMinutes(in: model.calendar),
                                              canSpanMidnight: canSpanMidnight)
    }

    var targetRange: Range<Int> { range(snapping: true) }
    var minuteOffset: Int { targetRange.lowerBound - reference }

    var gridY: CGFloat { startY - scrollDistance }
    var dropY: CGFloat { gridY + CGFloat(minuteOffset) / 60 * TimelineGridMetrics.hourHeight }

    /// The gesture stays in screen coordinates. Move the time axis underneath it while the finger
    /// rests near the top or bottom. Align midnight with the same edges as the original grid.
    func scroll(by points: CGFloat) -> Bool {
        guard page != nil, isHeld, scrollDirection != 0 else { return false }
        let minutes = day.dayLengthMinutes(in: model.calendar)
        let midnight = startY - CGFloat(reference) / 60 * TimelineGridMetrics.hourHeight
        let lower = midnight - Self.stripHeight - TaskGripDrag.edgeMargin - TimelineCanvas.lineInset
        let upper = midnight + CGFloat(minutes) / 60 * TimelineGridMetrics.hourHeight - viewportHeight
        let next = scrollDistance + points * CGFloat(scrollDirection)
        let clamped = min(upper, max(lower, next))
        guard (clamped - scrollDistance) * CGFloat(scrollDirection) > 0 else { return false }
        scrollDistance = clamped
        return true
    }

    /// A copy for layout only. The stored occurrence, including its version, remains the write target.
    var displayEntry: DayEntry {
        guard case .event(var event, let taskID) = entry,
              let shifted = model.calendar.date(byAdding: .day, value: offset, to: event.start) else { return entry }
        let duration = event.end.timeIntervalSince(event.start)
        event.start = shifted.addingTimeInterval(TimeInterval((range(snapping: !isHeld).lowerBound - reference) * 60))
        event.end = event.start.addingTimeInterval(duration)
        return .event(event, taskID)
    }

    /// Snapshot the entire destination, including blocks, travel and event marks. Only publish a loaded
    /// page, and never let a slow read overwrite a newer choice or a cancelled drag.
    func show(offset: Int) async {
        guard !Task.isCancelled, isHeld, offset != self.offset, model.anchor == origin, model.scope == .day else { return }
        if offset == 0 {
            scrollDistance = 0
            page = nil
            model.titlePreviewStep = nil
            return
        }
        let calendar = model.calendar
        let target = origin.adding(days: offset, calendar: calendar)
        let plan: DayPlan
        let extras: DayPageExtras
        if let cached = model.neighbourPlans[target], let marks = model.neighbourExtras[target] {
            (plan, extras) = (cached, marks)
        } else if let loaded = await model.dayPage(target) {
            (plan, extras) = loaded
        } else { return }
        guard !Task.isCancelled, isHeld, model.anchor == origin, model.scope == .day else { return }
        let wallTime = origin.wallMinutes(forElapsedMinutes: original.lowerBound, calendar: calendar)
        let reference = target.elapsedMinutes(forWallMinutes: wallTime, calendar: calendar)
        page = Page(plan: plan, extras: extras, offset: offset, reference: reference)
        model.titlePreviewStep = offset
    }

    /// Reuse the edge chosen by the hold recognizer. Its translation includes any scrolling
    /// that already took place before the first destination appeared.
    func track(_ edge: HoldMoveState.Edge, sourceScroll: CGFloat = 0) {
        guard isHeld else { return }
        if case .weekday = edge {
            scrollDistance = 0
        } else if page == nil {
            scrollDistance = sourceScroll
        }
        guard edge != activeEdge else { return }
        navigation?.cancel()
        activeEdge = edge
        scrollDirection = edge.scrollDirection
        choosingDay = false
        switch edge {
        case .weekday(let index):
            choosingDay = true
            let offset = weekStart + index
            navigation = Task { [weak self] in await self?.show(offset: offset) }
        case .changeDay(let direction):
            navigation = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                while !Task.isCancelled, let self, self.isHeld {
                    await self.show(offset: self.offset + direction)
                    try? await Task.sleep(for: .milliseconds(850))
                }
            }
        case .crossing(let direction, _):
            // A diagonal pass to the side must not shift the time. A pause in
            // the band should still scroll even if UIKit sends no more points.
            navigation = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, self.isHeld else { return }
                self.scrollDirection = direction
            }
        case .scroll, .none:
            navigation = nil
        }
    }

    static let stripHeight = HoldMoveState.dayStripHeight
    static let stripInset: CGFloat = 16

    /// A recurring event keeps its preview until the user chooses the scope.
    func release() {
        isHeld = false
        scrollDirection = 0
        navigation?.cancel()
        navigation = nil
    }

    func cancel() {
        release()
        if page != nil { model.titlePreviewStep = nil }
        page = nil
    }
}

extension PlanningModel {
    /// Use the same calendar entries for the regular timeline and a drop destination.
    func gridEntries(for plan: DayPlan) -> [DayEntry] {
        var result: [DayEntry] = plan.events.filter { !$0.isAllDay }.map { .event($0, nil) }
        result += plan.blocks.map { .event($0, plan.links[$0.id]) }
        if !plan.capacity.isDayOff, let lunch = elapsedLunch(on: plan.day) {
            result.append(.lunch(day: plan.day, range: lunch))
        }
        return result
    }
}
