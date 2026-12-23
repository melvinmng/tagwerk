import Foundation
import TagwerkCore

/// Visible bounds of an event. Calendar all-day ranges exclude their end date, but the
/// end of a timed event belongs to the displayed interval even when it falls at midnight.
struct EventScheduleText {
    let date: String
    let time: String

    init(start: Date, end: Date, allDay: Bool, calendar: Calendar) {
        let locale = calendar.locale ?? .current
        let dateStyle = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated).day().month(.abbreviated).year()
        let first = start.formatted(dateStyle)
        if allDay {
            let last = max(start, calendar.date(byAdding: .day, value: -1, to: end) ?? start)
            date = calendar.isDate(start, inSameDayAs: last)
                ? first
                : String(localized: "\(first) bis \(last.formatted(dateStyle))")
            time = String(localized: "Ganztägig")
        } else {
            let from = DateText.time(start, calendar: calendar, locale: locale)
            let to = DateText.time(end, calendar: calendar, locale: locale)
            if calendar.isDate(start, inSameDayAs: end) {
                date = first
                time = String(localized: "\(from)–\(to)")
            } else {
                date = "\(first) · \(from)"
                let destination = "\(end.formatted(dateStyle)) · \(to)"
                time = String(localized: "bis \(destination)")
            }
        }
    }
}
