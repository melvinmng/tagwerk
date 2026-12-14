import Foundation
import RemindersKit
import TagwerkCore

/// The drafts and states of `-TagwerkUITestProbe <name>`: they are placed relative to today of the planning model, so every run
/// shows the same screen on every day. Only the UI test mode reads them.
@MainActor
enum EventProbeScenario {
    /// The launch for `name`; `nil` for a name that is not known.
    static func launch(named name: String, planning: PlanningModel) -> EventProbeLaunch? {
        switch name {
        case "displaced": draft(planning, daysAhead: 1, hour: 14, minute: 0, minutes: 60)
        case "deadline": draft(planning, daysAhead: 3, hour: 10, minute: 30, minutes: 60)
        case "free": draft(planning, daysAhead: 1, hour: 15, minute: 30, minutes: 30)
        case "noAlternative":
            // Overlaps the demo block but exceeds every uninterrupted stretch of working time.
            draft(planning, daysAhead: 1, hour: 14, minute: 0, minutes: 540)
        case "capped": draft(planning, daysAhead: 10, hour: 10, minute: 0, minutes: 60)
        case "far": draft(planning, daysAhead: 30, hour: 10, minute: 0, minutes: 60)
        case "dayOff": dayOff(planning)
        case "unavailable": draft(planning, daysAhead: 1, hour: 14, minute: 0, minutes: 60, calendarAccess: { .denied })
        case "writeFailure":
            draft(planning, daysAhead: 1, hour: 14, minute: 0, minutes: 60, write: { _ in throw TaskWriteError.failed("Der Kalender hat den Termin abgelehnt.") })
        default: nil
        }
    }

    private static func draft(_ planning: PlanningModel, daysAhead: Int, hour: Int, minute: Int, minutes: Int,
                              calendarAccess: (@MainActor () -> AccessState)? = nil,
                              write: (@MainActor (EventDraft) async throws -> CalendarEvent)? = nil) -> EventProbeLaunch {
        let day = planning.today.adding(days: daysAhead, calendar: planning.calendar)
        return launch(planning, on: day, hour: hour, minute: minute, minutes: minutes, calendarAccess: calendarAccess, write: write)
    }

    private static func launch(_ planning: PlanningModel, on day: PlanDay, hour: Int, minute: Int, minutes: Int,
                               calendarAccess: (@MainActor () -> AccessState)?,
                               write: (@MainActor (EventDraft) async throws -> CalendarEvent)?) -> EventProbeLaunch {
        let calendar = planning.calendar
        let first = day.startDate(in: calendar)
        let start = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: first) ?? first
        var draft = planning.newEventDraft(on: day)
        draft.title = "Zahnarzt"
        draft.start = start
        draft.end = start.addingTimeInterval(TimeInterval(minutes * 60))
        return EventProbeLaunch(draft: draft, calendarAccess: calendarAccess, write: write)
    }

    /// The first day from the third on without working hours, at ten o'clock.
    private static func dayOff(_ planning: PlanningModel) -> EventProbeLaunch {
        let offset = (2...14).first { planning.workHours(on: planning.today.adding(days: $0, calendar: planning.calendar)) == nil } ?? 2
        return draft(planning, daysAhead: offset, hour: 10, minute: 0, minutes: 60)
    }
}
