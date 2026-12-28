import Foundation
import RemindersKit
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct EventTemplateTests {
    @Test func recurringInvitationCreatesOnlyAnIndependentDraftUntilSaved() async throws {
        let task = ProbeHarness.task("Prepare slides")
        let harness = try ProbeHarness(tasks: [task])
        let reminder = ReminderOffset.before(amount: 15, unit: .minutes)
        harness.settings.reminderDefaults = ReminderDefaults(timed: [.event: [reminder]])
        var source = CalendarEvent(id: "series|123", externalID: "external", calendarID: "work", title: "Presentation",
                                   start: harness.at(18, 15), end: harness.at(18, 15, 45), isAllDay: false,
                                   url: URL(string: "https://example.org/meeting"), isBusy: true, version: "original")
        source.location = "Room 3"
        source.notes = "Private agenda"
        source.isRecurring = true
        source.isInvitation = true
        source.isEditable = false
        source.attendeeNames = ["Alex"]
        source.alarms = [.before(amount: 2, unit: .hours)]
        harness.calendarStore.storedEvents = [source]
        harness.calendarStore.alarmsByEvent[source.id] = source.alarms
        harness.blocks.links.link(eventID: source.id, to: task.id)
        let model = await harness.makeModel()
        model.deadlineMarks.link(source, toDeadline: "event:review", title: "Review", until: harness.at(21, 12), series: false)

        var draft = model.newEventDraft(on: harness.today, template: source)
        #expect(draft == EventDraft(title: "Presentation", start: harness.at(18, 11), end: harness.at(18, 11, 45),
                                    isAllDay: false, calendarID: "plan", notes: nil, location: "Room 3", url: nil,
                                    alarms: [reminder]))
        draft.moveStart(to: harness.at(19, 23, 45))
        #expect(draft.end == harness.at(20, 0, 30))
        #expect(harness.calendarStore.writes.isEmpty)
        #expect(harness.calendarStore.storedEvents == [source])

        // Reload both dates so link resolution also runs for the saved event.
        model.scope = .week
        let created = try await model.createEventReportingErrors(draft)
        #expect(harness.calendarStore.writes == [.createEvent])
        #expect(harness.calendarStore.storedEvents.count == 2)
        #expect(harness.calendarStore.event(id: source.id) == source)
        #expect(harness.blocks.links.manualLinks() == [source.id: task.id])
        #expect(model.linkedTask(eventID: source.id)?.id == task.id)
        #expect(model.deadlineMarks.preparationTarget(for: source)?.deadlineKey == "event:review")
        #expect(created.id != source.id)
        #expect(created.externalID == nil)
        #expect(!created.isRecurring && !created.isInvitation && created.attendeeNames.isEmpty)
        #expect(created.start == draft.start && created.end == draft.end)
        #expect(created.alarms == [reminder])
        #expect(model.linkedTask(eventID: created.id) == nil)
        #expect(model.deadlineMarks.preparationTarget(for: created) == nil)
    }

    @Test func allDayDurationCountsCalendarDaysAcrossBothClockChanges() async throws {
        let harness = try ProbeHarness()
        let reminder = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
        harness.settings.reminderDefaults = ReminderDefaults(allDay: [.event: [reminder]])
        // Two days across the spring change last 47 hours. Across the autumn change they last 49.
        let source = harness.store("Conference", from: harness.date(3, 28, 0), minutes: 47 * 60, isAllDay: true)
        let model = await harness.makeModel()
        let draft = model.newEventDraft(on: harness.planDay(10, 24), template: source)
        #expect(draft.isAllDay)
        #expect(draft.start == harness.date(10, 24, 0))
        #expect(draft.end == harness.date(10, 26, 0))
        #expect(draft.alarms == [reminder])
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func midnightEndStaysTimedAndMissingCalendarLeavesTheTargetOpen() async throws {
        let harness = try ProbeHarness()
        let source = harness.store("Night shift", from: harness.at(18, 23, 30), minutes: 30)
        harness.calendarStore.calendars = []
        let model = await harness.makeModel()
        var draft = model.newEventDraft(on: harness.today, template: source)
        #expect(draft.calendarID.isEmpty)
        #expect(draft.alarms == [])
        #expect(!draft.isAllDay)
        draft.moveStart(to: harness.at(19, 23, 30))
        #expect(draft.end == harness.at(20, 0))
        #expect(harness.calendarStore.writes.isEmpty)
    }
}
