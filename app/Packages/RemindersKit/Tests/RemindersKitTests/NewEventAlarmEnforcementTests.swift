import EventKit
import Foundation
import Testing
import TagwerkCore
@testable import RemindersKit

/// Events and blocks that Tagwerk creates carry exactly Tagwerk's alarm list: the default alert of the Calendar settings
/// that iOS adds while saving is removed again (issue #358). No store access, nothing is saved.
struct NewEventAlarmEnforcementTests {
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
        event.title = "Focus block"
        event.startDate = date(20, 10)
        event.endDate = date(20, 11)
        event.isAllDay = isAllDay
        return event
    }

    private func relativeOffsets(of event: EKEvent) -> [TimeInterval] {
        (event.alarms ?? []).map(\.relativeOffset).sorted()
    }

    @Test func enforce_removesTheExtraDefaultAlertAndKeepsTheDesiredOne() {
        let event = makeEvent()
        event.addAlarm(EKAlarm(relativeOffset: -15 * 60))
        event.addAlarm(EKAlarm(relativeOffset: -30 * 60))
        let changed = EventKitGateway.enforceAlarms([.before(amount: 15, unit: .minutes)], on: event, calendar: calendar)
        #expect(changed)
        #expect(relativeOffsets(of: event) == [-15 * 60])
    }

    @Test func enforce_emptyList_removesTheDefaultAlert() {
        let event = makeEvent()
        event.addAlarm(EKAlarm(relativeOffset: -30 * 60))
        let changed = EventKitGateway.enforceAlarms([], on: event, calendar: calendar)
        #expect(changed)
        #expect((event.alarms ?? []).isEmpty)
    }

    @Test func enforce_addsAMissingDesiredAlarm() {
        let event = makeEvent()
        event.addAlarm(EKAlarm(relativeOffset: -30 * 60))
        let changed = EventKitGateway.enforceAlarms([.before(amount: 1, unit: .hours)], on: event, calendar: calendar)
        #expect(changed)
        #expect(relativeOffsets(of: event) == [-3600])
    }

    @Test func enforce_matchingAlarms_reportNoChange() {
        let event = makeEvent()
        event.addAlarm(EKAlarm(relativeOffset: -15 * 60))
        event.addAlarm(EKAlarm(relativeOffset: -86_400))
        let desired: [ReminderOffset] = [.before(amount: 15, unit: .minutes), .before(amount: 1, unit: .days)]
        let before = event.alarms
        #expect(!EventKitGateway.enforceAlarms(desired, on: event, calendar: calendar))
        #expect(event.alarms == before)
    }

    @Test func enforce_emptyListWithoutAlarms_reportsNoChange() {
        let event = makeEvent()
        #expect(!EventKitGateway.enforceAlarms([], on: event, calendar: calendar))
        #expect((event.alarms ?? []).isEmpty)
    }

    @Test func enforce_removesDuplicatesOfADesiredAlarm() {
        let event = makeEvent()
        event.addAlarm(EKAlarm(relativeOffset: -15 * 60))
        event.addAlarm(EKAlarm(relativeOffset: -15 * 60))
        let changed = EventKitGateway.enforceAlarms([.before(amount: 15, unit: .minutes)], on: event, calendar: calendar)
        #expect(changed)
        #expect(relativeOffsets(of: event) == [-15 * 60])
    }

    @Test func enforce_duplicateDesiredEntries_doNotCreateDuplicateAlarms() {
        let event = makeEvent()
        let desired: [ReminderOffset] = [.before(amount: 15, unit: .minutes), .before(amount: 15, unit: .minutes)]
        #expect(EventKitGateway.enforceAlarms(desired, on: event, calendar: calendar))
        #expect(relativeOffsets(of: event) == [-15 * 60])
        #expect(!EventKitGateway.enforceAlarms(desired, on: event, calendar: calendar))
    }

    @Test func enforce_removesLocationAndLateAlarmsOfANewEvent() {
        let event = makeEvent()
        let location = EKAlarm()
        location.structuredLocation = EKStructuredLocation(title: "Office")
        event.addAlarm(location)
        event.addAlarm(EKAlarm(relativeOffset: 600))
        #expect(EventKitGateway.enforceAlarms([], on: event, calendar: calendar))
        #expect((event.alarms ?? []).isEmpty)
    }

    @Test func enforce_keepsAMatchingAbsoluteAlarm() {
        let event = makeEvent()
        let moment = date(19, 9)
        event.addAlarm(EKAlarm(absoluteDate: moment))
        event.addAlarm(EKAlarm(relativeOffset: -30 * 60))
        #expect(EventKitGateway.enforceAlarms([.absolute(moment)], on: event, calendar: calendar))
        #expect((event.alarms ?? []).map(\.absoluteDate) == [moment])
    }

    @Test func enforce_allDayEvent_replacesTheDefaultAlertByTheDesiredOne() {
        let event = makeEvent(isAllDay: true)
        event.addAlarm(EKAlarm(relativeOffset: -30 * 60))
        let desired: [ReminderOffset] = [.before(amount: 1, unit: .days)]
        #expect(EventKitGateway.enforceAlarms(desired, on: event, calendar: calendar))
        #expect(EventKitGateway.offsets(of: event.alarms, anchor: event.startDate, isAllDay: true) == desired)
        #expect(!EventKitGateway.enforceAlarms(desired, on: event, calendar: calendar))
    }
}
