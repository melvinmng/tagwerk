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

    @Test func cancelledEventsDoNotEnterCapacityOrTaskLinks() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Report")])
        var meeting = harness.store("Meeting", from: harness.at(19, 9))
        var block = harness.store("Report", from: harness.at(19, 10))
        meeting.isCancelled = true
        block.isCancelled = true
        harness.calendarStore.storedEvents = [meeting, block]
        let model = await harness.makeModel()
        let day = harness.planDay(11, 19)
        var draft = hypothetical(from: harness.at(19, 14))
        draft.isCancelled = true
        let state = await model.dayPlansAndState(in: day...day, hypothetical: [draft])
        let plan = try #require(state.plans.first)
        #expect(plan.capacityInput.busyIntervals.isEmpty)
        #expect(plan.capacityInput.blockIntervals.isEmpty)
        #expect(plan.blocks.isEmpty)
        #expect(state.links.isEmpty)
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

    // MARK: Anchors (E2)

    @Test func timedDeadlinePrecedesAllDayAnchorOnTheSameDateInEitherOrder() async throws {
        let task = ProbeHarness.task("Report")
        let harness = try ProbeHarness(tasks: [task])
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        harness.store("all-day", title: task.title, from: harness.at(19, 0), minutes: 1440,
                      calendarID: "deadlines", isAllDay: true)
        harness.store("timed", title: task.title, from: harness.at(19, 10), calendarID: "deadlines")
        let model = await harness.makeModel()
        let day = harness.planDay(11, 19)
        let state = await model.dayPlansAndState(in: day...day)
        let deadlines = state.plans.flatMap(\.deadlines)
        #expect(deadlines.count == 2)
        #expect(state.links["all-day"] == task.id)
        #expect(state.links["timed"] == task.id)
        for order in [deadlines, Array(deadlines.reversed())] {
            let anchors = model.deadlineAnchors(for: order) { state.links[$0] }
            #expect(anchors[task.id] == DueDate(year: 2026, month: 11, day: 19, hour: 10))
        }
    }

    @Test func anchors_matchTheFormerPlannerFunction() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Bericht"), ProbeHarness.task("Vortrag")])
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        harness.store("bericht-spaet", title: "Bericht", from: harness.at(23, 10), calendarID: "deadlines")
        harness.store("bericht-frueh", title: "Bericht", from: harness.at(20, 12), calendarID: "deadlines")
        harness.store("Vortrag", from: harness.at(24, 9), calendarID: "deadlines")
        harness.store("Unbekannt", from: harness.at(24, 15), calendarID: "deadlines")
        let model = await harness.makeModel()
        model.scope = .month
        await model.reload()
        let anchors = model.deadlineAnchors(for: model.days.flatMap(\.deadlines)) { model.linkedTask(eventID: $0)?.id }
        let report = TaskID(source: .local, rawValue: "Bericht")
        let talk = TaskID(source: .local, rawValue: "Vortrag")
        #expect(Set(anchors.keys) == [report, talk])
        // The earlier deadline wins and keeps its time; a deadline without a linked task is no anchor.
        #expect(anchors[report]?.day == 20)
        #expect(anchors[report]?.hour == 12)
        #expect(anchors[talk]?.day == 24)
    }

    // MARK: The days of a probe

    /// The days a draft touches, as the model asks for them.
    private func probe(_ draft: EventDraft, in model: PlanningModel, id: String = "tagwerk-probe:test",
                       travelOverride: TravelOverride? = nil, reusing: [DayPlan]? = nil) async -> ProbeDays {
        let event = model.probeEvent(for: draft, id: id)
        return await model.probeDays(coverage: model.probeCoverage(for: draft), adding: event, travelOverride: travelOverride,
                                     reusing: reusing)
    }

    /// Runs the probe, then really creates the same draft, and compares the plans of every day of the range (AK6).
    private func expectProbeEqualsReality(_ draft: EventDraft, harness: ProbeHarness, model: PlanningModel,
                                          sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let result = await probe(draft, in: model)
        #expect(harness.calendarStore.writes.isEmpty, sourceLocation: sourceLocation)
        _ = try harness.calendarStore.createEvent(draft)
        await model.reload()
        let range = model.probeCoverage(for: draft).range
        let real = await model.dayPlans(in: range)
        #expect(real.map(\.day) == result.afterPlans.map(\.day), sourceLocation: sourceLocation)
        for (shown, expected) in zip(result.afterPlans, real) {
            #expect(shown.capacity == expected.capacity, "capacity of \(shown.day)", sourceLocation: sourceLocation)
            #expect(shown.capacityInput == expected.capacityInput, "capacity input of \(shown.day)", sourceLocation: sourceLocation)
        }
    }

    /// A Thursday with two events that have a place; the trips to them are known.
    private func harnessWithTrips() async throws -> (ProbeHarness, PlanningModel) {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Fahrrad")], travel: true)
        harness.store("Seminar", from: harness.at(19, 9), minutes: 90, location: "Uni, Berlin")
        harness.store("Sprechstunde", from: harness.at(19, 15), location: "Büro, Berlin")
        harness.store("Teamtreffen", from: harness.at(20, 9, 30), minutes: 90)
        let model = await harness.makeModel()
        model.anchor = harness.planDay(11, 19)
        await model.reload()
        _ = await model.refreshTravelTimes()
        return (harness, model)
    }

    @Test func probe_afterEqualsTheRealPlan_simpleDraft() async throws {
        let (harness, model) = try await harnessWithTrips()
        try await expectProbeEqualsReality(harness.draft("Zahnarzt", from: harness.at(19, 13)), harness: harness, model: model)
    }

    @Test func probe_afterEqualsTheRealPlan_betweenTwoEventsWithAPlace() async throws {
        let (harness, model) = try await harnessWithTrips()
        let draft = harness.draft("Zahnarzt", from: harness.at(19, 12, 30), location: "Praxis, Berlin")
        let result = await probe(draft, in: model)
        // The way of the draft is not known and the way from it to the next event is not known either.
        #expect(result.travel == .unknown)
        try await expectProbeEqualsReality(draft, harness: harness, model: model)
    }

    @Test func probe_afterEqualsTheRealPlan_titleOfATask() async throws {
        let (harness, model) = try await harnessWithTrips()
        let draft = harness.draft("Fahrrad", from: harness.at(19, 11))
        let result = await probe(draft, in: model)
        let thursday = try #require(result.after.first { $0.day == harness.planDay(11, 19) })
        #expect(thursday.draft?.linkedTaskKey == TaskID(source: .local, rawValue: "Fahrrad").key)
        try await expectProbeEqualsReality(draft, harness: harness, model: model)
    }

    @Test func probe_afterEqualsTheRealPlan_overMidnight() async throws {
        let (harness, model) = try await harnessWithTrips()
        try await expectProbeEqualsReality(harness.draft("Nachtschicht", from: harness.at(19, 23), minutes: 120), harness: harness,
                                           model: model)
    }

    @Test func probe_afterEqualsTheRealPlan_inADeadlineCalendar() async throws {
        let (harness, model) = try await harnessWithTrips()
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        let draft = harness.draft("Abgabe", from: harness.at(20, 10), calendarID: "deadlines")
        let result = await probe(draft, in: model)
        #expect(result.context.deadlines.contains { $0.title == "Abgabe" })
        let friday = try #require(result.after.first { $0.day == harness.planDay(11, 20) })
        #expect(friday.draft?.isDeadline == true)
        try await expectProbeEqualsReality(draft, harness: harness, model: model)
    }

    @Test func mergeRule_treatsTheDraftLikeARealEvent() async throws {
        let harness = try ProbeHarness()
        harness.store("Zahnarzt", from: harness.at(19, 14), calendarID: "work")
        let model = await harness.makeModel()
        // "Always merge copies of 'Zahnarzt' from the plan calendar": the copy that is added later is hidden.
        let suggestion = MergeSuggestion(placeholderID: "x", keptID: "y", placeholderTitle: "Zahnarzt", placeholderCalendarID: "plan")
        EventMarkStore(context: harness.container.mainContext).decide(suggestion, merge: true, always: true)
        let draft = harness.draft("Zahnarzt", from: harness.at(19, 14))
        let result = await probe(draft, in: model)
        // Hidden as a copy: it takes no further time and has no place of its own.
        #expect(result.after.allSatisfy { $0.draft == nil })
        try await expectProbeEqualsReality(draft, harness: harness, model: model)
    }

    @Test func probe_beforeEqualsTheShownPlan() async throws {
        let (harness, model) = try await harnessWithTrips()
        model.scope = .week
        await model.reload()
        let draft = harness.draft("Zahnarzt", from: harness.at(19, 13))
        let result = await probe(draft, in: model)
        // The shown week starts before today; the probe computes from today on.
        let range = model.probeCoverage(for: draft).range
        for shown in model.days where range.contains(shown.day) {
            let computed = try #require(result.beforePlans.first { $0.day == shown.day })
            #expect(computed == shown)
        }
    }

    @Test func probe_usesTheDaysOfTheGivenPlansForTheRest() async throws {
        let (harness, model) = try await harnessWithTrips()
        let draft = harness.draft("Zahnarzt", from: harness.at(19, 13))
        let first = await probe(draft, in: model)
        let again = await probe(draft, in: model, reusing: first.beforePlans)
        #expect(again.beforePlans == first.beforePlans)
        #expect(again.afterPlans == first.afterPlans)
        #expect(again.after == first.after)
    }

    @Test func probe_onlyTheTouchedDaysAreComputedAgain() async throws {
        let (harness, model) = try await harnessWithTrips()
        let draft = harness.draft("Zahnarzt", from: harness.at(19, 13))
        let result = await probe(draft, in: model)
        // Thursday is touched, Wednesday and Friday are its neighbours; later days are the ones of the plan without the draft.
        let changed = zip(result.beforePlans, result.afterPlans).filter { $0.0 != $0.1 }.map { $0.0.day }
        #expect(changed == [harness.planDay(11, 19)])
        #expect(result.afterPlans.count == model.probeCoverage(for: draft).range.days(calendar: harness.calendar).count)
    }

    @Test func deadlines_areTheImportantDeadlines() async throws {
        var epic = ProbeHarness.task("Epos", due: DueDate(year: 2026, month: 11, day: 25), estimate: 60)
        epic.isEpic = true
        let tasks = [
            ProbeHarness.task("Abgabe", due: DueDate(year: 2026, month: 11, day: 20, hour: 12, minute: 0), priority: .p1, estimate: 60),
            epic,
            ProbeHarness.task("Nebensache", due: DueDate(year: 2026, month: 11, day: 20), priority: .p3),
        ]
        let harness = try ProbeHarness(tasks: tasks)
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        harness.store("Klausur", from: harness.at(23, 10), calendarID: "deadlines")
        let marked = harness.store("Vorbereitungsgespräch", from: harness.at(24, 14))
        let model = await harness.makeModel()
        model.deadlineMarks.mark(marked, series: false)
        let draft = harness.draft("Prüfung", from: harness.at(21, 10), calendarID: "deadlines")
        let result = await probe(draft, in: model)
        let event = model.probeEvent(for: draft, id: "tagwerk-probe:test")
        let raw = harness.calendarStore.storedEvents + [event]
        let expected = importantDeadlines(tasks: model.taskList.items, events: raw, deadlineCalendarIDs: ["deadlines"],
                                          markedEventIDs: [marked.id], in: model.probeCoverage(for: draft).range,
                                          calendar: harness.calendar)
        #expect(Set(result.context.deadlines.map(\.id)) == Set(expected.map(\.id)))
        #expect(result.context.deadlines.count == expected.count)
        #expect(result.context.deadlines.contains { $0.eventID == event.id })
    }

    @Test func probeID_touchesNoStoredMark() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Fahrrad")], travel: true)
        let stored = harness.store("Seminar", from: harness.at(19, 9), location: "Uni, Berlin")
        let model = await harness.makeModel()
        model.deadlineMarks.mark(stored, series: false)
        await model.setTravelOverride(.fixed(minutes: 15), for: stored, series: false)
        harness.blocks.links.link(eventID: stored.id, to: TaskID(source: .local, rawValue: "Fahrrad"))
        let draft = harness.draft("Zahnarzt", from: harness.at(19, 14))
        let event = model.probeEvent(for: draft, id: "tagwerk-probe:3F2A")
        #expect(event.id.hasPrefix("tagwerk-probe:"))
        #expect(CalendarBlockRules.parseOccurrenceID(event.id).1 == nil)
        #expect(event.externalID == nil)
        #expect(event.version == "probe")
        #expect(event.isBusy)
        #expect(event.url == nil)
        let marksBefore = model.deadlineMarks.marks().count
        let travelBefore = TravelOverrideStore(context: harness.container.mainContext).all()
        _ = await probe(draft, in: model, id: "tagwerk-probe:3F2A")
        #expect(!model.deadlineMarks.isMarked(event))
        #expect(model.deadlineMarks.preparationTarget(for: event) == nil)
        #expect(model.travelChoice(for: event).isDefault)
        #expect(harness.blocks.links.manualLinks()[event.id] == nil)
        #expect(model.deadlineMarks.marks().count == marksBefore)
        #expect(TravelOverrideStore(context: harness.container.mainContext).all() == travelBefore)
    }

    // MARK: Mapping

    @Test func mapping_untimedOrderIsTheDayList() async throws {
        let tasks = [
            ProbeHarness.task("A zugeordnet", estimate: 60),
            ProbeHarness.task("B zugeordnet"),
            ProbeHarness.task("C heute fällig", due: DueDate(year: 2026, month: 11, day: 18), estimate: 45),
        ]
        let harness = try ProbeHarness(tasks: tasks)
        harness.planStore.assign(TaskID(source: .local, rawValue: "A zugeordnet"), to: harness.today)
        harness.planStore.assign(TaskID(source: .local, rawValue: "B zugeordnet"), to: harness.today)
        let model = await harness.makeModel()
        let draft = harness.draft("Zahnarzt", from: harness.at(18, 14))
        let result = await probe(draft, in: model)
        let plan = try #require(result.beforePlans.first { $0.day == harness.today })
        let day = try #require(result.before.first { $0.day == harness.today })
        #expect(day.untimed.map(\.taskKey) == (plan.assigned + plan.openToday).map(\.id.key))
        #expect(day.untimed.map(\.taskKey).count == 3)
        for task in day.untimed {
            #expect(task.minutes == plan.planInput?.countedTaskMinutes[task.taskKey])
        }
        #expect(day.untimed.first { $0.taskKey.hasSuffix("B zugeordnet") }?.usesDefaultDuration == true)
        #expect(day.untimed.first { $0.taskKey.hasSuffix("A zugeordnet") }?.usesDefaultDuration == false)
    }

    @Test func mapping_blockLimit_isTheEarlierOfDueAndAnchor() async throws {
        let task = ProbeHarness.task("Bericht", due: DueDate(year: 2026, month: 11, day: 21), estimate: 120)
        let harness = try ProbeHarness(tasks: [task])
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        harness.store("bericht-block", title: "Bericht", from: harness.at(19, 10), calendarID: "work")
        harness.store("bericht-frist", title: "Bericht", from: harness.at(20, 12), calendarID: "deadlines")
        let model = await harness.makeModel()
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(19, 14)), in: model)
        let thursday = try #require(result.before.first { $0.day == harness.planDay(11, 19) })
        let block = try #require(thursday.blocks.first)
        #expect(thursday.blocks.count == 1)
        #expect(block.title == "Bericht")
        #expect(block.range == 600..<660)
        let limit = try #require(block.limit)
        #expect(limit.day == 20)
        #expect(limit.hour == 12)
        // The deadline of the anchor is the event in the deadline calendar.
        #expect(block.deadlineID == "event:bericht-frist")
    }

    @Test func mapping_eventsAreBusyUnlinkedAndWithoutTheDraft() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Fahrrad")])
        harness.store("Seminar", from: harness.at(19, 9))
        harness.store("Fahrrad", from: harness.at(19, 11))
        harness.store("Ganztag", from: harness.at(19, 0), minutes: 24 * 60, isAllDay: true)
        let free = harness.store("Frei", from: harness.at(19, 16))
        let model = await harness.makeModel()
        EventMarkStore(context: harness.container.mainContext).mark(free, isFree: true, series: false)
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(19, 14)), in: model)
        let thursday = try #require(result.after.first { $0.day == harness.planDay(11, 19) })
        #expect(thursday.events.map(\.title) == ["Seminar"])
        #expect(thursday.blocks.map(\.title) == ["Fahrrad"])
        #expect(thursday.draft?.range == 840..<900)
        let before = try #require(result.before.first { $0.day == harness.planDay(11, 19) })
        #expect(before.draft == nil)
    }

    @Test func draft_overMidnight_hasOnePlacementPerDay() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let result = await probe(harness.draft("Nachtschicht", from: harness.at(19, 23), minutes: 120), in: model)
        let thursday = try #require(result.after.first { $0.day == harness.planDay(11, 19) })
        let friday = try #require(result.after.first { $0.day == harness.planDay(11, 20) })
        let first = try #require(thursday.draft?.range)
        let second = try #require(friday.draft?.range)
        #expect(first == 1380..<1440)
        #expect(second == 0..<60)
        #expect(first.count + second.count == 120)
    }

    @Test func draft_allDay_hasNoRange() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let draft = harness.draft("Urlaub", from: harness.at(19, 0), minutes: 24 * 60, isAllDay: true)
        let result = await probe(draft, in: model)
        let thursday = try #require(result.after.first { $0.day == harness.planDay(11, 19) })
        #expect(thursday.draft?.isAllDay == true)
        #expect(thursday.draft?.range == nil)
        #expect(zip(result.before, result.after).allSatisfy { $0.0.capacityInput == $0.1.capacityInput })
    }

    // MARK: Demand (A7, A8)

    @Test func demands_onlyImportantOpenTasksWithALimit() async throws {
        let friday = DueDate(year: 2026, month: 11, day: 20)
        let daily = Recurrence(rule: .daily(interval: 1), start: PlanDay(year: 2026, month: 11, day: 1), end: nil, count: nil)
        var done = ProbeHarness.task("Erledigt", due: friday, priority: .p1, estimate: 60)
        done.isCompleted = true
        let tasks = [
            ProbeHarness.task("Eins", due: friday, priority: .p1, estimate: 90),
            ProbeHarness.task("Ohne Datum", priority: .p1, estimate: 60),
            ProbeHarness.task("Drei", due: friday, priority: .p3, estimate: 60),
            ProbeHarness.task("Wiederkehrend", due: friday, priority: .p1, estimate: 60, recurrence: daily),
            done,
        ]
        let harness = try ProbeHarness(tasks: tasks)
        let model = await harness.makeModel()
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(19, 14)), in: model)
        #expect(result.context.demands.map(\.title) == ["Eins"])
        #expect(result.context.demands.first?.minutes == 90)
        #expect(result.context.demands.first?.limit.day == 20)
    }

    @Test func demands_areNetOfTagwerkBlocks() async throws {
        // 240 minutes of effort, a block of 120 minutes: 120 are open. The probe adds the minutes of a displaced block
        // itself, so the block must not be in the open effort as well.
        let task = ProbeHarness.task("Bericht", due: DueDate(year: 2026, month: 11, day: 20), priority: .p1, estimate: 240)
        let harness = try ProbeHarness(tasks: [task])
        _ = try harness.blocks.createBlock(for: task, start: harness.at(19, 10), minutes: 120)
        let model = await harness.makeModel()
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(19, 14)), in: model)
        #expect(result.before.first { $0.day == harness.planDay(11, 19) }?.blocks.count == 1)
        #expect(result.context.demands.first?.minutes == 120)
    }

    @Test func demands_areNetOfAppointmentsLinkedByTitle() async throws {
        // An appointment with the title of the task is a time block of it in the plan, but the effort the planner reads
        // does not know it. The probe subtracts it, or its minutes would count twice when the draft displaces it.
        let task = ProbeHarness.task("Bericht", due: DueDate(year: 2026, month: 11, day: 20), priority: .p1, estimate: 240)
        let harness = try ProbeHarness(tasks: [task])
        harness.store("bericht-termin", title: "Bericht", from: harness.at(19, 10), minutes: 90, calendarID: "work")
        let model = await harness.makeModel()
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(19, 14)), in: model)
        #expect(result.context.demands.first?.minutes == 150)
    }

    @Test func demands_withoutEstimate_useTheDefaultMinusTheBlocks() async throws {
        let task = ProbeHarness.task("Bericht", due: DueDate(year: 2026, month: 11, day: 20), priority: .p1)
        let harness = try ProbeHarness(tasks: [task])
        harness.settings.defaultTaskMinutes = 60
        _ = try harness.blocks.createBlock(for: task, start: harness.at(19, 10), minutes: 15)
        let model = await harness.makeModel()
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(19, 14)), in: model)
        #expect(result.context.demands.first?.minutes == 45)
    }

    @Test func demands_deadlineIDFollowsA8() async throws {
        var epicChild = ProbeHarness.task("Kind", estimate: 30)
        epicChild.epic = EpicInfo(id: "epic-1", number: 1, title: "Epos", due: DueDate(year: 2026, month: 11, day: 27), isEpic: true)
        let own = ProbeHarness.task("Eigene", due: DueDate(year: 2026, month: 11, day: 20), priority: .p1, estimate: 30)
        let anchored = ProbeHarness.task("Mit Termin", estimate: 30)
        let beyond = ProbeHarness.task("Zu weit", due: DueDate(year: 2026, month: 12, day: 28), priority: .p1, estimate: 30)
        let harness = try ProbeHarness(tasks: [own, anchored, epicChild, beyond])
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        harness.store("Mit Termin", from: harness.at(24, 10), calendarID: "deadlines")
        let model = await harness.makeModel()
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(19, 14)), in: model)
        let ids = Dictionary(uniqueKeysWithValues: result.context.demands.map { ($0.title, $0.deadlineID) })
        #expect(ids["Eigene"] == "task:" + own.id.key)
        #expect(ids["Mit Termin"] == "event:Mit Termin")
        #expect(ids["Kind"] == "epic:epic-1")
        // The deadline of the last one lies after the days of the probe: its effort counts, but no deadline is named.
        #expect(ids["Zu weit"] == .some(nil))
    }

    // MARK: Travel (TP-E7a, AK26)

    @Test func knownRoute_isRead_notAsked() async throws {
        let harness = try ProbeHarness(travel: true)
        harness.store("Termin im Büro", from: harness.at(19, 10), location: "Büro, Berlin")
        let model = await harness.makeModel()
        model.anchor = harness.planDay(11, 19)
        await model.reload()
        _ = await model.refreshTravelTimes()
        let tripsBefore = harness.estimator.tripCalls.count
        let lookupsBefore = harness.estimator.geocodeCalls.count
        #expect(tripsBefore == 1)
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(20, 10), location: "Büro, Berlin"), in: model)
        #expect(result.travel == .known(minutes: 25))
        let friday = try #require(result.after.first { $0.day == harness.planDay(11, 20) })
        #expect(friday.capacityInput.travelIntervals == [575..<600])
        #expect(friday.draft?.travel == [575..<600])
        #expect(harness.estimator.tripCalls.count == tripsBefore)
        #expect(harness.estimator.geocodeCalls.count == lookupsBefore)
    }

    @Test func unknownRoute_countsNoTravel() async throws {
        let harness = try ProbeHarness(travel: true)
        let model = await harness.makeModel()
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(20, 10), location: "Praxis, Berlin"), in: model)
        #expect(result.travel == .unknown)
        let friday = try #require(result.after.first { $0.day == harness.planDay(11, 20) })
        #expect(friday.capacityInput.travelIntervals.isEmpty)
        #expect(harness.estimator.tripCalls.isEmpty)
        #expect(harness.estimator.geocodeCalls.isEmpty)
    }

    @Test func provisionalRoute_countsAsUnknown() async throws {
        let harness = try ProbeHarness(travel: true)
        harness.store("Termin im Büro", from: harness.at(19, 10), location: "Offline, Berlin")
        harness.estimator.isOffline = true
        let model = await harness.makeModel()
        model.anchor = harness.planDay(11, 19)
        await model.reload()
        _ = await model.refreshTravelTimes()
        // The shown plan carries the provisional estimate; the probe does not count it for the draft.
        #expect(model.days.first?.travel.first?.source == .provisional)
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(20, 10), location: "Offline, Berlin"), in: model)
        #expect(result.travel == .unknown)
        let friday = try #require(result.after.first { $0.day == harness.planDay(11, 20) })
        #expect(friday.capacityInput.travelIntervals.isEmpty)
    }

    @Test(arguments: [20, 150, 180], [false, true])
    func manualTravel_addsTheBlocks(minutes: Int, includesReturn: Bool) async throws {
        let harness = try ProbeHarness(travel: true)
        harness.settings.travelShowsReturn = includesReturn
        let model = await harness.makeModel()
        let override = TravelOverride(eventKey: "tagwerk-probe:test", seriesFrom: nil, mode: .fixed(minutes: minutes))
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(20, 10), location: "Praxis, Berlin"), in: model,
                                 travelOverride: override)
        #expect(result.travel == .manual(minutes: minutes))
        let friday = try #require(result.after.first { $0.day == harness.planDay(11, 20) })
        var expected = [(600 - minutes)..<600]
        if includesReturn { expected.append(660..<(660 + minutes)) }
        #expect(friday.capacityInput.travelIntervals == expected)
        #expect(friday.draft?.travel == expected)
        #expect(TravelOverrideStore(context: harness.container.mainContext).all().isEmpty)
    }

    @Test func allDayDraftIgnoresTravelChoicesFromTimedDraft() async throws {
        let harness = try ProbeHarness(travel: true)
        let model = await harness.makeModel()
        let draft = harness.draft("Workshop", from: harness.at(20, 0), minutes: 24 * 60,
                                  location: "Praxis, Berlin", isAllDay: true)
        for mode in [TravelOverrideMode.fixed(minutes: 20), .none] {
            let override = TravelOverride(eventKey: "tagwerk-probe:test", seriesFrom: nil, mode: mode)
            let result = await probe(draft, in: model, travelOverride: override)
            #expect(result.travel == .off)
            let friday = try #require(result.after.first { $0.day == harness.planDay(11, 20) })
            #expect(friday.capacityInput.travelIntervals.isEmpty)
        }
    }

    @Test func noTravelByHand_isNone() async throws {
        let harness = try ProbeHarness(travel: true)
        let model = await harness.makeModel()
        let override = TravelOverride(eventKey: "tagwerk-probe:test", seriesFrom: nil, mode: .none)
        let result = await probe(harness.draft("Zahnarzt", from: harness.at(20, 10), location: "Praxis, Berlin"), in: model,
                                 travelOverride: override)
        #expect(result.travel == .none)
        let friday = try #require(result.after.first { $0.day == harness.planDay(11, 20) })
        #expect(friday.draft?.travel == [])
    }

    @Test func travelOff_orOnlineLocation_hasNoTravelRow() async throws {
        let off = try ProbeHarness(travel: false)
        let offModel = await off.makeModel()
        let offResult = await probe(off.draft("Zahnarzt", from: off.at(20, 10), location: "Praxis, Berlin"), in: offModel)
        #expect(offResult.travel == .off)

        let harness = try ProbeHarness(travel: true)
        let model = await harness.makeModel()
        let online = await probe(harness.draft("Video", from: harness.at(20, 10), location: "https://meet.example.com/abc"), in: model)
        #expect(online.travel == .off)
        let nowhere = await probe(harness.draft("Anruf", from: harness.at(20, 10)), in: model)
        #expect(nowhere.travel == .off)
    }

    // MARK: Context

    @Test func context_carriesTheClockAndTheCoverage() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let draft = harness.draft("Zahnarzt", from: harness.at(20, 10))
        let result = await probe(draft, in: model)
        #expect(result.context.today == harness.today)
        #expect(result.context.nowMinutes == 600)
        #expect(result.context.earliestWorkDay == harness.today)
        #expect(result.context.coverage == model.probeCoverage(for: draft))
        #expect(result.before.map(\.day) == result.after.map(\.day))
        #expect(result.before.map(\.day) == result.context.coverage.range.days(calendar: harness.calendar))
    }
}

private extension ClosedRange where Bound == PlanDay {
    /// Every day of the range.
    func days(calendar: Calendar) -> [PlanDay] {
        var result: [PlanDay] = []
        var day = lowerBound
        while day <= upperBound {
            result.append(day)
            day = day.adding(days: 1, calendar: calendar)
        }
        return result
    }
}
