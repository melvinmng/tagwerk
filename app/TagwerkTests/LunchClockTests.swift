import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct LunchClockTests {
    private let calendar = testCalendar()

    private func planner(on day: PlanDay, context: ModelContext) throws -> PlanningModel {
        let settings = try AppSettings.current(in: context)
        settings.bufferMinutes = 0
        settings.lunchStartMinutes = 720
        settings.lunchDurationMinutes = 60
        let store = FakeCalendarStore()
        let plans = PlanStore(context: context)
        plans.setOverride(.hours(WorkHours(startMinutes: 540, endMinutes: 1080)), on: day)
        let blocks = BlockPlanner(store: store, planStore: plans, links: EventLinkStore(context: context),
                                  settings: settings, calendar: calendar)
        let midnight = day.startDate(in: calendar)
        return PlanningModel(taskList: TaskListModel(providers: [], now: { midnight }, calendar: calendar),
                             calendarStore: store, reminderStore: FakeAccessStore(), planStore: plans,
                             efforts: RecurringEffortStore(context: context), blocks: blocks, settings: settings,
                             marks: EventMarkStore(context: context), now: { midnight }, calendar: calendar)
    }

    @Test(arguments: [
        PlanDay(year: 2026, month: 3, day: 29),
        PlanDay(year: 2026, month: 10, day: 25),
        PlanDay(year: 2026, month: 11, day: 1),
    ])
    func berlinLunchKeepsItsClockTimeAfterDragAndConfirmation(day: PlanDay) async throws {
        // Keep the in-memory SwiftData container alive for the entire test.
        let container = try ModelContainerFactory.make(inMemory: true)
        defer { withExtendedLifetime(container) {} }
        let model = try planner(on: day, context: container.mainContext)
        let offset = day.month == 3 ? -60 : (day.month == 10 ? 60 : 0)
        #expect(day.dayLengthMinutes(in: calendar) == 1440 + offset)

        @MainActor
        func checkLunch(at wallStart: Int) async throws -> Range<Int> {
            let plans = await model.dayPlans(in: day...day)
            let plan = try #require(plans.first)
            let start = wallStart + offset
            let range = start..<(start + 60)
            let before = (540 + offset)..<start
            let after = range.upperBound..<(1080 + offset)
            #expect(model.lunch(on: day) == wallStart..<(wallStart + 60))
            #expect(model.gridEntries(for: plan) == [.lunch(day: day, range: range)])
            #expect(model.timelineWithGaps(for: plan) == [
                .gap(before), .lunch(startMinutes: start, minutes: 60), .gap(after),
            ])
            #expect(plan.capacity.breakdown.lunchMinutes == 60)
            #expect(plan.capacity.freeMinutes == before.count + after.count)
            for locale in [Locale(identifier: "de_DE"), Locale(identifier: "en_US")] {
                let displayed = DateText.time(elapsedMinutes: start, on: day, calendar: calendar, locale: locale)
                #expect(displayed == DateText.time(minutes: wallStart, calendar: calendar, locale: locale))
            }
            return range
        }

        let original = try await checkLunch(at: 720)
        let target = (750 + offset)..<(810 + offset)
        let proposal = try #require(model.storeGridLunch(target, replacing: original, on: day))
        #expect(proposal.range == 750..<810)
        #expect(model.storeGridLunch(original, replacing: original, on: day) == nil)
        #expect(model.settings.lunchStartMinutes == 720)
        _ = try await checkLunch(at: 750)

        await model.applyLunchDefault(proposal)
        #expect(!model.hasOwnLunch(on: day))
        #expect(model.settings.lunchStartMinutes == 750)
        #expect(model.settings.lunchDurationMinutes == 60)
        let tomorrow = day.adding(days: 1, calendar: calendar)
        #expect(model.elapsedLunch(on: tomorrow) == 750..<810)
        _ = try await checkLunch(at: 750)

        // A work window ending at 13:00 exposes even a one-hour shift in capacity.
        model.planStore.setOverride(.hours(WorkHours(startMinutes: 540, endMinutes: 780)), on: day)
        let shortened = await model.dayPlans(in: day...day)
        let plan = try #require(shortened.first)
        #expect(plan.capacity.breakdown.lunchMinutes == 30)
        #expect(plan.capacity.freeMinutes == 210)
        #expect(model.gaps(for: plan) == [(540 + offset)..<(750 + offset)])
    }

    @Test(arguments: [3, 10])
    func editorAndGridUseLocalMidnightAsTheEndOfDay(month: Int) throws {
        let day = PlanDay(year: 2026, month: month, day: month == 3 ? 29 : 25)
        // Keep the in-memory SwiftData container alive for the entire test.
        let container = try ModelContainerFactory.make(inMemory: true)
        defer { withExtendedLifetime(container) {} }
        let model = try planner(on: day, context: container.mainContext)
        let midnight = day.dayLengthMinutes(in: calendar)
        let edited = model.storeLunch(startMinutes: 1425, minutes: 30, on: day)
        #expect(edited.range == 1410..<1440)
        let original = (midnight - 30)..<midnight
        let resized = try #require(model.storeGridLunch((midnight - 45)..<midnight, replacing: original, on: day))
        #expect(resized.range == 1395..<1440)
    }

    @Test func fallBackDragCannotSilentlySwitchToTheFirstOccurrence() throws {
        let day = PlanDay(year: 2026, month: 10, day: 25)
        // Keep the in-memory SwiftData container alive for the entire test.
        let container = try ModelContainerFactory.make(inMemory: true)
        defer { withExtendedLifetime(container) {} }
        let model = try planner(on: day, context: container.mainContext)
        let original = try #require(model.elapsedLunch(on: day))
        #expect(model.storeGridLunch(195..<225, replacing: original, on: day) == nil)
        #expect(!model.hasOwnLunch(on: day))
        let spanning = try #require(model.storeGridLunch(90..<270, replacing: original, on: day))
        #expect(spanning.range == 90..<210)
        #expect(model.elapsedLunch(on: day) == 90..<270)
    }
}
