import Foundation
import RemindersKit
import Testing
import TagwerkCore
@testable import Tagwerk

/// The search for alternatives in the model of the event probe sheet (event probe, strand S4).
///
/// The clock of the harness stands at Wednesday 2026-11-18, 10:00; work is Monday to Friday 9:00 to 18:00 with lunch from 12:00
/// to 13:00 and no buffer. Days are named by their number in November 2026.
@MainActor
struct EventProbeAlternativesModelTests {
    private func make(_ planning: PlanningModel, _ draft: EventDraft) -> EventProbeModel {
        EventProbeModel(planning: planning, draft: draft, calendarAccess: { .fullAccess }, pause: { _ in })
    }

    private func preview(_ model: EventProbeModel) -> ProbeResult? {
        if case .preview(let result) = model.phase { return result }
        return nil
    }

    /// The best places of a finished search; fails the test while the search runs or found none.
    private func found(_ model: EventProbeModel) throws -> (places: [ProbeAlternative], rejected: [ProbeAlternative], canExtend: Bool) {
        let result = try #require(preview(model))
        guard case .found(let places, let rejected, let canExtend) = result.alternatives else {
            Issue.record("expected alternatives, got \(result.alternatives)")
            throw CancellationError()
        }
        return (places, rejected, canExtend)
    }

    /// A Thursday draft of 60 minutes over the time block "Bericht" (14:00 to 15:00): the block is displaced, the places in the
    /// free time before and after it are better.
    private func displacedScenario() async throws -> (harness: ProbeHarness, planning: PlanningModel, model: EventProbeModel) {
        let task = ProbeHarness.task("Bericht", estimate: 120)
        let harness = try ProbeHarness(tasks: [task])
        _ = try harness.blocks.createBlock(for: task, start: harness.at(19, 14), minutes: 60)
        let planning = await harness.makeModel()
        return (harness, planning, make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14))))
    }

    // MARK: Offering

    @Test func alternatives_areOfferedForADisplacedBlock() async throws {
        let (harness, _, model) = try await displacedScenario()
        await model.recompute()
        let shown = try #require(preview(model))
        // The consequences are there first; the places follow.
        #expect(shown.impact.hasConsequences)
        #expect(shown.impact.days.flatMap(\.displacedBlocks).count == 1)
        #expect(shown.alternatives == .searching)
        await model.settle()
        let result = try found(model)
        #expect(result.places.count == 2)
        // The places next to the block on the same day: 13:00 to 14:00 and from 15:00, nearest first.
        #expect(result.places.map(\.start) == [harness.at(19, 13), harness.at(19, 15)])
        for place in result.places {
            #expect(place.impact.score.newDeadlineRisks == 0)
            #expect(place.impact.score.displacedBlockMinutes == 0)
            #expect(place.impact.score < shown.impact.score)
            #expect(place.end.timeIntervalSince(place.start) == 3600)
        }
        #expect(model.checkedCandidateCount > 0)
    }

    @Test func noCandidateIsChecked_withoutConsequences() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        await model.recompute()
        let result = try #require(preview(model))
        #expect(!result.impact.hasConsequences)
        #expect(result.alternatives == .notSearched)
        let reads = harness.calendarStore.readCount
        await model.settle()
        #expect(preview(model)?.alternatives == .notSearched)
        #expect(model.checkedCandidateCount == 0)
        // The pipeline did not run again for a candidate.
        #expect(harness.calendarStore.readCount == reads)
    }

    @Test func anAllDayDraft_isNeverSearched() async throws {
        let harness = try ProbeHarness()
        harness.store("Konferenz", from: harness.at(19, 9), minutes: 540)
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Urlaub", from: harness.at(19, 0), minutes: 1440, isAllDay: true))
        await model.recompute()
        await model.settle()
        #expect(preview(model)?.alternatives == .notSearched)
        #expect(model.checkedCandidateCount == 0)
    }

    // MARK: Choosing

    @Test func choose_movesTheDraftAndKeepsTheDuration() async throws {
        let (harness, _, model) = try await displacedScenario()
        let writes = harness.calendarStore.writes
        await model.recompute()
        await model.settle()
        let place = try #require(try found(model).places.first)
        let duration = model.draft.end.timeIntervalSince(model.draft.start)
        await model.choose(place)
        #expect(model.draft.start == place.start)
        #expect(model.draft.end == place.end)
        #expect(model.draft.end.timeIntervalSince(model.draft.start) == duration)
        #expect(model.draft.title == "Zahnarzt")
        // Still a probe: the new result is shown and nothing is written.
        let result = try #require(preview(model))
        #expect(!result.impact.hasConsequences)
        #expect(harness.calendarStore.writes == writes)
    }

    @Test func chosenAlternative_matchesItsPreview() async throws {
        let (harness, _, model) = try await displacedScenario()
        // The settings used by the planner require their SwiftData container to stay alive.
        defer { withExtendedLifetime(harness) {} }
        await model.recompute()
        await model.settle()
        for place in try found(model).places {
            await model.choose(place)
            #expect(preview(model)?.impact == place.impact)
        }
    }

    @Test func failedWrite_restoresTheAlternativeSearch() async throws {
        let (harness, _, model) = try await displacedScenario()
        await model.recompute()
        await model.settle()
        let original = try found(model).places
        let draft = model.draft
        harness.calendarStore.createEventError = TaskWriteError.failed("This calendar cannot be changed.")

        model.requestAccept()
        #expect(await model.confirmAccept() == nil)
        model.cancelAccept()
        await model.settle()

        #expect(model.draft == draft)
        #expect(try found(model).places == original)
        #expect(model.searchSummary != nil)
        #expect(harness.calendarStore.writes.last == .createEvent)
        #expect(harness.calendarStore.storedEvents.allSatisfy { $0.title != draft.title })
    }

    @Test func alternative_afterEqualsTheRealPlan() async throws {
        let (harness, planning, model) = try await displacedScenario()
        await model.recompute()
        await model.settle()
        let place = try #require(try found(model).places.last)
        await model.choose(place)
        let probed = try #require(preview(model))
        model.requestAccept()
        let created = try #require(await model.confirmAccept())
        #expect(created.start == place.start)
        let range = planning.probeCoverage(for: model.draft).range
        let real = await planning.dayPlans(in: range)
        for shown in probed.draftDays {
            let expected = try #require(real.first { $0.day == shown.day })
            #expect(shown.capacity == expected.capacity, "capacity of \(shown.day)")
            #expect(shown.capacityInput == expected.capacityInput, "capacity input of \(shown.day)")
        }
        #expect(harness.calendarStore.storedEvents.contains { $0.id == created.id })
    }

    @Test func searchWritesNothing() async throws {
        let (harness, _, model) = try await displacedScenario()
        let writes = harness.calendarStore.writes
        await model.recompute()
        await model.settle()
        await model.extendSearch()
        model.requestAccept()
        model.cancelAccept()
        let place = try #require(try found(model).places.first)
        await model.choose(place)
        model.requestAccept()
        model.cancelAccept()
        #expect(harness.calendarStore.writes == writes)
        #expect(harness.calendarStore.storedEvents.count == 1)
    }

    // MARK: Extending

    /// A Thursday draft over a conference that fills every working day up to Friday the 27th: the places of the next 7 days
    /// hold nothing, Monday the 30th is free.
    private func crowdedScenario() async throws -> (harness: ProbeHarness, model: EventProbeModel) {
        let harness = try ProbeHarness()
        for day in [19, 20, 23, 24, 25, 26, 27] {
            harness.store("Konferenz-\(day)", from: harness.at(day, 9), minutes: 540)
        }
        let planning = await harness.makeModel()
        return (harness, make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14))))
    }

    @Test func extend_looksThirteenDaysAhead() async throws {
        let (harness, model) = try await crowdedScenario()
        let writes = harness.calendarStore.writes
        await model.recompute()
        await model.settle()
        let first = try #require(preview(model))
        #expect(first.impact.hasConsequences)
        guard case .none(let rejected, let canExtend) = first.alternatives else {
            Issue.record("expected no alternative within 7 days, got \(first.alternatives)")
            return
        }
        #expect(rejected.isEmpty)
        #expect(canExtend)
        #expect(model.searchSummary?.days == 7)
        #expect(model.searchSummary?.extensionDays == 14)
        await model.extendSearch()
        let result = try found(model)
        // The 30th is 11 days after the draft.
        #expect(result.places.first?.start == harness.at(30, 14))
        #expect(result.places.allSatisfy { $0.impact.score < first.impact.score })
        #expect(!result.canExtend)
        #expect(model.searchSummary?.days == 14)
        #expect(model.searchSummary?.isExtended == true)
        #expect(harness.calendarStore.writes == writes)
        // Nothing more to extend: a second call changes nothing.
        let count = model.checkedCandidateCount
        await model.extendSearch()
        #expect(model.checkedCandidateCount == count)
    }

    @Test func canExtend_isFalseAtTheEndOfTheCoverage() async throws {
        let harness = try ProbeHarness()
        // Monday 7 December is 19 days from today: the period ends on 8 December, the day after the draft.
        harness.store("Morning conference", from: harness.date(12, 7, 9), minutes: 180)
        harness.store("Afternoon conference", from: harness.date(12, 7, 14), minutes: 240)
        harness.store("All-day conference", from: harness.date(12, 8, 9), minutes: 540)
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.date(12, 7, 14)))
        await model.recompute()
        await model.settle()
        let result = try found(model)
        #expect(result.places.count == 1)
        #expect(!result.canExtend)
        #expect(model.searchSummary?.days == 1)
        #expect(model.searchSummary?.extensionDays == nil)
        let coverage = try #require(preview(model)).impact.coverage
        #expect(coverage.kind == .capped)
        #expect(result.places.allSatisfy { PlanDay(date: $0.start, calendar: harness.calendar) <= coverage.range.upperBound })
        // The nearest free hour of the day of the draft, before the seminar.
        #expect(result.places.first?.start == harness.date(12, 7, 13))
    }

    @Test func extend_isClippedToTheCoverage() async throws {
        let harness = try ProbeHarness()
        harness.store("Seminar", from: harness.at(30, 14))
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(30, 14)))
        await model.recompute()
        await model.settle()

        #expect(try found(model).canExtend)
        #expect(model.searchSummary?.days == 7)
        // The coverage ends on December 8: eight following days plus the draft day.
        #expect(model.searchSummary?.extensionDays == 9)

        await model.extendSearch()
        #expect(try found(model).canExtend == false)
        #expect(model.searchSummary?.days == 9)
        #expect(model.searchSummary?.isExtended == true)
        #expect(model.searchSummary?.extensionDays == nil)
    }

    @Test func lastCoveredDay_reportsSameDayOnly() async throws {
        let harness = try ProbeHarness()
        harness.store("Konferenz", from: harness.date(12, 8, 9), minutes: 540)
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.date(12, 8, 14)))
        await model.recompute()
        await model.settle()

        #expect(preview(model)?.alternatives == .none(rejected: [], canExtend: false))
        #expect(model.searchSummary?.days == 0)
        #expect(model.searchSummary?.extensionDays == nil)
    }

    @Test func extending_withNothingToExtend_doesNothing() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        await model.recompute()
        await model.extendSearch()
        #expect(preview(model)?.alternatives == .notSearched)
        #expect(model.checkedCandidateCount == 0)
    }

    // MARK: Rejected

    @Test func rejected_areKeptForTheFootnote() async throws {
        // 1340 minutes of effort until the end of Friday the 20th; the free time until then is 1380 minutes, 40 minutes
        // more than needed. An hour of Thursday takes 20 minutes more than there are.
        let task = ProbeHarness.task("Bericht", due: DueDate(year: 2026, month: 11, day: 20), priority: .p1, estimate: 1340)
        let harness = try ProbeHarness(tasks: [task])
        let planning = await harness.makeModel()
        let model = make(planning, harness.draft("Zahnarzt", from: harness.at(19, 14)))
        await model.recompute()
        let shown = try #require(preview(model))
        #expect(shown.impact.deadlineRisks.count == 1)
        await model.settle()
        let result = try found(model)
        // Monday the 23rd is the nearest place after the deadline; the places before it are checked and rejected.
        #expect(result.places.first?.start == harness.at(23, 14))
        #expect(result.places.allSatisfy { $0.impact.score.newDeadlineRisks == 0 })
        #expect(result.rejected.first?.start == harness.at(19, 11))
        #expect(result.rejected.map(\.start).contains(harness.at(20, 14)))
        for item in result.rejected {
            #expect(item.impact.deadlineRisks.first?.reasons.contains { reason in
                if case .notEnoughTime = reason { return true }
                return false
            } == true)
        }
    }

    // MARK: Input

    @Test func newInput_cancelsARunningSearch() async throws {
        let (harness, _, model) = try await displacedScenario()
        await model.recompute()
        #expect(preview(model)?.alternatives == .searching)
        // Another input before the search has run: nothing of the old search may reach the new result.
        model.draft.moveStart(to: harness.at(19, 10))
        model.inputChanged()
        await model.settle()
        let result = try #require(preview(model))
        #expect(!result.impact.hasConsequences)
        #expect(result.alternatives == .notSearched)
        #expect(model.checkedCandidateCount == 0)
    }

    @Test func aSearchInFlight_isNotWrittenIntoANewResult() async throws {
        let (harness, _, model) = try await displacedScenario()
        await model.recompute()
        // Let the search start, then change the input while it is checking.
        await Task.yield()
        model.draft.moveStart(to: harness.at(19, 10))
        model.inputChanged()
        await model.settle()
        let result = try #require(preview(model))
        #expect(!result.impact.hasConsequences)
        #expect(result.alternatives == .notSearched)
    }

    @Test func aCalendarChange_searchesAgain() async throws {
        let (harness, planning, model) = try await displacedScenario()
        await model.recompute()
        await model.settle()
        #expect(try found(model).places.first?.start == harness.at(19, 13))
        // The sheet watches the shown days (today): another appointment there makes the probe run again, and with it the search.
        let before = model.checkedCandidateCount
        let writes = harness.calendarStore.writes
        harness.store("Zusatz", from: harness.at(18, 16))
        await planning.reload()
        await waitUntil { model.checkedCandidateCount > before }
        await model.settle()
        #expect(try found(model).places.first?.start == harness.at(19, 13))
        #expect(harness.calendarStore.writes == writes)
    }
}
