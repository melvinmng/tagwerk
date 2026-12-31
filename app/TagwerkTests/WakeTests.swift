import Foundation
import Testing
import UIKit
@testable import Tagwerk

struct WakeTests {
    @MainActor @Test func eachChallengeHasADistinctAvailableSymbol() {
        let symbols = WakeChallenge.allCases.map(\.symbol)
        #expect(Set(symbols).count == WakeChallenge.allCases.count)
        for symbol in symbols { #expect(UIImage(systemName: symbol) != nil, "Missing symbol: \(symbol)") }
    }

    @Test(arguments: 1...5) func challengeTargetsFollowDifficulty(level: Int) {
        #expect(WakeStep(kind: .steps, difficulty: level).motionGoal == level * 10)
        #expect(WakeStep(kind: .squat, difficulty: level).motionGoal == level * 2)
        #expect(WakeStep(kind: .shake, difficulty: level).motionGoal == level * 4)
        #expect(WakeStep(kind: .photo, difficulty: level).captureGoal == [1, 1, 2, 2, 3][level - 1])
        for kind in WakeChallenge.allCases {
            #expect(!WakeStep(kind: kind, difficulty: level).challengeSummary.isEmpty)
        }
    }

    @Test(arguments: 1...5) func calculationExamplesMatchAlarmPuzzles(level: Int) throws {
        let step = WakeStep(kind: .math, difficulty: level)
        let example = try #require(step.challengeExample)
        let question = step.calculation(left: 6, right: 7)
        #expect(question.prompt == ["6 + 7", "19 + 14", "32 + 21", "45 × 7", "58 × 7"][level - 1])
        #expect(question.answer == ["13", "33", "53", "315", "406"][level - 1])
        #expect(example.contains(question.prompt))
        let sign = WakeStep(kind: .symbol, difficulty: level)
        let signExample = try #require(sign.challengeExample)
        #expect(signExample.contains(sign.missingSign(left: 6, right: 7, plus: true)))
        #expect(sign.missingSign(left: 6, right: 7, plus: false).hasSuffix("= \([-1, 5, 11, 17, 23][level - 1])"))
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    @Test func fireLabelsCountCalendarDaysAcrossSpringClockChange() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 23, minute: 59)))
        let midnight = calendar.startOfDay(for: now)
        for (offset, expected) in ["heute", "in 1 Tag", "in 2 Tagen", "in 3 Tagen"].enumerated() {
            let fire = try #require(calendar.date(byAdding: .day, value: offset, to: midnight))
            #expect(WakeFireText.day(fire, now: now, calendar: calendar) == expected)
        }
        let later = try #require(calendar.date(byAdding: .day, value: 4, to: midnight))
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: calendar.timeZone)
        #expect(WakeFireText.day(later, now: now, calendar: calendar) == later.formatted(style))
    }

    @Test func alarmDaysStartAtLocalMidnightAcrossTheAutumnClockChange() throws {
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 0, minute: 5)))
        let late = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 23, minute: 55)))
        #expect(late.timeIntervalSince(start) > 24 * 3600)
        #expect(WakeFireText.day(late, now: start, calendar: calendar) == "heute")
        let midnight = try #require(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: late)))
        #expect(WakeFireText.day(midnight, now: late, calendar: calendar) == "in 1 Tag")
    }

    @Test func nextAlarmCountdownUsesElapsedMinutesEvenWhenTheClockChanges() throws {
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 1, minute: 59)))
        let fire = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 3)))
        let oneMinute = Duration.seconds(60).formatted(.units(allowed: [.minutes], width: .abbreviated))
        #expect(WakeFireText.remaining(fire, now: start) == "Noch \(oneMinute)")
        #expect(WakeFireText.remaining(fire, now: start.addingTimeInterval(59)) == "Noch \(oneMinute)")
        #expect(WakePlan().customTitle == nil)
        #expect(WakePlan(title: " Training ").customTitle == "Training")
    }

    @Test func editorProtectsOnlyOutstandingChangesAcrossEntryPoints() throws {
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: .now))
        let step = WakeStep(kind: .math)
        let series = WakePlan(weekdays: Set(1...7), options: WakeOptions(steps: [step]),
                              exception: .init(date: tomorrow, options: WakeOptions(steps: [WakeStep(kind: .typing)])))
        for opening in [WakePlan(), series, series.duplicate(), series.editingOccurrence(on: tomorrow), WakePlan(date: tomorrow)] {
            var draft = opening
            #expect(!draft.hasEditorChanges(from: opening))
            draft.time += 1
            #expect(draft.hasEditorChanges(from: opening))
            draft.time -= 1
            draft.weekdays.formSymmetricDifference([3])
            #expect(draft.hasEditorChanges(from: opening))
            draft.weekdays = opening.weekdays
            draft.options.steps.append(WakeStep(kind: .code))
            #expect(draft.hasEditorChanges(from: opening))
            draft.options.steps.removeLast()
            #expect(!draft.hasEditorChanges(from: opening))
            draft.enabled.toggle()
            #expect(draft.hasEditorChanges(from: opening))
        }
    }

    @Test func editorComparesOnlyVisibleScheduleDates() {
        let opening = WakePlan(date: .now)
        var draft = opening
        draft.date = Calendar.current.startOfDay(for: opening.date)
        #expect(!draft.hasEditorChanges(from: opening))
        draft.date = opening.date.addingTimeInterval(48 * 3600)
        #expect(draft.hasEditorChanges(from: opening))
        draft.weekdays = [3]
        var series = opening
        series.weekdays = draft.weekdays
        #expect(!draft.hasEditorChanges(from: series))
    }

    @Test func newAlarmStartsTodayAndExplicitTomorrowIsPreserved() throws {
        let start = Date.now
        let plan = WakePlan()
        #expect((start...Date.now).contains(plan.date))
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: start))
        #expect(WakePlan(date: tomorrow).date == tomorrow)
    }

    @Test func editingYesterdayUsesTheDisplayedDayWithoutAdvancingPastTimesToTomorrow() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 9, minute: 30)))
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: now))
        let original = WakePlan(time: 420, date: yesterday)
        var draft = original.editingDraft(now: now, calendar: calendar)
        #expect(draft.id == original.id)
        #expect(original.date == yesterday)
        #expect(draft.date == calendar.startOfDay(for: now))
        #expect(draft.next(after: now, calendar: calendar) == nil)
        draft.time = 12 * 60
        #expect(draft.next(after: now, calendar: calendar) == WakePlan.at(720, on: now, calendar: calendar))
        #expect(original.next(after: now, calendar: calendar) == nil)
    }

    @Test func changingTimeReactivatesDisabledAlarmsAndPicksTheNextValidDay() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 10)))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let plan = WakePlan(enabled: false, time: 420, date: now)
        var edit = plan
        edit.time = 480
        let earlier = edit.activatingEdits(since: plan, now: now, calendar: calendar)
        #expect(earlier.enabled)
        #expect(earlier.next(after: now, calendar: calendar) == WakePlan.at(480, on: tomorrow, calendar: calendar))
        edit.time = 720
        let later = edit.activatingEdits(since: plan, now: now, calendar: calendar)
        #expect(later.next(after: now, calendar: calendar) == WakePlan.at(720, on: now, calendar: calendar))
        #expect(!later.settingEnabled(false, now: now, calendar: calendar).enabled)
        #expect(plan.activatingEdits(since: plan, now: now, calendar: calendar) == plan)
    }

    @Test func openingTheEditorPreservesExplicitDatesAndDoesNotActivateDisabledAlarms() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 23, minute: 59)))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let future = WakePlan(time: 360, date: tomorrow)
        #expect(future.editingDraft(now: now, calendar: calendar) == future)
        let disabled = WakePlan(enabled: false, date: now)
        let afterMidnight = disabled.editingDraft(now: calendar.startOfDay(for: tomorrow), calendar: calendar)
        #expect(calendar.isDate(afterMidnight.date, inSameDayAs: tomorrow))
        #expect(!afterMidnight.enabled)
        #expect(afterMidnight.next(after: tomorrow, calendar: calendar) == nil)
        let weekly = WakePlan(weekdays: [1, 4], date: now)
        #expect(weekly.editingDraft(now: tomorrow, calendar: calendar) == weekly)
    }

    @Test(arguments: [false, true]) func changedSettingsActivateTheAlarmRegardlessOfItsPreviousState(enabled: Bool) throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 5)))
        let original = WakePlan(enabled: enabled, date: now, options: WakeOptions(steps: [WakeStep(kind: .math)]))
        func check(_ edit: (inout WakePlan) -> Void) {
            var draft = original
            edit(&draft)
            let result = draft.activatingEdits(since: original, now: now, calendar: calendar)
            draft.enabled = true
            #expect(result == draft)
        }
        check { $0.time += 15 }
        check { $0.options.steps[0].difficulty += 1 }
        check { $0.options.steps.removeAll() }
        check { $0.options.verify = true }
        check { $0.options.volume = 0.1 }
        check { $0.options.sound = WakeSound.dawn.rawValue }
        check { $0.title = "Frühdienst" }
        check { $0.weekdays = [2, 3, 5] }
        check { $0.date = now.addingTimeInterval(86400) }
    }

    @Test func unchangedEditsAndAnExplicitSwitchOffRemainDisabled() {
        let now = Date.now
        let original = WakePlan(enabled: false, weekdays: [2, 3, 4])
        var draft = original
        draft.options.steps.append(WakeStep(kind: .math))
        draft.options.steps.removeAll()
        #expect(!draft.activatingEdits(since: original, now: now).enabled)
        draft.time += 15
        let active = draft.activatingEdits(since: original, now: now)
        let off = active.settingEnabled(false, now: now)
        #expect(!off.activatingEdits(since: active, now: now).enabled)
        #expect(!off.activatingEdits(since: off, now: now).enabled)
        draft = off
        draft.options.verify = true
        #expect(draft.activatingEdits(since: off, now: now).enabled)
        #expect(!off.duplicate().activatingEdits(since: off, now: now).enabled)
    }

    @Test func editingAnExpiredChallengeUsesTheNextLocalTimeAndRespectsAnExplicitDate() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 18)))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let original = WakePlan(enabled: false, time: 420, date: now)
        var draft = original
        draft.options.steps = [WakeStep(kind: .math)]
        let active = draft.activatingEdits(since: original, now: now, calendar: calendar)
        #expect(active.next(after: now, calendar: calendar) == WakePlan.at(420, on: tomorrow, calendar: calendar))
        var scheduledTomorrow = original
        scheduledTomorrow.date = tomorrow
        draft.time = 8 * 60
        let invalid = draft.activatingEdits(since: scheduledTomorrow, now: now, calendar: calendar)
        #expect(invalid.enabled && invalid.date == now)
        #expect(invalid.next(after: now, calendar: calendar) == nil)
        draft.date = try #require(calendar.date(byAdding: .day, value: 4, to: now))
        #expect(draft.activatingEdits(since: original, now: now, calendar: calendar).date == draft.date)
    }

    @Test func activatingAnEditedSeriesKeepsSkippedDaysAndOneOffSettings() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 4, day: 19, hour: 5)))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let special = WakePlan.Exception(date: WakePlan.at(500, on: tomorrow, calendar: calendar), options: WakeOptions())
        let original = WakePlan(enabled: false, weekdays: Set(1...7), exception: special, skippedDays: [now])
        var draft = original
        draft.time += 20
        let result = draft.activatingEdits(since: original, now: now, calendar: calendar)
        #expect(result.enabled)
        #expect(result.skippedDays == original.skippedDays && result.exception == special)
        #expect(result.next(after: now, calendar: calendar) == special.date)
    }

    @Test func duplicateKeepsRegularSettingsWithIndependentChallengeIdentities() throws {
        let day = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 28)))
        let steps = [WakeStep(kind: .code, repetitions: 2, barcode: "1234"),
                     WakeStep(kind: .photo, difficulty: 4, reference: Data([2, 4, 6]))]
        let options = WakeOptions(steps: steps, random: true, snooze: 7, limit: 3, verify: true, delay: 8,
                                  verificationStep: WakeStep(kind: .hunt, targets: [.lamp]), boost: false,
                                  volume: 0.4, sound: WakeSound.dawn.rawValue)
        let special = WakePlan.Exception(date: WakePlan.at(600, on: day, calendar: calendar), options: WakeOptions())
        let skipped = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let original = WakePlan(title: "Training", enabled: false, time: 480, weekdays: [1, 2], date: day,
                                options: options, exception: special, skippedDays: [skipped])
        let copy = original.duplicate()
        #expect(copy.id != original.id)
        #expect(copy.exception == nil)
        #expect(copy.skippedDays == nil)
        #expect(copy.title == original.title && copy.enabled == original.enabled)
        #expect(copy.time == original.time && copy.weekdays == original.weekdays && copy.date == day)
        let oldIDs = Set(steps.map(\.id) + [try #require(options.verificationStep?.id)])
        let newIDs = Set(copy.options.steps.map(\.id) + [try #require(copy.options.verificationStep?.id)])
        #expect(newIDs.count == 3 && newIDs.isDisjoint(with: oldIDs))
        try #require(copy.options.steps.count == steps.count)
        var expected = options
        for index in expected.steps.indices {
            expected.steps[index].id = copy.options.steps[index].id
        }
        expected.verificationStep?.id = try #require(copy.options.verificationStep?.id)
        #expect(copy.options == expected)
    }

    @Test func alarmListOrdersByNextOccurrenceAcrossMidnight() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10)))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let evening = WakePlan(time: 23 * 60, date: now)
        let morning = WakePlan(time: 7 * 60, date: tomorrow)
        let daily = WakePlan(time: 8 * 60, weekdays: Set(1...7))
        let first = WakePlan(time: 690, date: now)
        let second = WakePlan(time: 695, date: now)
        let third = WakePlan(time: 700, date: now)
        let off = WakePlan(enabled: false, time: 360, date: now)
        let expired = WakePlan(time: 540, date: now)
        let plans = [expired, daily, morning, second, third, evening, first, off]
        let entries = WakeListEntry.ordered(plans, after: now, calendar: calendar)
        #expect(entries.map(\.plan) == [first, second, third, evening, morning, daily, off, expired])
        let skipped = try #require(daily.skipping(WakePlan.at(480, on: tomorrow, calendar: calendar), after: now, calendar: calendar))
        let noon = WakePlan(time: 720, date: tomorrow)
        let updated = WakeListEntry.ordered([skipped, noon], after: now, calendar: calendar)
        #expect(updated.map(\.plan) == [noon, skipped])
    }

    @Test func matchingAlarmsUseTheDraftsDateAndExcludeTheDraftItself() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 27)))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let draft = WakePlan(time: 420, date: tomorrow)
        let oneOff = WakePlan(title: "Backup", time: 420, date: tomorrow)
        let daily = WakePlan(title: "Work", time: 420, weekdays: Set(1...7))
        let disabled = WakePlan(enabled: false, time: 420, date: tomorrow)
        let differentDate = WakePlan(time: 420, date: now)
        let differentTime = WakePlan(time: 421, date: tomorrow)
        let plans = [draft, oneOff, daily, disabled, differentDate, differentTime]

        let preview = try #require(WakeSchedulePreview(plan: draft, after: now, among: plans, calendar: calendar))
        #expect(preview.fire == WakePlan.at(420, on: tomorrow, calendar: calendar))
        #expect(daily.next(after: now, calendar: calendar) == WakePlan.at(420, on: now, calendar: calendar))
        #expect(preview.matchingAlarms == [oneOff, daily])
        #expect(WakeSchedulePreview(plan: disabled, after: now, among: plans, calendar: calendar) == nil)
        #expect(WakeSchedulePreview(plan: draft, after: preview.fire, among: plans, calendar: calendar) == nil)
    }

    @Test func matchingAlarmsRespectSkipsAndOverridesOnBothSchedules() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 21)))
        let skippedDay = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let nextDay = try #require(calendar.date(byAdding: .day, value: 2, to: now))
        let laterDay = try #require(calendar.date(byAdding: .day, value: 3, to: now))
        let fire = WakePlan.at(480, on: nextDay, calendar: calendar)
        let days = Set(1...7)
        let override = WakePlan.Exception(date: fire, options: WakeOptions())
        let draft = WakePlan(time: 420, weekdays: days, exception: override, skippedDays: [skippedDay])
        let matchingOverride = WakePlan(time: 510, weekdays: days, exception: override)
        let movedOverride = WakePlan.Exception(date: WakePlan.at(510, on: nextDay, calendar: calendar), options: WakeOptions())
        let moved = WakePlan(time: 480, weekdays: days, exception: movedOverride)
        let skipped = WakePlan(time: 480, weekdays: days, exception: override, skippedDays: [nextDay])
        let regularTime = WakePlan(time: 420, date: nextDay)
        let laterMatch = WakePlan(time: 420, date: laterDay)

        let plans = [matchingOverride, moved, skipped, regularTime, laterMatch]
        let preview = try #require(WakeSchedulePreview(plan: draft, after: now, among: plans,
                                                      calendar: calendar))
        #expect(preview.fire == fire)
        #expect(preview.matchingAlarms == [matchingOverride])
        let later = try #require(WakeSchedulePreview(plan: draft, after: fire, among: plans, calendar: calendar))
        #expect(later.matchingAlarms == [laterMatch])
    }

    @Test func matchingAlarmsForAnEditedOccurrenceUseOnlyItsSelectedDay() throws {
        let calendar = Calendar.current
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 27)))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let series = WakePlan(time: 420, weekdays: Set(1...7))
        var draft = series.editingOccurrence(on: tomorrow)
        draft.time = 480
        let result = series.changingOccurrence(to: draft)
        let earlier = WakePlan(time: 420, date: now)
        let matching = WakePlan(time: 480, date: tomorrow)
        let plans = [series, earlier, matching]

        let preview = try #require(WakeSchedulePreview(plan: result, on: tomorrow, after: now,
                                                      among: plans, calendar: calendar))
        #expect(result.next(after: now, calendar: calendar) == WakePlan.at(420, on: now, calendar: calendar))
        #expect(preview.fire == WakePlan.at(480, on: tomorrow, calendar: calendar))
        #expect(preview.matchingAlarms == [matching])
        #expect(WakeSchedulePreview(plan: result, on: tomorrow, after: preview.fire,
                                    among: plans, calendar: calendar) == nil)
    }

    @Test func noChallengeByDefault() {
        let options = WakeOptions()
        #expect(options.sequence().isEmpty)
        #expect(options.verification == nil)
        #expect(options.ready)
    }

    @Test func orderedRepetitionsKeepTheirOwnDifficulty() {
        let first = WakeStep(kind: .math, difficulty: 4, repetitions: 2)
        let second = WakeStep(kind: .memory, difficulty: 1)
        let options = WakeOptions(steps: [first, second])
        #expect(options.sequence() == [first, first, second])
    }

    @Test func randomPicksOneWholeStep() {
        let options = WakeOptions(steps: [WakeStep(kind: .math, repetitions: 2), WakeStep(kind: .shake, repetitions: 4)], random: true)
        for _ in 0..<20 {
            let result = options.sequence()
            #expect(result.map(\.kind) == [.math,.math] || result.map(\.kind) == [.shake,.shake,.shake,.shake])
        }
    }

    @Test func independentCheckNeverRepeats() throws {
        for delay in 1...30 {
            var options = WakeOptions(verify: true, delay: delay)
            let confirmation = try #require(options.verification)
            #expect(confirmation.steps.isEmpty && confirmation.limit == 0)
            #expect(confirmation.verification == nil)
            options.verificationStep = WakeStep(kind: .typing, repetitions: 3)
            let challenge = try #require(options.verification)
            #expect(challenge.sequence().count == 3)
            #expect(challenge.verification == nil)
        }
    }

    @Test func configurationRequiresLocalReferences() {
        for kind in [WakeChallenge.code, .photo, .hunt] {
            let step = WakeStep(kind: kind)
            #expect(step.missingSetup != nil)
            #expect(!WakeOptions(steps: [step]).ready)
            #expect(!WakeOptions(verify: true, verificationStep: step).ready)
            #expect(WakeOptions(verificationStep: step).ready)
        }
        #expect(WakeStep(kind: .hunt, targets: [.chair]).missingSetup == nil)
        #expect(WakeStep(kind: .photo, reference: Data([1])).missingSetup == nil)
        #expect(WakeStep(kind: .code, barcode: "1234").missingSetup == nil)
        #expect(WakeStep(kind: .hunt, targets: [.chair]).ready)
        #expect(WakeStep(kind: .code, barcode: "1234").ready)
    }

    @Test func onlyDurableTargets() {
        #expect(Set(HomeObject.allCases) == [.chair,.table,.bed,.sofa,.clock,.toilet,.lamp,.sink])
        #expect(HomeObject.sofa.matches("couch"))
        #expect(!HomeObject.table.matches("vegetable"))
    }

    @Test func singleOccurrenceKeepsSeriesAndOtherSteps() throws {
        let cal = Calendar.current
        let date = try #require(cal.date(byAdding: .day, value: 1, to: .now))
        let week = try #require(cal.date(byAdding: .day, value: 7, to: date))
        let base = WakePlan(time: 420, weekdays: [cal.component(.weekday, from: date)], options: WakeOptions(steps: [.init(kind: .math)]))
        var draft = base.editingOccurrence(on: date)
        draft.time = 480
        draft.options.steps = []
        let updated = base.changingOccurrence(to: draft)
        #expect(updated.id == base.id && base.exception == nil)
        #expect(updated.occurrence(on: date) == WakePlan.at(480, on: date))
        #expect(updated.occurrence(on: week) == WakePlan.at(420, on: week))
        #expect(updated.editingOccurrence(on: date).options.steps.isEmpty)
        #expect(updated.editingOccurrence(on: week).options == base.options)
        #expect(try JSONDecoder().decode(WakePlan.self, from: JSONEncoder().encode(updated)) == updated)
    }

    @Test func nextAcrossDSTAndPastOneShot() throws {
        let today = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 21)))
        let expected = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 7)))
        var plan = WakePlan(time: 420, weekdays: [1])
        #expect(plan.next(after: today, calendar: calendar) == expected)
        plan.enabled = false
        #expect(plan.next(after: today, calendar: calendar) == nil)
        #expect(WakePlan(date: today).next(after: today, calendar: calendar) == nil)
    }

    @Test func motionRequiresDistinctMovements() {
        var counter = MotionCounter()
        for i in 0...5 { counter.record(vertical: 0, force: 2, time: Double(i)/20, squat: false) }
        #expect(counter.count == 1)
        counter.record(vertical: -0.5, force: 1, time: 2, squat: true)
        counter.record(vertical: 0.5, force: 1, time: 2.1, squat: true)
        #expect(counter.count == 1)
        counter.record(vertical: 0.5, force: 1, time: 3, squat: true)
        #expect(counter.count == 1)
    }

    @Test func squatNeedsDepthAndControlledReturn() {
        var counter = MotionCounter()
        var time = 0.0
        func segment(_ acceleration: Double, _ samples: Int, rotation: Double = 0) {
            for _ in 0..<samples {
                time += 0.04
                counter.record(vertical: acceleration, force: abs(acceleration), time: time, squat: true, rotation: rotation)
            }
        }
        func cycle(_ samples: Int, rotation: Double = 0) {
            segment(0, 10)
            segment(-0.2, samples, rotation: rotation)
            segment(0.2, samples * 2)
            segment(-0.2, samples)
            segment(0, 10)
        }
        cycle(4)
        cycle(10, rotation: 4)
        #expect(counter.count == 0)
        cycle(10)
        cycle(10)
        #expect(counter.count == 2)
        segment(-0.2, 10)
        segment(0.2, 10)
        segment(0, 10)
        #expect(counter.count == 2)
    }

    @Test func reenablePastOneShotChoosesNextLocalTime() throws {
        let cal = calendar
        let now = try #require(cal.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 10)))
        let old = try #require(cal.date(byAdding: .day, value: -2, to: now))
        let tomorrow = try #require(cal.date(byAdding: .day, value: 1, to: now))
        let plan = WakePlan(enabled: false, time: 420, date: old)
        let active = plan.settingEnabled(true, now: now, calendar: cal)
        #expect(active.next(after: now, calendar: cal) == WakePlan.at(420, on: tomorrow, calendar: cal))
        #expect(active.settingEnabled(false, now: now).next(after: now) == nil)
        let later = WakePlan(enabled: false, time: 720, date: old).settingEnabled(true, now: now, calendar: cal)
        #expect(later.next(after: now, calendar: cal) == WakePlan.at(720, on: now, calendar: cal))
    }

    @Test func skipOneShotAndRejectStaleSelection() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 27)))
        let plan = WakePlan(date: now)
        let fire = try #require(plan.next(after: now, calendar: calendar))
        let skipped = try #require(plan.skipping(fire, after: now, calendar: calendar))
        #expect(!skipped.enabled)
        #expect(skipped.id == plan.id)
        #expect(plan.skipping(fire, after: fire, calendar: calendar) == nil)
    }

    @Test func skipPreservesRegularDaysAndExceptionAcrossDST() throws {
        let cal = calendar
        let now = try #require(cal.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 21)))
        let sunday = try #require(cal.date(byAdding: .day, value: 1, to: now))
        let monday = try #require(cal.date(byAdding: .day, value: 2, to: now))
        let following = try #require(cal.date(byAdding: .day, value: 8, to: now))
        let special = WakePlan.Exception(date: WakePlan.at(500, on: sunday, calendar: cal), options: WakeOptions())
        let plan = WakePlan(weekdays: [1, 2], exception: special)
        let skipped = try #require(plan.skipping(special.date, after: now, calendar: cal))
        #expect(skipped.next(after: now, calendar: cal) == WakePlan.at(420, on: monday, calendar: cal))
        let schedule = skipped.bridge(after: now, calendar: cal)
        #expect(schedule.weekly == [2])
        #expect(schedule.fixed.first == WakePlan.at(420, on: following, calendar: cal))
        #expect(!schedule.fixed.contains(special.date))
        #expect(try JSONDecoder().decode(WakePlan.self, from: JSONEncoder().encode(skipped)) == skipped)
    }

    @Test func consecutiveWeeklySkipsNeverRearmEarlierDates() throws {
        let cal = calendar
        let now = try #require(cal.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 21)))
        var plan = WakePlan(weekdays: [1])
        for _ in 0..<2 {
            let fire = try #require(plan.next(after: now, calendar: cal))
            plan = try #require(plan.skipping(fire, after: now, calendar: cal))
        }
        let day = try #require(cal.date(byAdding: .day, value: 15, to: now))
        let expected = WakePlan.at(420, on: day, calendar: cal)
        #expect(plan.next(after: now, calendar: cal) == expected)
        #expect(plan.bridge(after: now, calendar: cal).fixed.first == expected)
    }

    @Test func restoringAnOverrideKeepsOtherSkippedDaysAcrossTheClockChange() throws {
        let cal = calendar
        let now = try #require(cal.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 21)))
        let sunday = try #require(cal.date(byAdding: .day, value: 1, to: now))
        let monday = try #require(cal.date(byAdding: .day, value: 2, to: now))
        let special = WakePlan.Exception(date: WakePlan.at(515, on: sunday, calendar: cal),
                                         options: WakeOptions(steps: [WakeStep(kind: .math)]))
        let morning = WakePlan.at(420, on: monday, calendar: cal)
        let plan = WakePlan(weekdays: [1, 2], exception: special, skippedDays: [monday, sunday])
        #expect(plan.skippedOccurrences(after: now, calendar: cal) == [special.date, morning])

        let draft = try #require(plan.restoring(special.date, after: now, calendar: cal))
        #expect(draft.skippedDays == [monday])
        #expect(draft.id == plan.id && draft.exception == special)
        #expect(draft.next(after: now, calendar: cal) == special.date)
        #expect(draft.occurrence(on: monday, calendar: cal) == nil)
        #expect(draft.bridge(after: now, calendar: cal).fixed.first == special.date)
        let allRestored = try #require(draft.restoring(morning, after: now, calendar: cal))
        #expect(allRestored.skippedDays == nil)
        #expect(plan.skippedDays == [monday, sunday])
    }

    @Test func restoringSkipsRejectsPastAndChangedTimesAndDeduplicatesLocalDays() throws {
        let cal = calendar
        let day = try #require(cal.date(from: DateComponents(year: 2027, month: 4, day: 19, hour: 6)))
        let fire = WakePlan.at(420, on: day, calendar: cal)
        let plan = WakePlan(weekdays: [2], skippedDays: [day, cal.startOfDay(for: day)])
        #expect(plan.skippedOccurrences(after: day, calendar: cal) == [fire])
        #expect(plan.skippedOccurrences(after: fire, calendar: cal).isEmpty)
        #expect(plan.restoring(fire, after: fire, calendar: cal) == nil)
        #expect(plan.restoring(fire.addingTimeInterval(60), after: day, calendar: cal) == nil)
        let restored = try #require(plan.restoring(fire, after: day, calendar: cal))
        #expect(restored.skippedDays == nil && restored.next(after: day, calendar: cal) == fire)
        #expect(restored.restoring(fire, after: day, calendar: cal) == nil)
        #expect(WakePlan(date: day, skippedDays: [day]).skippedOccurrences(after: day, calendar: cal).isEmpty)
    }
}
