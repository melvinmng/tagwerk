import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The model of the event probe sheet: input, computation and states (event probe, strand S2).
@MainActor
struct EventProbeModelTests {
    /// A model whose debounce passes at once, so a test needs no clock.
    private func make(_ planning: PlanningModel, _ draft: EventDraft, access: AccessState = .fullAccess,
                      pause: @escaping @MainActor (Duration) async throws -> Void = { _ in }) -> EventProbeModel {
        EventProbeModel(planning: planning, draft: draft, calendarAccess: { access }, pause: pause)
    }

    /// The number of records of every model the probe could write by mistake (marks, links, decisions, overrides, plan state).
    private func recordCounts(_ context: ModelContext) throws -> [String: Int] {
        [
            "EventTaskLink": try context.fetchCount(FetchDescriptor<EventTaskLink>()),
            "EventAvailabilityMark": try context.fetchCount(FetchDescriptor<EventAvailabilityMark>()),
            "EventMergeDecision": try context.fetchCount(FetchDescriptor<EventMergeDecision>()),
            "EventDeadlineMark": try context.fetchCount(FetchDescriptor<EventDeadlineMark>()),
            "DeadlineEventLink": try context.fetchCount(FetchDescriptor<DeadlineEventLink>()),
            "DeadlineSuggestionDismissal": try context.fetchCount(FetchDescriptor<DeadlineSuggestionDismissal>()),
            "EventTravelOverride": try context.fetchCount(FetchDescriptor<EventTravelOverride>()),
            "DayAssignment": try context.fetchCount(FetchDescriptor<DayAssignment>()),
            "DayOverrideRecord": try context.fetchCount(FetchDescriptor<DayOverrideRecord>()),
            "DayLunchRecord": try context.fetchCount(FetchDescriptor<DayLunchRecord>()),
            "PlanSuggestionRecord": try context.fetchCount(FetchDescriptor<PlanSuggestionRecord>()),
            "ReminderEstimateRecord": try context.fetchCount(FetchDescriptor<ReminderEstimateRecord>()),
            "ReminderOverrideRecord": try context.fetchCount(FetchDescriptor<ReminderOverrideRecord>()),
            "RecurringEffortValue": try context.fetchCount(FetchDescriptor<RecurringEffortValue>()),
            "RecurringEffortOverride": try context.fetchCount(FetchDescriptor<RecurringEffortOverride>()),
            "RecurringOccurrenceDone": try context.fetchCount(FetchDescriptor<RecurringOccurrenceDone>()),
            "TaskActivityRecord": try context.fetchCount(FetchDescriptor<TaskActivityRecord>()),
            "CalendarAlarmRecord": try context.fetchCount(FetchDescriptor<CalendarAlarmRecord>()),
        ]
    }

    private func preview(_ model: EventProbeModel) -> ProbeResult? {
        if case .preview(let result) = model.phase { return result }
        return nil
    }

    // MARK: AK1, AK3

    @Test func noWriteBeforeConfirmation() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Bericht", estimate: 60)])
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        await model.recompute()
        #expect(preview(model) != nil)
        for hour in 9...13 {
            model.draft.moveStart(to: harness.at(19, hour))
            model.inputChanged()
            await model.settle()
        }
        model.draft.title = "Zahnarzt Kontrolle"
        model.inputChanged()
        await model.settle()
        model.requestAccept()
        guard case .confirming = model.phase else {
            Issue.record("expected the confirmation step, got \(model.phase)")
            return
        }
        model.cancelAccept()
        #expect(preview(model) != nil)
        #expect(harness.calendarStore.writes.isEmpty)
        #expect(harness.calendarStore.storedEvents.isEmpty)
    }

    @Test func discard_leavesNoTrace() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Bericht", estimate: 90)], travel: true)
        harness.store("Seminar", from: harness.at(18, 14))
        let planning = await harness.makeModel()
        // The settings of the harness are written to the context; from here on any open change is the probe's.
        try harness.container.mainContext.save()
        let days = planning.days
        let batches = planning.suggestionBatches.count
        let counts = try recordCounts(harness.container.mainContext)
        let revision = planning.travelTimes?.revision
        let overrides = TravelOverrideStore(context: harness.container.mainContext).all()
        let trips = harness.estimator.tripCalls.count
        let lookups = harness.estimator.geocodeCalls.count
        let departures = harness.estimator.departureCalls.count
        do {
            let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14), location: "Praxis, Berlin"))
            await model.recompute()
            model.travel = .manual(minutes: 20)
            model.inputChanged()
            await model.settle()
            model.travel = .none
            model.inputChanged()
            await model.settle()
            #expect(preview(model) != nil)
        }
        #expect(planning.days == days)
        #expect(planning.suggestionBatches.count == batches)
        #expect(TravelOverrideStore(context: harness.container.mainContext).all() == overrides)
        #expect(harness.container.mainContext.hasChanges == false)
        #expect(try recordCounts(harness.container.mainContext) == counts)
        #expect(planning.travelTimes?.revision == revision)
        #expect(harness.estimator.tripCalls.count == trips)
        #expect(harness.estimator.geocodeCalls.count == lookups)
        #expect(harness.estimator.departureCalls.count == departures)
        #expect(harness.calendarStore.writes.isEmpty)
    }

    // MARK: AK25

    @Test func unavailable_withoutFullAccess() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        for state in [AccessState.denied, .writeOnly, .notDetermined, .restricted] {
            let reads = harness.calendarStore.readCount
            let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)), access: state)
            await model.recompute()
            #expect(model.phase == .unavailable(.noCalendarAccess(state)))
            #expect(harness.calendarStore.readCount == reads)
            #expect(model.computationCount == 0)
        }
        #expect(harness.calendarStore.writes.isEmpty)
    }

    // MARK: Input

    @Test func incompleteInput_staysInEditing() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        var emptyTitle = harness.draft("", from: harness.at(19, 14))
        emptyTitle.title = "  "
        var endBeforeStart = harness.draft("Zahnarzt", from: harness.at(19, 14))
        endBeforeStart.end = harness.at(19, 13)
        let noLength = harness.draft("Zahnarzt", from: harness.at(19, 14), minutes: 0)
        for draft in [emptyTitle, endBeforeStart, noLength] {
            let model = make(planning, draft)
            await model.recompute()
            #expect(model.phase == .editing)
            #expect(model.computationCount == 0)
        }
    }

    @Test func completingTheInput_leavesEditing() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("", from: harness.at(19, 14)))
        await model.recompute()
        #expect(model.phase == .editing)
        model.draft.title = "Zahnarzt"
        model.inputChanged()
        await model.settle()
        #expect(preview(model) != nil)
        model.draft.title = ""
        model.inputChanged()
        await model.settle()
        #expect(model.phase == .editing)
    }

    @Test func draftWithoutCalendar_takesTheFirstWritableCalendarAndComputes() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14), calendarID: ""))
        #expect(model.draft.calendarID == "plan")
        await model.recompute()
        #expect(preview(model) != nil)
        #expect(model.canWrite)
    }

    @Test func noWritableCalendar_stillComputesButCannotWrite() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        harness.calendarStore.calendars = []
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14), calendarID: ""))
        await model.recompute()
        #expect(preview(model) != nil)
        #expect(!model.canWrite)
        model.requestAccept()
        #expect(await model.confirmAccept() == nil)
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func draftEntirelyInThePast_computesNothing() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("Bericht", due: DueDate(year: 2026, month: 11, day: 20),
                                                                  priority: .p1, estimate: 120)])
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(17, 14)))
        await model.recompute()
        let result = try #require(preview(model))
        #expect(result.isEntirelyInThePast)
        #expect(result.impact.days.isEmpty)
        #expect(result.impact.deadlineRisks.isEmpty)
        #expect(!result.impact.hasConsequences)
        #expect(model.computationCount == 0)
    }

    @Test func newerInput_cancelsTheOlderComputation() async throws {
        let harness = try ProbeHarness()
        harness.store("Seminar", from: harness.at(20, 10))
        let planning = await harness.makeModel()
        let gate = Gate()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)), pause: { _ in await gate.wait() })
        model.inputChanged()
        model.draft.moveStart(to: harness.at(20, 10))
        model.inputChanged()
        // Both debounce tasks are parked; the first one is cancelled.
        await gate.waitUntilEntered(2)
        gate.open()
        await model.settle()
        #expect(model.computationCount == 1)
        let result = try #require(preview(model))
        // The result is the one of the second input: it overlaps the seminar on Friday.
        #expect(result.impact.days.first { $0.day == harness.planDay(11, 20) }?.overlappedEvents.count == 1)
    }

    @Test func settle_withoutPendingWork_returns() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        await model.settle()
        #expect(model.phase == .editing)
    }

    // MARK: Calendar changes (A9, A12)

    @Test func calendarChange_recomputesAndSetsTheNotice() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        // The draft starts after the clock of the test (10:00) on the same day.
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(18, 14)))
        await model.recompute()
        let first = try #require(preview(model))
        #expect(!first.impact.hasConsequences)
        #expect(!model.calendarChangedNotice)

        harness.store("Teamtreffen", from: harness.at(18, 14))
        await planning.reload()
        await waitUntil { model.calendarChangedNotice }
        await model.settle()
        #expect(model.calendarChangedNotice)
        let second = try #require(preview(model))
        #expect(second.impact != first.impact)
        #expect(second.impact.days.first { $0.day == harness.today }?.overlappedEvents.count == 1)
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func calendarChange_withTheSameResult_setsNoNotice() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        // The shown week starts before today, the probe at today: an event of Tuesday changes the plans but not the probe.
        planning.scope = .week
        await planning.reload()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(18, 14)))
        await model.recompute()
        let first = try #require(preview(model))
        // An event on a day before today: shown in the week, outside every period the probe computes.
        harness.store("Teamtreffen", from: harness.at(17, 9))
        await planning.reload()
        // The model looks at the change one turn later and computes again.
        await waitUntil { model.computationCount >= 2 }
        await model.settle()
        // A reload may publish the days more than once; every publication computes again.
        #expect(model.computationCount >= 2)
        #expect(!model.calendarChangedNotice)
        let second = try #require(preview(model))
        #expect(second.impact.days.map(\.day) == first.impact.days.map(\.day))
        #expect(second.impact.score == first.impact.score)
    }

    @Test func changingTheCalendarOfTheDraft_recomputes() async throws {
        let harness = try ProbeHarness()
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        await model.recompute()
        let plain = try #require(preview(model))
        #expect(!plain.impact.days.contains { $0.notes.contains(.isDeadline) })
        model.draft.calendarID = "deadlines"
        model.inputChanged()
        await model.settle()
        let deadline = try #require(preview(model))
        #expect(deadline.impact.days.contains { $0.notes.contains(.isDeadline) })
        #expect(model.computationCount == 2)
    }

    // MARK: Reminders (A5)

    @Test func allDayToggle_usesTheAllDayReminders() async throws {
        let harness = try ProbeHarness()
        var defaults = harness.settings.reminderDefaults
        defaults.set([.before(amount: 15, unit: .minutes)], for: .event, isAllDay: false)
        defaults.set([.at(daysBefore: 1, hour: 18, minute: 0)], for: .event, isAllDay: true)
        harness.settings.reminderDefaults = defaults
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        #expect(model.draft.alarms == [.before(amount: 15, unit: .minutes)])
        model.draft.isAllDay = true
        model.inputChanged()
        await model.settle()
        #expect(model.draft.alarms == [.at(daysBefore: 1, hour: 18, minute: 0)])
        model.draft.isAllDay = false
        model.inputChanged()
        await model.settle()
        #expect(model.draft.alarms == [.before(amount: 15, unit: .minutes)])
    }

    @Test func allDayToggle_keepsAListTheUserChanged() async throws {
        let harness = try ProbeHarness()
        var defaults = harness.settings.reminderDefaults
        defaults.set([.before(amount: 15, unit: .minutes)], for: .event, isAllDay: false)
        defaults.set([.at(daysBefore: 1, hour: 18, minute: 0)], for: .event, isAllDay: true)
        harness.settings.reminderDefaults = defaults
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        model.draft.alarms = [.before(amount: 1, unit: .hours)]
        model.draft.isAllDay = true
        model.inputChanged()
        await model.settle()
        #expect(model.draft.alarms == [.before(amount: 1, unit: .hours)])
    }

    @Test func aNewDraftStartsWithTheDefaultReminders() async throws {
        let harness = try ProbeHarness()
        var defaults = harness.settings.reminderDefaults
        defaults.set([.before(amount: 15, unit: .minutes)], for: .event, isAllDay: false)
        harness.settings.reminderDefaults = defaults
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        #expect(model.draft.alarms == [.before(amount: 15, unit: .minutes)])
        var chosen = harness.draft("Zahnarzt", from: harness.at(19, 14))
        chosen.alarms = []
        #expect(make(planning, chosen).draft.alarms == [])
    }

    // MARK: Accepting (AK2, AK18-AK21)

    /// A model in the preview of a draft on today at 14:00.
    private func previewed(_ harness: ProbeHarness, _ planning: PlanningModel, location: String? = nil) async throws
        -> EventProbeModel {
        var draft = harness.draft("Zahnarzt", from: harness.at(18, 14), location: location)
        draft.notes = "Kontrolle"
        let model = make(planning, draft)
        await model.recompute()
        _ = try #require(preview(model))
        return model
    }

    @Test func confirm_writesExactlyOnce() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = try await previewed(harness, planning, location: "Praxis, Berlin")
        model.requestAccept()
        let event = try #require(await model.confirmAccept())
        #expect(harness.calendarStore.writes == [.createEvent])
        let stored = try #require(harness.calendarStore.storedEvents.first)
        #expect(harness.calendarStore.storedEvents.count == 1)
        #expect(stored.title == "Zahnarzt")
        #expect(stored.start == harness.at(18, 14))
        #expect(stored.end == harness.at(18, 15))
        #expect(stored.isAllDay == false)
        #expect(stored.calendarID == "plan")
        #expect(stored.location == "Praxis, Berlin")
        #expect(model.phase == .accepted(event))
        #expect(event.id == stored.id)
        // The probe event never reaches the calendar under its own ID.
        #expect(!stored.id.hasPrefix(PlanningModel.probeEventIDPrefix))
    }

    @Test func confirm_afterACalendarChange_doesNotWrite() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = try await previewed(harness, planning)
        let shown = try #require(preview(model))
        model.requestAccept()
        // An event that arrives after the preview and overlaps the draft; the planner has not seen it yet.
        harness.store("Teamtreffen", from: harness.at(18, 14))
        let result = await model.confirmAccept()
        #expect(result == nil)
        #expect(harness.calendarStore.writes.isEmpty)
        #expect(model.calendarChangedNotice)
        let fresh = try #require(preview(model))
        #expect(fresh.impact != shown.impact)
        #expect(fresh.impact.days.first { $0.day == harness.today }?.overlappedEvents.count == 1)
        // The person confirms the new result.
        model.requestAccept()
        _ = try #require(await model.confirmAccept())
        #expect(harness.calendarStore.writes == [.createEvent])
    }

    @Test func confirm_afterAnIrrelevantChange_writes() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = try await previewed(harness, planning)
        model.requestAccept()
        harness.store("Urlaub", from: harness.date(12, 28, 10))
        _ = try #require(await model.confirmAccept())
        #expect(harness.calendarStore.writes == [.createEvent])
        #expect(!model.calendarChangedNotice)
    }

    @Test func writeFailure_keepsTheInput() async throws {
        let harness = try ProbeHarness(travel: true)
        let planning = await harness.makeModel()
        let model = try await previewed(harness, planning, location: "Praxis, Berlin")
        model.travel = .manual(minutes: 20)
        model.inputChanged()
        await model.settle()
        let shown = try #require(preview(model))
        let draft = model.draft
        harness.calendarStore.createEventError = TaskWriteError.failed("This calendar cannot be changed.")
        model.requestAccept()
        let result = await model.confirmAccept()
        #expect(result == nil)
        guard case .failed(let message, let kept) = model.phase else {
            Issue.record("expected a failure, got \(model.phase)")
            return
        }
        #expect(message == "This calendar cannot be changed.")
        #expect(kept == shown)
        #expect(model.draft == draft)
        #expect(model.travel == .manual(minutes: 20))
        #expect(harness.calendarStore.storedEvents.isEmpty)
        model.cancelAccept()
        #expect(preview(model) == shown)
        // The retry works once the store accepts the event.
        harness.calendarStore.createEventError = nil
        model.requestAccept()
        _ = try #require(await model.confirmAccept())
        #expect(harness.calendarStore.storedEvents.count == 1)
    }

    @Test func doubleConfirm_writesOnce() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = try await previewed(harness, planning)
        model.requestAccept()
        async let first = model.confirmAccept()
        async let second = model.confirmAccept()
        let results = await [first, second]
        #expect(results.compactMap { $0 }.count == 1)
        #expect(harness.calendarStore.writes == [.createEvent])
        #expect(harness.calendarStore.storedEvents.count == 1)
    }

    @Test func undo_removesExactlyTheCreatedEvent() async throws {
        let harness = try ProbeHarness()
        let other = harness.store("Teamtreffen", from: harness.at(18, 16))
        let planning = await harness.makeModel()
        let daysBefore = planning.days
        let model = try await previewed(harness, planning)
        model.requestAccept()
        let event = try #require(await model.confirmAccept())
        #expect(planning.days != daysBefore)
        await model.undoAccept(event)
        #expect(harness.calendarStore.writes == [.createEvent, .deleteEvent])
        #expect(harness.calendarStore.storedEvents.map(\.id) == [other.id])
        #expect(planning.days == daysBefore)
    }

    @Test func noWritableCalendar_blocksTheConfirmation() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = try await previewed(harness, planning)
        #expect(model.canWrite)
        harness.calendarStore.calendars = []
        #expect(!model.canWrite)
        model.requestAccept()
        let result = await model.confirmAccept()
        #expect(result == nil)
        #expect(harness.calendarStore.writes.isEmpty)
        guard case .confirming = model.phase else {
            Issue.record("expected the confirmation step to stay open, got \(model.phase)")
            return
        }
    }

    @Test func manualTravel_onlyZeroMeansAutomatic() {
        typealias Travel = EventProbeModel.TravelInput
        #expect(Travel.entered(minutes: 0) == .known)
        #expect(Travel.entered(minutes: 1) == .manual(minutes: 5))
        #expect(Travel.entered(minutes: 152) == .manual(minutes: 150))
        #expect(Travel.entered(minutes: 178) == .manual(minutes: 180))
        #expect(Travel.entered(minutes: 181) == .manual(minutes: 180))
    }

    @Test func manualTravel_isNotStoredOnAccept() async throws {
        let harness = try ProbeHarness(travel: true)
        let planning = await harness.makeModel()
        let model = try await previewed(harness, planning, location: "Praxis, Berlin")
        model.travel = .manual(minutes: 20)
        model.inputChanged()
        await model.settle()
        model.requestAccept()
        _ = try #require(await model.confirmAccept())
        #expect(TravelOverrideStore(context: harness.container.mainContext).all().isEmpty)
        #expect(try harness.container.mainContext.fetchCount(FetchDescriptor<EventTravelOverride>()) == 0)
    }

    @Test func confirm_outsideThePreview_doesNothing() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("", from: harness.at(18, 14)))
        await model.recompute()
        #expect(model.phase == .editing)
        #expect(await model.confirmAccept() == nil)
        #expect(harness.calendarStore.writes.isEmpty)
    }

    // MARK: Runtime (AK30)

    /// The longest period: 21 days with 8 events and 2 time blocks a day, 60 open tasks and 5 deadlines. The bound of 1 s is
    /// the one for the CI machine; AK30 asks for 300 ms on a device, so the measured value goes to the report.
    @Test func probe_over21Days_staysInsideTheBudget() async throws {
        // Eight events a day leave no stretch for the draft: the search finds nothing and ends fast.
        let (searched, candidates) = try await measureProbeOver21Days(
            eventStarts: [(9, 0), (9, 45), (10, 30), (11, 15), (13, 0), (13, 45), (14, 30), (15, 15)], draftAt: (11, 0), label: "booked out")
        #expect(candidates == 0)
        guard case .none = searched.alternatives else { Issue.record("expected no alternative, got \(searched.alternatives)"); return }
    }

    /// The same period with room for places: the search runs its candidates through the pipeline (the slowest case, AK30).
    @Test func probeAlternatives_over21Days_staysInsideTheBudget() async throws {
        let (searched, candidates) = try await measureProbeOver21Days(eventStarts: [(9, 0), (10, 30), (13, 30), (15, 0)], draftAt: (13, 30), label: "with room")
        #expect(candidates > 0)
        #expect(searched.alternatives != .searching)
    }

    private func measureProbeOver21Days(eventStarts: [(Int, Int)], draftAt: (Int, Int), label: String) async throws -> (searched: ProbeResult, candidates: Int) {
        let calendar = testCalendar()
        let tasks: [TaskItem] = (0..<60).map { index in
            let due = index % 2 == 0 ? ProbeHarnessDates.due(daysFromToday: 2 + index % 18, calendar: calendar) : nil
            return ProbeHarness.task("Aufgabe \(index)", due: due, priority: .p1, estimate: 30 + (index % 4) * 30)
        }
        let harness = try ProbeHarness(tasks: tasks)
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        for offset in 0..<21 {
            let day = harness.today.adding(days: offset, calendar: calendar)
            let midnight = day.startDate(in: calendar)
            for (index, time) in eventStarts.enumerated() {
                let start = calendar.date(byAdding: .minute, value: time.0 * 60 + time.1, to: midnight)!
                harness.store("event-\(offset)-\(index)", from: start, minutes: 30)
            }
            // The clock stands at 10:00 today; blocks start on the next day.
            guard offset > 0 else { continue }
            for (index, start) in [(16, 0), (16, 45)].enumerated() {
                let begin = calendar.date(byAdding: .minute, value: start.0 * 60 + start.1, to: midnight)!
                _ = try harness.blocks.createBlock(for: tasks[offset * 2 % 60 + index], start: begin, minutes: 30)
            }
        }
        for offset in [3, 6, 9, 12, 15] {
            let day = harness.today.adding(days: offset, calendar: calendar)
            let start = calendar.date(byAdding: .hour, value: 17, to: day.startDate(in: calendar))!
            harness.store("frist-\(offset)", from: start, minutes: 60, calendarID: "deadlines")
        }
        let planning = await harness.makeModel()
        // A draft on a Monday 12 days out, over an event: the period is capped at 21 days, the longest case, and the
        // displacement and capacity paths run.
        let start = calendar.date(byAdding: .minute, value: draftAt.0 * 60 + draftAt.1,
                                  to: harness.today.adding(days: 12, calendar: calendar).startDate(in: calendar))!
        let model = make(planning, harness.draft("Zahnarzt", from: start))
        let clock = ContinuousClock()
        let writesBefore = harness.calendarStore.writes
        let first = await clock.measure { await model.recompute() }
        let result = try #require(preview(model))
        #expect(result.impact.coverage.kind == .capped)
        #expect(result.impact.days.contains { !$0.overlappedEvents.isEmpty })
        #expect(result.impact.coverage.range.lowerBound == harness.today)
        #expect(harness.today.days(to: result.impact.coverage.range.upperBound, calendar: calendar) + 1 == 21)
        // The consequences are shown first; the search for alternatives follows on its own and is measured apart (AK30: it
        // may be delayed, the consequences may not).
        #expect(result.alternatives == .searching)
        let search = await clock.measure { await model.settle() }
        let searched = try #require(preview(model))
        #expect(searched.alternatives != .searching)
        // The second run reuses the plans without the draft (A11).
        model.draft.title = "Zahnarzt Kontrolle"
        let second = await clock.measure { await model.recompute() }
        let secondSearch = await clock.measure { await model.settle() }
        print("probe over 21 days (\(label)): first run \(first), run with reused plans \(second); search for alternatives "
              + "\(search) (\(model.checkedCandidateCount) candidates), again \(secondSearch)")
        #expect(first < .milliseconds(1000))
        #expect(second < .milliseconds(1000))
        #expect(search < .milliseconds(3000))
        #expect(secondSearch < .milliseconds(3000))
        #expect(harness.calendarStore.writes == writesBefore)
        return (searched, model.checkedCandidateCount)
    }
}

/// The due date of a task `daysFromToday` after the fixed clock of the tests.
private enum ProbeHarnessDates {
    static func due(daysFromToday days: Int, calendar: Calendar) -> DueDate {
        let day = PlanDay(date: testNow(), calendar: calendar).adding(days: days, calendar: calendar)
        return DueDate(year: day.year, month: day.month, day: day.day)
    }
}
