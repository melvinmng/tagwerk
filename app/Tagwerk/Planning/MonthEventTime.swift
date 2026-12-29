import Foundation
import TagwerkCore

/// Both dates matter because the same event can appear on either side of midnight.
struct MonthEventTime {
    let start: String
    let end: String
    let spansDays: Bool

    init?(_ event: CalendarEvent, calendar: Calendar) {
        guard !event.isAllDay else { return nil }
        let locale = calendar.locale ?? .current
        spansDays = !calendar.isDate(event.start, inSameDayAs: event.end)
        if spansDays {
            var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .day().month(.abbreviated).hour().minute()
            if !calendar.isDate(event.start, equalTo: event.end, toGranularity: .year) {
                style = style.year()
            }
            start = event.start.formatted(style)
            end = event.end.formatted(style)
        } else {
            start = DateText.time(event.start, calendar: calendar, locale: locale)
            end = DateText.time(event.end, calendar: calendar, locale: locale)
        }
    }
}
