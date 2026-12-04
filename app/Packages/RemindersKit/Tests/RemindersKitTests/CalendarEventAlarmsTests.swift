import EventKit
import Foundation
import Testing
import TagwerkCore
@testable import RemindersKit

/// The alarms a `CalendarEvent` carries when the gateway reads an `EKEvent` (no store access, nothing is saved).
struct CalendarEventAlarmsTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    private func makeEvent(isAllDay: Bool = false) -> EKEvent {
        let event = EKEvent(eventStore: EKEventStore())
        event.title = "Dentist"
        event.startDate = date(20, 10)
        event.endDate = date(20, 11)
        event.isAllDay = isAllDay
        return event
    }

    @Test func calendarEvent_mapsRelativeAlarms() {
        let event = makeEvent()
        event.addAlarm(EKAlarm(relativeOffset: -15 * 60))
        event.addAlarm(EKAlarm(relativeOffset: -86_400))
        let read = EventKitGateway.calendarEvent(event)
        #expect(Set(read.alarms) == [.before(amount: 15, unit: .minutes), .before(amount: 1, unit: .days)])
        #expect(read.alarms == EventKitGateway.offsets(of: event.alarms, anchor: event.startDate, isAllDay: false))
    }

    @Test func calendarEvent_skipsLocationAlarmsAndAlarmsAfterTheStart() {
        let event = makeEvent()
        let location = EKAlarm()
        location.structuredLocation = EKStructuredLocation(title: "Office")
        event.addAlarm(location)
        event.addAlarm(EKAlarm(relativeOffset: 600))
        event.addAlarm(EKAlarm(relativeOffset: -3600))
        #expect(EventKitGateway.calendarEvent(event).alarms == [.before(amount: 1, unit: .hours)])
    }

    @Test func calendarEvent_withoutAlarms_readsNoAlarmList() {
        #expect(EventKitGateway.calendarEvent(makeEvent()).alarms.isEmpty)
    }
}
