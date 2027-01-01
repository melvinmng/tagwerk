import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct WorkoutDraftTests {
    private final class Clock {
        var now: Date

        init(now: Date) { self.now = now }
    }

    private let container: ModelContainer
    private let store: IntakeStore
    private let model: CaptureModel
    private let clock: Clock
    private let calendar: Calendar

    init() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        self.calendar = calendar
        let day = PlanDay(year: 2026, month: 11, day: 18).startDate(in: calendar)
        let clock = Clock(now: day.addingTimeInterval(12 * 3_600 + 40 * 60 + 15.5))
        self.clock = clock
        container = try ModelContainerFactory.make(inMemory: true)
        store = IntakeStore(context: container.mainContext)
        let settings = try AppSettings.current(in: container.mainContext)
        let health = FakeHealthStore()
        let mirror = HealthMirror(store: store, health: health, now: { clock.now })
        model = CaptureModel(store: store, mirror: mirror, health: health, settings: settings,
                             calendar: calendar, now: { clock.now }, waitsForHealth: true)
    }

    @Test func onlyChangesToEditableWorkoutFieldsRequireConfirmation() throws {
        let workout = WorkoutValue(id: UUID().uuidString, activity: .cycling, start: clock.now.addingTimeInterval(-3600),
                                   minutes: 37, kilocalories: 250, sourceName: nil, isOwn: true)
        let copy = try #require(WorkoutDraft(model: model, template: workout))
        let originals = [
            WorkoutDraft(model: model, existing: nil),
            WorkoutDraft(model: model, existing: workout),
            WorkoutDraft(model: model, existing: nil, initialActivity: .running, initialMinutes: 37),
            copy
        ]
        clock.now = clock.now.addingTimeInterval(120)
        for original in originals {
            var draft = original
            #expect(!draft.hasChanges(from: original))
            draft.activity = .swimming
            #expect(draft.hasChanges(from: original))
            draft.activity = original.activity
            #expect(!draft.hasChanges(from: original))

            draft.minutes += 5
            #expect(draft.hasChanges(from: original))
            draft.minutes = original.minutes
            #expect(!draft.hasChanges(from: original))

            draft.start = original.start.addingTimeInterval(-60)
            #expect(draft.hasChanges(from: original))
            draft.start = original.start
            #expect(!draft.hasChanges(from: original))
            draft.end = original.end.addingTimeInterval(-60)
            #expect(draft.hasChanges(from: original))
            let minute = try #require(calendar.dateInterval(of: .minute, for: original.end))
            draft.end = minute.start
            #expect(!draft.hasChanges(from: original))

            for text in ["0", "1..2", "0250", "300"] {
                draft.kilocaloriesText = text
                #expect(draft.hasChanges(from: original))
            }
            draft.kilocaloriesText = original.kilocaloriesText
            #expect(!draft.hasChanges(from: original))
        }
    }

    @Test func defaultWorkoutKeepsTheOriginalEndThroughRepeatedDurationChanges() {
        let end = model.entryDate
        var draft = WorkoutDraft(model: model, existing: nil)
        let id = draft.value.id
        #expect(draft.activity == .strength)
        #expect(draft.minutes == 45)
        #expect(draft.start == end.addingTimeInterval(-45 * 60))

        clock.now = end.addingTimeInterval(90)
        for minutes in [60, 20, 45, 80] {
            draft.minutes = minutes
            #expect(draft.start == end.addingTimeInterval(-Double(minutes) * 60))
            #expect(draft.end == end)
            #expect(draft.value.end == end)
            #expect(draft.value.id == id)
        }
    }

    @Test func backfillUsesTheSelectedDaysEntryDateAndTheLastWorkoutDefaults() {
        let latest = WorkoutValue(id: UUID().uuidString, activity: .cycling,
                                  start: clock.now.addingTimeInterval(-35 * 60), minutes: 35,
                                  kilocalories: 120, sourceName: nil, isOwn: true)
        store.addWorkout(latest)
        model.day = model.today.adding(days: -2, calendar: calendar)
        let end = model.entryDate
        #expect(PlanDay(date: end, calendar: calendar) == model.day)

        var draft = WorkoutDraft(model: model, existing: nil)
        #expect(draft.activity == .cycling)
        #expect(draft.minutes == 35)
        #expect(draft.start == end.addingTimeInterval(-35 * 60))
        #expect(draft.value.kilocalories == nil)

        draft.minutes = 55
        #expect(draft.value.start == end.addingTimeInterval(-55 * 60))
        #expect(draft.value.end == end)
    }

    @Test func templateFromAnOlderDayCreatesOnlyAnUnsavedDraftUntilConfirmed() async throws {
        model.day = model.today.adding(days: -14, calendar: calendar)
        let original = WorkoutValue(id: UUID().uuidString, activity: .cycling, start: model.entryDate,
                                    minutes: 37, kilocalories: 240, sourceName: nil, isOwn: true)
        store.addWorkout(original)
        let end = clock.now
        let interval = DateInterval(start: original.start, end: end)
        var draft = try #require(WorkoutDraft(model: model, template: original))
        #expect(draft.activity == .cycling)
        #expect(draft.minutes == 37)
        #expect(draft.value.id != original.id)
        #expect(draft.value.isOwn)
        #expect(draft.value.sourceName == nil)
        #expect(draft.kilocaloriesText.isEmpty)
        #expect(draft.value.kilocalories == nil)
        #expect(draft.start == end.addingTimeInterval(-37 * 60))
        #expect(draft.end == end)
        #expect(!model.isToday)

        clock.now = end.addingTimeInterval(90)
        draft.minutes = 50
        #expect(draft.value.end == end)
        #expect(store.workouts(in: interval) == [original])
        #expect(model.undo == nil)

        await model.saveWorkout(draft.value, original: nil)
        #expect(store.workouts(in: interval) == [original, draft.value])
        await model.undoLast()
        #expect(store.workouts(in: interval) == [original])
    }

    @Test func importedWorkoutCannotBeUsedAsATemplate() {
        let imported = WorkoutValue(id: UUID().uuidString, activity: .running, start: clock.now,
                                    minutes: 30, kilocalories: 220, sourceName: "Apple Watch", isOwn: false)
        #expect(WorkoutDraft(model: model, template: imported) == nil)
    }

    @Test func siriPrefillUsesItsExactDurationAndKeepsTheProposedEnd() throws {
        let environment = try AppEnvironment(modelContainer: ModelContainerFactory.make(inMemory: true),
                                             notificationCenter: FakeNotificationCenter(), health: FakeHealthStore(),
                                             reminderStore: InMemoryReminderStore())
        IntentServices(environment: environment).openWorkout(activity: .running, minutes: 37)
        #expect(environment.router.takeRequest(setupCompleted: true)?.route == .captureWorkout)
        guard case let .workout(activity, minutes)? = environment.router.takeCapturePrefill() else {
            Issue.record("Expected the workout prefill from the Siri shortcut.")
            return
        }

        var draft = WorkoutDraft(model: model, existing: nil, initialActivity: activity, initialMinutes: minutes)
        let end = model.entryDate
        #expect(draft.activity == .running)
        #expect(draft.minutes == 37)
        #expect(draft.start == end.addingTimeInterval(-37 * 60))

        draft.minutes = 50
        #expect(draft.value.start == end.addingTimeInterval(-50 * 60))
        #expect(draft.value.end == end)
    }

    @Test func manualStartRemainsFixedThroughLaterDurationChanges() {
        var draft = WorkoutDraft(model: model, existing: nil)
        let proposedStart = draft.start
        draft.start = proposedStart
        #expect(draft.keepsProposedEnd)

        let chosenStart = proposedStart.addingTimeInterval(-30 * 60)
        draft.start = chosenStart
        #expect(!draft.keepsProposedEnd)
        for minutes in [25, 55] {
            draft.minutes = minutes
            #expect(draft.value.start == chosenStart)
            #expect(draft.end == chosenStart.addingTimeInterval(Double(minutes) * 60))
        }

        draft.start = proposedStart
        draft.minutes = 30
        #expect(draft.value.start == proposedStart)
        #expect(!draft.keepsProposedEnd)
    }

    @Test func onlyChangingAnEndpointSwitchesWhichTimeStaysFixed() {
        var draft = WorkoutDraft(model: model, existing: nil, initialMinutes: 37)
        let end = clock.now.addingTimeInterval(-2 * 3_600)
        draft.end = end
        #expect(draft.minutes == 37)
        #expect(draft.start == end.addingTimeInterval(-37 * 60))

        let calculatedStart = draft.start
        draft.start = calculatedStart
        draft.minutes = 60
        #expect(draft.end == end)
        #expect(draft.start == end.addingTimeInterval(-3_600))

        let start = end.addingTimeInterval(-45 * 60)
        draft.start = start
        let calculatedEnd = draft.end
        draft.end = calculatedEnd
        draft.minutes = 20
        #expect(draft.start == start)
        #expect(draft.end == start.addingTimeInterval(20 * 60))

        draft.end = end
        draft.minutes = 30
        #expect(draft.value.start == end.addingTimeInterval(-30 * 60))
        #expect(draft.value.end == end)
    }

    @Test func shorteningAWorkoutWithAFutureEndRequiresAValidStart() {
        var draft = WorkoutDraft(model: model, existing: nil, initialMinutes: 45)
        draft.start = clock.now.addingTimeInterval(-15 * 60)
        #expect(draft.end == clock.now.addingTimeInterval(30 * 60))
        #expect(draft.startError(at: clock.now) == nil)

        draft.end = clock.now.addingTimeInterval(10 * 60)
        draft.minutes = 5
        #expect(draft.startError(at: clock.now) != nil)
        draft.minutes = 10
        #expect(draft.start == clock.now)
        #expect(draft.startError(at: clock.now) == nil)
    }

    @Test func chosenEndAcrossMidnightSurvivesSavingAndEditing() async throws {
        let midnight = calendar.startOfDay(for: clock.now)
        let locale = Locale(identifier: "de_DE")
        var draft = WorkoutDraft(model: model, existing: nil, initialActivity: .running, initialMinutes: 45, locale: locale)
        draft.kilocaloriesText = "239,006"
        draft.end = midnight.addingTimeInterval(10 * 60)
        #expect(draft.start == midnight.addingTimeInterval(-35 * 60))
        await model.saveWorkout(draft.value, original: nil)

        let reader = IntakeStore(context: ModelContext(container))
        let saved = try #require(reader.latestWorkout())
        var reopened = WorkoutDraft(model: model, existing: saved, locale: locale)
        #expect(reopened.value == draft.value)
        #expect(reopened.start == draft.start)
        #expect(reopened.end == draft.end)

        reopened.end = midnight.addingTimeInterval(5 * 60)
        reopened.minutes = 25
        await model.saveWorkout(reopened.value, original: saved)
        let interval = DateInterval(start: midnight.addingTimeInterval(-3_600), end: clock.now)
        let records = IntakeStore(context: ModelContext(container)).workouts(in: interval)
        #expect(records.count == 1)
        let edited = try #require(records.first)
        let finalDraft = WorkoutDraft(model: model, existing: edited, locale: locale)
        #expect(finalDraft.value.id == saved.id)
        #expect(finalDraft.activity == .running)
        #expect(finalDraft.kilocaloriesText == "239,006")
        #expect(finalDraft.minutes == 25)
        #expect(finalDraft.start == midnight.addingTimeInterval(-20 * 60))
        #expect(finalDraft.end == midnight.addingTimeInterval(5 * 60))
    }

    @Test func durationChangesCanMoveTheStartAcrossMidnightInBothDirections() {
        let midnight = calendar.startOfDay(for: clock.now)
        let end = midnight.addingTimeInterval(10 * 60)
        clock.now = end
        var draft = WorkoutDraft(model: model, existing: nil, initialMinutes: 5)
        #expect(draft.start == midnight.addingTimeInterval(5 * 60))

        draft.minutes = 25
        #expect(draft.value.start == midnight.addingTimeInterval(-15 * 60))
        #expect(draft.value.end == end)

        draft.minutes = 5
        #expect(draft.value.start == midnight.addingTimeInterval(5 * 60))
        #expect(draft.value.end == end)
    }

    @Test func durationChangesPreserveLocalizedEnergyAndTheProposedEnd() {
        let locale = Locale(identifier: "de_DE")
        var draft = WorkoutDraft(model: model, existing: nil, locale: locale)
        let end = draft.end
        draft.kilocaloriesText = "239,006"
        draft.minutes = 60
        #expect(draft.energy.error == nil)
        #expect(draft.value.end == end)
        #expect(draft.value.kilocalories == 239.006)
        let reopened = WorkoutDraft(model: model, existing: draft.value, locale: locale)
        #expect(reopened.kilocaloriesText == "239,006")
        #expect(reopened.value == draft.value)
        draft.kilocaloriesText = "-1"
        #expect(draft.energy.error != nil)
    }

    @Test func existingWorkoutKeepsItsStartWhenTheDurationChanges() {
        let workout = WorkoutValue(id: UUID().uuidString, activity: .swimming,
                                   start: clock.now.addingTimeInterval(-86_400), minutes: 45,
                                   kilocalories: 250, sourceName: nil, isOwn: true)
        var draft = WorkoutDraft(model: model, existing: workout)
        #expect(!draft.keepsProposedEnd)
        #expect(draft.value == workout)

        for minutes in [60, 20] {
            draft.minutes = minutes
            #expect(draft.value.id == workout.id)
            #expect(draft.value.start == workout.start)
            #expect(draft.end == workout.start.addingTimeInterval(Double(minutes) * 60))
        }
    }
}
