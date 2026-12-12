import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The day plan pipeline with events that exist in memory only (event probe, strand S2).
@MainActor
struct EventProbePipelineTests {
    /// An event that is not stored anywhere, like the probe makes it.
    private func hypothetical(_ title: String = "Zahnarzt", from start: Date, minutes: Int = 60, calendarID: String = "plan",
                              location: String? = nil) -> CalendarEvent {
        var event = CalendarEvent(id: "tagwerk-probe:test", externalID: nil, calendarID: calendarID, title: title, start: start,
                                  end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: false, url: nil,
                                  isBusy: true, version: "probe")
        event.location = location
        return event
    }

    // MARK: Parameters

    @Test func emptyParameters_changeNothing() async throws {
        let tasks = [
            ProbeHarness.task("Fahrrad"),
            ProbeHarness.task("Abgabe", due: DueDate(year: 2026, month: 11, day: 20), priority: .p1, estimate: 120),
        ]
        let harness = try ProbeHarness(tasks: tasks)
        harness.store("Seminar", from: harness.at(18, 14))
        harness.store("Teamtreffen", from: harness.at(19, 9, 30), minutes: 90)
        harness.store("Fahrrad", from: harness.at(20, 15))
        let model = await harness.makeModel()
        let range = harness.today...harness.planDay(12, 1)
        let plain = await model.dayPlans(in: range)
        let explicit = await model.dayPlans(in: range, hypothetical: [], extraTravelOverrides: [])
        #expect(plain == explicit)
        #expect(plain.count == 14)
    }

    @Test func hypotheticalEvent_appearsInItsDay() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let before = await model.dayPlans(in: harness.today...harness.planDay(11, 20))
        let event = hypothetical(from: harness.at(19, 14))
        let after = await model.dayPlans(in: harness.today...harness.planDay(11, 20), hypothetical: [event])
        let tomorrowBefore = try #require(before.first { $0.day == harness.planDay(11, 19) })
        let tomorrowAfter = try #require(after.first { $0.day == harness.planDay(11, 19) })
        #expect(tomorrowBefore.events.isEmpty)
        #expect(tomorrowAfter.events.map(\.id) == [event.id])
        // As for a stored event: 60 minutes of the free time are gone (no buffer in this setup).
        #expect(tomorrowBefore.capacity.freeMinutes - tomorrowAfter.capacity.freeMinutes == 60)
        let otherDays = zip(before, after).filter { $0.0.day != harness.planDay(11, 19) }
        #expect(otherDays.allSatisfy { $0.0 == $0.1 })
    }

    @Test func hypotheticalEvent_isNotStored() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let shown = model.days
        _ = await model.dayPlans(in: harness.today...harness.planDay(11, 25), hypothetical: [hypothetical(from: harness.at(19, 14))])
        #expect(harness.calendarStore.storedEvents.isEmpty)
        #expect(harness.calendarStore.writes.isEmpty)
        #expect(model.days == shown)
    }

    @Test func hypotheticalEvent_inAnUnreadCalendar_isNotSeen() async throws {
        let harness = try ProbeHarness()
        harness.settings.selectedCalendarIDs = ["work"]
        let model = await harness.makeModel()
        let plans = await model.dayPlans(in: harness.today...harness.planDay(11, 20),
                                         hypothetical: [hypothetical(from: harness.at(19, 14), calendarID: "private")])
        #expect(plans.flatMap(\.events).isEmpty)
    }

    @Test func hypotheticalEvent_withTheTitleOfATask_becomesABlock() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Fahrrad")])
        let model = await harness.makeModel()
        let event = hypothetical("Fahrrad", from: harness.at(19, 14))
        let plans = await model.dayPlans(in: harness.today...harness.planDay(11, 20), hypothetical: [event])
        let tomorrow = try #require(plans.first { $0.day == harness.planDay(11, 19) })
        #expect(tomorrow.blocks.map(\.id) == [event.id])
        #expect(tomorrow.links[event.id] == TaskID(source: .local, rawValue: "Fahrrad"))
        #expect(tomorrow.events.isEmpty)
    }

    @Test func hypotheticalEvent_inADeadlineCalendar_isADeadline() async throws {
        let harness = try ProbeHarness()
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        let model = await harness.makeModel()
        let event = hypothetical("Abgabe", from: harness.at(19, 10), calendarID: "deadlines")
        let plans = await model.dayPlans(in: harness.today...harness.planDay(11, 20), hypothetical: [event])
        let tomorrow = try #require(plans.first { $0.day == harness.planDay(11, 19) })
        let deadline = try #require(tomorrow.deadlines.first)
        #expect(deadline.eventID == event.id)
        #expect(deadline.kind == .deadlineCalendar)
    }

    @Test func extraTravelOverride_addsATravelBlock() async throws {
        let harness = try ProbeHarness(travel: true)
        let model = await harness.makeModel()
        let event = hypothetical(from: harness.at(19, 14), location: "Praxis, Berlin")
        let override = TravelOverride(eventKey: event.id, seriesFrom: nil, mode: .fixed(minutes: 20))
        let plans = await model.dayPlans(in: harness.today...harness.planDay(11, 20), hypothetical: [event],
                                         extraTravelOverrides: [override])
        let tomorrow = try #require(plans.first { $0.day == harness.planDay(11, 19) })
        // 14:00 is minute 840 of the day: the trip fills 820..<840.
        #expect(tomorrow.capacityInput.travelIntervals == [820..<840])
        #expect(TravelOverrideStore(context: harness.container.mainContext).all().isEmpty)
        #expect(harness.estimator.tripCalls.isEmpty)
    }

    @Test func extraTravelOverride_isForgottenAfterTheCall() async throws {
        let harness = try ProbeHarness(travel: true)
        let model = await harness.makeModel()
        let event = hypothetical(from: harness.at(19, 14), location: "Praxis, Berlin")
        let override = TravelOverride(eventKey: event.id, seriesFrom: nil, mode: .fixed(minutes: 20))
        _ = await model.dayPlans(in: harness.today...harness.planDay(11, 20), hypothetical: [event],
                                 extraTravelOverrides: [override])
        let plans = await model.dayPlans(in: harness.today...harness.planDay(11, 20), hypothetical: [event])
        let tomorrow = try #require(plans.first { $0.day == harness.planDay(11, 19) })
        #expect(tomorrow.capacityInput.travelIntervals.isEmpty)
    }

    // MARK: A part of the days (assumption A11)

    @Test func subrangePlans_equalTheSliceOfTheFullRange() async throws {
        let tasks = [
            ProbeHarness.task("Fahrrad"),
            ProbeHarness.task("Abgabe", due: DueDate(year: 2026, month: 11, day: 27), priority: .p1, estimate: 240),
            ProbeHarness.task("Bericht", due: DueDate(year: 2026, month: 11, day: 24), estimate: 90),
        ]
        let harness = try ProbeHarness(tasks: tasks, travel: true)
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        harness.store("Klausur", from: harness.at(23, 10), minutes: 120, calendarID: "deadlines")
        for offset in 0..<21 {
            let day = harness.today.adding(days: offset, calendar: harness.calendar).startDate(in: harness.calendar)
            harness.store("Termin \(offset)", from: day.addingTimeInterval(11 * 3600), minutes: 45,
                          location: offset.isMultiple(of: 3) ? "Büro, Berlin" : nil)
        }
        harness.store("Fahrrad", from: harness.at(20, 15))
        harness.store("Fahrrad", from: harness.at(24, 9))
        let model = await harness.makeModel()
        let full = await model.dayPlans(in: harness.today...harness.today.adding(days: 20, calendar: harness.calendar))
        let part = harness.planDay(11, 22)...harness.planDay(11, 24)
        let sub = await model.dayPlans(in: part)
        let slice = full.filter { part.contains($0.day) }
        #expect(sub.count == 3)
        #expect(sub == slice)
    }
}
