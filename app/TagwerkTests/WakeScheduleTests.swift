@preconcurrency import AlarmKit
import Foundation
import Testing
@testable import Tagwerk

@MainActor
final class WakeTestScheduler: WakeScheduling {
    var authorized = true
    var accessRequests = 0
    var live: [UUID: WakeRegistration] = [:]
    var writes: [WakeTicket] = []
    var cancellations: [UUID] = []
    var omitNextRegistration = false
    var readsFail = false
    var staleReads = 0
    var rejectWrites = false
    var rejectCancellations = false
    var afterCancellation: ((UUID) throws -> Void)?
    var deferred: CheckedContinuation<Void, Never>?
    var pause = false

    func requestAccess() async throws -> Bool {
        accessRequests += 1
        return authorized
    }

    func registrations() throws -> [UUID: WakeRegistration] {
        if readsFail { throw CocoaError(.fileReadNoPermission) }
        if staleReads > 0 { staleReads -= 1; return [:] }
        return live
    }

    func schedule(_ ticket: WakeTicket, plan: WakePlan) async throws {
        if rejectWrites { throw WakeScheduleError.unconfirmed }
        if pause { await withCheckedContinuation { deferred = $0 } }
        writes.append(ticket)
        if omitNextRegistration {
            omitNextRegistration = false
            return
        }
        live[ticket.id] = WakeRegistration(schedule: try ticket.schedule(for: plan), state: .scheduled)
    }

    func cancel(_ id: UUID) throws {
        cancellations.append(id)
        if rejectCancellations { throw WakeScheduleError.unconfirmed }
        live.removeValue(forKey: id)
        try afterCancellation?(id)
    }
}

@MainActor
struct WakeScheduleTests {
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let system = WakeTestScheduler()
    private let start = Calendar.current.date(from: DateComponents(year: 2027, month: 4, day: 19, hour: 5))!

    private func open(after seconds: TimeInterval = 0) -> WakeStore {
        let now = start.addingTimeInterval(seconds)
        return WakeStore(file: file, system: system, clock: { now })
    }

    @Test func sleepAlarmPreviewShowsTheWarningEvenWithAPlannedAlarm() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        let alarm = WakePlan(time: 360, date: start)
        #expect(await store.save(alarm))
        let fire = try #require(alarm.next(after: start))
        #expect(SleepAlarmPreview.current(in: store, now: start) == .scheduled(date: fire, followUpTitle: nil))

        system.authorized = false
        await store.restoreSeries()
        #expect(SleepAlarmPreview.current(in: store, now: start) == .warning(.permission))

        system.authorized = true
        await store.restoreSeries()
        #expect(SleepAlarmPreview.current(in: store, now: start) == .scheduled(date: fire, followUpTitle: nil))
    }

    @Test func sleepAlarmPreviewOmitsDisabledAndSkippedOccurrences() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        #expect(SleepAlarmPreview.current(in: store, now: start) == .none)
        #expect(await store.save(WakePlan(enabled: false, time: 330, date: start)))
        #expect(SleepAlarmPreview.current(in: store, now: start) == .none)

        let weekday = Calendar.current.component(.weekday, from: start)
        let series = WakePlan(time: 360, weekdays: [weekday])
        let today = WakePlan.at(360, on: start)
        let nextWeek = try #require(Calendar.current.date(byAdding: .day, value: 7, to: today))
        #expect(await store.save(series))
        #expect(SleepAlarmPreview.current(in: store, now: start) == .scheduled(date: today, followUpTitle: nil))

        let skipped = try #require(series.skipping(today, after: start))
        #expect(await store.save(skipped))
        #expect(SleepAlarmPreview.current(in: store, now: start) == .scheduled(date: nextWeek, followUpTitle: nil))
        #expect(await store.save(skipped.settingEnabled(false, now: start)))
        #expect(SleepAlarmPreview.current(in: store, now: start) == .none)
    }

    @Test(arguments: [true, false]) func sleepAlarmPreviewSwitchesBetweenRegularAlarmsAndFollowUps(snoozing: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        let first = WakePlan(time: 360, date: start, options: WakeOptions(snooze: 2, limit: 1, verify: true, delay: 2))
        #expect(await store.save(first))
        let fired = try #require(system.writes.first)
        #expect(await store.save(WakePlan(time: 361, date: start)))
        #expect(await store.save(WakePlan(time: 363, date: start)))

        let fire = WakePlan.at(360, on: start)
        let earlier = WakePlan.at(361, on: start)
        let followUp = WakePlan.at(362, on: start)
        let later = WakePlan.at(363, on: start)
        let atWake = open(after: fire.timeIntervalSince(start))
        system.live.removeValue(forKey: fired.id)
        await atWake.begin(fired.id)
        let run = try #require(atWake.active)
        #expect(await atWake.finish(run, snooze: snoozing))
        let followUpTitle = snoozing ? String(localized: "Schlummern") : String(localized: "Wach-Prüfung")

        #expect(SleepAlarmPreview.current(in: atWake, now: fire) == .scheduled(date: earlier, followUpTitle: nil))
        #expect(SleepAlarmPreview.current(in: atWake, now: earlier) == .scheduled(date: followUp, followUpTitle: followUpTitle))
        #expect(SleepAlarmPreview.current(in: atWake, now: followUp) == .scheduled(date: later, followUpTitle: nil))
        #expect(SleepAlarmPreview.current(in: atWake, now: later) == .none)

        #expect(await atWake.save(WakePlan(time: 362, date: start)))
        #expect(SleepAlarmPreview.current(in: atWake, now: earlier) == .scheduled(date: followUp, followUpTitle: nil))
    }

    @Test func editedAlarmBecomesActiveOnlyAfterSuccessfulRegistration() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        let original = WakePlan(enabled: false, time: 420, date: start)
        #expect(await store.save(original))
        #expect(system.live.isEmpty && system.accessRequests == 0)
        var draft = original
        draft.options.steps = [WakeStep(kind: .math)]
        let edited = draft.activatingEdits(since: original, now: start)
        system.authorized = false
        #expect(await store.save(edited) == false)
        #expect(store.plans == [original])
        #expect(system.live.isEmpty)

        system.authorized = true
        #expect(await store.save(edited))
        let reopened = open()
        #expect(reopened.plans == [edited])
        #expect(reopened.next()?.0.options.steps == draft.options.steps)
        #expect(reopened.next()?.1 == WakePlan.at(420, on: start))
        #expect(system.live.count == 1)
        draft = edited
        draft.time = 495
        #expect(await reopened.save(draft.activatingEdits(since: edited, now: start)))
        #expect(open().next()?.1 == WakePlan.at(495, on: start))
        #expect(system.live.count == 1)
        #expect(await reopened.save(draft.settingEnabled(false, now: start)))
        #expect(open().next() == nil)
        #expect(system.live.isEmpty)
    }

    @Test func rescheduleYesterdayByChangingOnlyTheTimeAndKeepTheCopyIndependent() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let calendar = Calendar.current
        let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        let today = WakePlan.at(9 * 60 + 30, on: nextDay)
        let original = WakePlan(time: 420, date: start)
        #expect(await open().save(original))
        system.live.removeAll()

        let store = open(after: today.timeIntervalSince(start))
        let expired = try #require(store.plans.first)
        var draft = expired.editingDraft(now: today)
        #expect(await store.save(draft) == false)
        #expect(store.plans == [original])
        draft.time = 12 * 60
        #expect(await store.save(draft))
        let noon = try #require(system.writes.last)
        #expect(noon.owner == original.id && noon.date == WakePlan.at(720, on: today))
        #expect(store.plans == [draft])

        var copy = draft.duplicate()
        copy.time += 15
        #expect(await store.save(copy))
        #expect(store.plans == [draft, copy])
        #expect(system.writes.last?.owner == copy.id)
        #expect(system.writes.last?.date == WakePlan.at(735, on: today))
        #expect(system.live.count == 2)
        #expect(await store.save(copy, delete: true))
        #expect(store.plans == [draft])
        #expect(system.live.keys.first == noon.id && system.live.count == 1)
        #expect(!system.cancellations.contains(noon.id))
    }

    @Test func delayedReadBackDoesNotDuplicateOrCancelAnAcknowledgedRegistration() async {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        system.staleReads = 1
        #expect(await store.save(WakePlan(time: 360, date: start)))
        #expect(store.warning == nil)
        #expect(system.writes.count == 1)
        #expect(system.cancellations.isEmpty)
    }

    @Test func handoffIncludesElapsedSystemTimeAcrossMidnight() throws {
        let calendar = Calendar.current
        let now = calendar.startOfDay(for: start).addingTimeInterval(10)
        let fire = now.addingTimeInterval(-70)
        let weekday = calendar.component(.weekday, from: fire)
        let plan = WakePlan(time: 1439, weekdays: [weekday])
        let ticket = WakeTicket(owner: plan.id, days: plan.weekdays)
        #expect(ticket.startOfAlert(for: plan, at: now) == fire)
        #expect(WakeTicket(owner: plan.id, date: fire).startOfAlert(for: plan, at: now) == fire)
        #expect(WakeTicket(owner: plan.id, date: start).startOfAlert(for: plan, at: now) == now)
    }

    @Test func restoringTheWeeklyScheduleAtMidnightPreservesTheFiringException() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let fire = WakePlan.at(1439, on: start)
        let options = WakeOptions(steps: [WakeStep(kind: .typing)])
        let plan = WakePlan(time: 420, weekdays: Set(1...7), exception: .init(date: fire, options: options))
        #expect(await open().save(plan))
        let source = try #require(system.writes.first { $0.date == fire })
        system.live[source.id] = nil
        let now = fire.addingTimeInterval(75)
        let elapsed = now.timeIntervalSince(start)
        let updated = open(after: elapsed)
        await updated.restoreSeries()
        #expect(updated.plans.first?.exception == nil)
        #expect(system.writes.filter { $0.date == fire }.count == 1)
        #expect(system.live.count == 1)
        let store = open(after: elapsed)
        await store.begin(source.id)
        let run = try #require(store.active)
        #expect(run.beganAt == fire)
        #expect(run.plan.options == options)
        #expect(system.writes.last?.recovery == true)
        #expect(await store.finish(run))
        let finished = open(after: elapsed + 1)
        await finished.begin(source.id)
        #expect(finished.active == nil)
        #expect(system.live.count == 1)
        let weekly = WakeTicket(owner: plan.id, days: plan.weekdays)
        #expect(try system.live.values.first?.confirms(weekly.schedule(for: plan)) == true)
    }

    @Test func confirmsEditsBeforeRemovingTheOldAlarm() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        let plan = WakePlan(time: 360, date: start)
        #expect(await store.save(plan))
        let original = try #require(system.writes.first)
        var edited = plan
        edited.time = 390
        system.omitNextRegistration = true
        #expect(await store.save(edited) == false)
        #expect(store.plans == [plan])
        #expect(open().plans == [plan])
        #expect(store.error != nil)
        #expect(system.live.keys.first == original.id)
        #expect(!system.cancellations.contains(original.id))
        #expect(await store.save(edited))
        #expect(open().plans == [edited])
        #expect(system.live.count == 1)
        #expect(system.live[original.id] == nil)
        #expect(system.writes.last?.date == WakePlan.at(390, on: start))
    }

    @Test func deniedPermissionIsVisibleAndRestoringAccessRepairsWithoutPrompting() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(weekdays: [1, 2, 4])
        let store = open()
        #expect(await store.save(plan))
        let ticket = try #require(system.writes.first)
        system.authorized = false
        system.live.removeAll()
        let reopened = open()
        await reopened.restoreSeries()
        #expect(reopened.warning == .permission)
        #expect(reopened.lastVerified == nil)
        #expect(system.writes.count == 1)
        system.authorized = true
        await reopened.restoreSeries()
        await reopened.restoreSeries()
        #expect(reopened.warning == nil)
        #expect(reopened.lastVerified == start)
        #expect(system.writes == [ticket, ticket])
        #expect(system.accessRequests == 1)
        #expect(system.cancellations.isEmpty)
    }

    @Test func readFailureNeverCreatesDuplicatesAndARejectedRepairStaysVisible() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        #expect(await store.save(WakePlan(date: start)))
        let ticket = try #require(system.writes.first)
        system.readsFail = true
        await store.restoreSeries()
        #expect(store.warning == .unconfirmed)
        #expect(store.lastVerified == nil)
        #expect(system.writes == [ticket])
        #expect(system.cancellations.isEmpty)
        system.readsFail = false
        system.live.removeAll()
        system.rejectWrites = true
        await store.restoreSeries()
        #expect(store.warning == .unconfirmed)
        system.rejectWrites = false
        await store.restoreSeries()
        #expect(system.writes == [ticket, ticket])
        #expect(store.warning == nil)
    }

    @Test(arguments: [false, true])
    func transientScheduleReadFailureRecoversWithoutASecondForegroundEvent(missing: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        #expect(await store.save(WakePlan(date: start)))
        let ticket = try #require(system.writes.first)
        if missing { system.live.removeAll() }
        system.readsFail = true
        await store.restoreSeries()
        #expect(store.warning == .unconfirmed)
        #expect(store.lastVerified == nil)
        #expect(system.writes == [ticket])
        system.readsFail = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while store.warning == .unconfirmed, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(store.warning == nil)
        #expect(store.lastVerified == start)
        #expect(system.writes == (missing ? [ticket, ticket] : [ticket]))
        #expect(system.live.keys.sorted() == [ticket.id])
        #expect(system.cancellations.isEmpty)
        #expect(system.accessRequests == 1)
    }

    @Test func restoringOneSkippedAlarmOnlyCommitsAfterSuccessfulRegistration() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: start))
        let special = WakePlan.Exception(date: WakePlan.at(500, on: tomorrow),
                                         options: WakeOptions(steps: [WakeStep(kind: .typing)]))
        let original = WakePlan(weekdays: Set(1...7), exception: special, skippedDays: [start, tomorrow])
        #expect(await store.save(original))
        let registrations = Set(system.live.keys)
        let draft = try #require(original.restoring(special.date, after: start))
        system.rejectWrites = true
        #expect(await store.save(draft) == false)
        #expect(open().plans == [original])
        #expect(Set(system.live.keys) == registrations)
        system.rejectWrites = false
        #expect(await store.save(draft))
        let reopened = open()
        #expect(reopened.next(on: start) == nil)
        #expect(reopened.next()?.1 == special.date)
        let tickets = system.writes.filter { system.live[$0.id] != nil && $0.date == special.date }
        #expect(tickets.count == 1 && tickets.first?.override == special.options)
    }

    @Test func onlyMissingUpcomingOccurrencesAreRepaired() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        let oneShot = WakePlan(time: 360, date: start)
        #expect(await store.save(oneShot))
        #expect(await store.save(WakePlan(enabled: false, time: 600, date: start)))
        let plan = WakePlan(time: 420, weekdays: Set(1...7))
        let fire = try #require(plan.next(after: start))
        let skipped = try #require(plan.skipping(fire, after: start))
        #expect(await store.save(skipped))
        let regular = try #require(system.writes.last(where: { !$0.days.isEmpty }))
        let bridge = try #require(system.writes.first(where: { $0.owner == plan.id && $0.date != nil }))
        let expired = try #require(system.writes.first(where: { $0.owner == oneShot.id }))
        let count = system.writes.count
        system.live[regular.id] = nil
        system.live[bridge.id] = nil
        system.live[expired.id] = nil
        let later = open(after: 3601)
        await later.restoreSeries()
        await later.restoreSeries()
        let repaired = Array(system.writes.dropFirst(count))
        #expect(repaired == [bridge, regular])
        #expect(!repaired.contains { $0.date == fire })
        #expect(!regular.days.contains(Calendar.current.component(.weekday, from: fire)))
        #expect(later.warning == nil)
        let tomorrow = open(after: 86400)
        await tomorrow.restoreSeries()
        #expect(system.live.count == 1)
        #expect(system.writes.last?.days == Set(1...7))
        #expect(tomorrow.plans.last?.skippedDays == nil)
    }

    @Test func verificationIsRepairedAfterTheOneShotExpiresAndNeverRepeats() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, date: start, options: WakeOptions(verify: true))
        #expect(await open().save(plan))
        let fired = try #require(system.writes.first)
        system.live.removeAll()
        let atWake = open(after: 3601)
        await atWake.begin(fired.id)
        let run = try #require(atWake.active)
        let backup = try #require(system.writes.last)
        #expect(backup.recovery == true)
        #expect(await atWake.finish(run))
        let check = try #require(system.writes.last)
        #expect(check.followUp)
        #expect(atWake.nextFollowUp(after: start)?.date == check.date)
        #expect(atWake.nextFollowUp(after: start)?.title == String(localized: "Wach-Prüfung"))
        #expect(check.override?.verify == false)
        #expect(check.date == start.addingTimeInterval(3901))
        system.live.removeAll()
        let beforeCheck = open(after: 3840)
        await beforeCheck.restoreSeries()
        #expect(system.writes == [fired, backup, check, check])
        system.live.removeAll()
        let afterCheck = open(after: 3902)
        await afterCheck.restoreSeries()
        #expect(system.live.isEmpty)
        #expect(system.writes.count == 4)
    }

    @Test func snoozeKeepsItsLimitAndCanBeCancelledWithTheOwningPlan() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, weekdays: Set(1...7), options: WakeOptions(snooze: 2, limit: 1))
        let store = open()
        #expect(await store.save(plan))
        let alarm = try #require(system.writes.first)
        await store.begin(alarm.id)
        let run = try #require(store.active)
        #expect(await store.finish(run, snooze: true))
        let snooze = try #require(system.writes.last)
        #expect(snooze.followUp)
        #expect(store.nextFollowUp(after: start)?.title == String(localized: "Schlummern"))
        #expect(store.nextFollowUp(after: start.addingTimeInterval(121)) == nil)
        #expect(snooze.date == start.addingTimeInterval(120))
        #expect(snooze.override?.limit == 0)
        system.live[snooze.id] = nil
        await store.restoreSeries()
        #expect(system.writes.suffix(2).allSatisfy { $0 == snooze })
        #expect(system.live.count == 2)
        #expect(await store.save(plan.settingEnabled(false, now: start)))
        #expect(SleepAlarmPreview.current(in: store, now: start) == .none)
        await open().restoreSeries()
        #expect(system.live.isEmpty)
    }

    private func pendingFollowUp(for plan: WakePlan, snooze: Bool) async throws -> (WakeStore, WakeStore.FollowUp) {
        try #require(await open().save(plan))
        let fire = try #require(plan.next(after: start))
        let weekday = Calendar.current.component(.weekday, from: fire)
        let alarm = try #require(system.writes.first { $0.date == fire || $0.days.contains(weekday) })
        if alarm.date != nil { system.live[alarm.id] = nil }
        let store = open(after: fire.timeIntervalSince(start))
        await store.begin(alarm.id)
        let run = try #require(store.active)
        try #require(await store.finish(run, snooze: snooze))
        let follow = try #require(store.nextFollowUp(after: fire))
        #expect(follow.id == system.writes.last?.id)
        #expect(follow.snoozed == snooze)
        return (store, follow)
    }

    @Test func followUpRemainsCancellableAlongsideEarlierAlarmsAndWarnings() {
        let follow = WakeStore.FollowUp(id: UUID(), title: "Snooze", date: start, snoozed: true)
        for offset in [-60.0, 0, 60] {
            let time = start.addingTimeInterval(offset)
            let header = WakeList.header(regular: time, follow: follow, hasWarning: false)
            #expect(header.regular == (offset <= 0 ? time : nil))
            #expect(header.follow == follow)
            let warning = WakeList.header(regular: time, follow: follow, hasWarning: true)
            #expect(warning.regular == nil && warning.follow == follow)
        }
    }

    @Test func cancellingSnoozePreservesTheOneShotAndSurvivesRestore() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, date: start, options: WakeOptions(limit: 1))
        let (store, follow) = try await pendingFollowUp(for: plan, snooze: true)
        #expect(await store.cancelFollowUp(follow.id))
        #expect(store.nextFollowUp(after: start) == nil)
        #expect(store.plans == [plan])
        #expect(await store.cancelFollowUp(follow.id))
        #expect(system.cancellations.filter { $0 == follow.id }.count == 1)
        let reopened = open(after: 3601)
        await reopened.restoreSeries()
        #expect(reopened.nextFollowUp(after: start) == nil)
        #expect(reopened.plans == [plan])
        #expect(system.live.isEmpty)
    }

    @Test func cancellingWakeCheckPreservesTheWeeklyScheduleAndSkippedDays() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let calendar = Calendar.current
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        let plan = WakePlan(time: 360, weekdays: Set(1...7), date: start, options: WakeOptions(verify: true),
                            skippedDays: [calendar.startOfDay(for: tomorrow)])
        let (store, follow) = try await pendingFollowUp(for: plan, snooze: false)
        let weekly = try #require(system.writes.first { !$0.days.isEmpty })
        let regularIDs = Set(system.live.keys).subtracting([follow.id])
        #expect(await store.cancelFollowUp(weekly.id))
        #expect(store.nextFollowUp(after: start) == follow)
        #expect(await store.cancelFollowUp(follow.id))
        #expect(store.nextFollowUp(after: start) == nil)
        #expect(system.cancellations.last == follow.id)
        #expect(Set(system.live.keys) == regularIDs)
        #expect(system.live[weekly.id] != nil)
        let reopened = open(after: 3601)
        #expect(reopened.plans == [plan])
        #expect(reopened.nextFollowUp(after: start) == nil)
    }

    @Test func cancellationWriteFailureLeavesTheRegisteredSnoozeAvailableForRetry() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, date: start, options: WakeOptions(limit: 1))
        let (store, follow) = try await pendingFollowUp(for: plan, snooze: true)
        let saved = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(await store.cancelFollowUp(follow.id) == false)
        #expect(store.error != nil && store.nextFollowUp(after: start) == follow)
        #expect(!system.cancellations.contains(follow.id))
        #expect(system.live[follow.id] != nil)
        try FileManager.default.removeItem(at: file)
        try saved.write(to: file)
        let reopened = open(after: 3601)
        #expect(reopened.nextFollowUp(after: start) == follow)
        #expect(await reopened.cancelFollowUp(follow.id))
        #expect(system.live[follow.id] == nil && reopened.plans == [plan])
        #expect(system.cancellations.filter { $0 == follow.id }.count == 1)
    }

    @Test func failedCleanupAfterCancellationCannotRearmWeeklyFollowUp() async throws {
        let parked = file.appendingPathExtension("saved")
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: parked)
        }
        let calendar = Calendar.current
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        let plan = WakePlan(time: 360, weekdays: Set(1...7), date: start, options: WakeOptions(verify: true),
                            skippedDays: [calendar.startOfDay(for: tomorrow)])
        let (store, follow) = try await pendingFollowUp(for: plan, snooze: false)
        let regularIDs = Set(system.live.keys).subtracting([follow.id])
        // Block only the cleanup write after the system has accepted cancellation.
        system.afterCancellation = { [file] id in
            guard id == follow.id else { return }
            try FileManager.default.moveItem(at: file, to: parked)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        }
        #expect(await store.cancelFollowUp(follow.id))
        #expect(store.error != nil && store.nextFollowUp(after: start) == nil)
        #expect(Set(system.live.keys) == regularIDs)
        system.afterCancellation = nil
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: parked, to: file)
        let reopened = open(after: 3601)
        await reopened.restoreSeries()
        await reopened.restoreSeries()
        #expect(reopened.nextFollowUp(after: start) == nil)
        #expect(open(after: 3602).nextFollowUp(after: start) == nil)
        #expect(reopened.plans == [plan])
        #expect(Set(system.live.keys) == regularIDs)
        #expect(system.writes.filter { $0.id == follow.id }.count == 1)
    }

    @Test func cancellingAnAlreadyFiredFollowUpRemovesItsSavedTicket() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, date: start, options: WakeOptions(verify: true))
        let (store, follow) = try await pendingFollowUp(for: plan, snooze: false)
        system.live[follow.id] = nil
        system.rejectCancellations = true
        #expect(await store.cancelFollowUp(follow.id))
        #expect(system.cancellations.last == follow.id)
        #expect(store.error == nil)
        #expect(store.nextFollowUp(after: start) == nil)
        #expect(open().nextFollowUp(after: start) == nil)
    }

    @Test(arguments: [false, true])
    func rejectedCancellationKeepsTheFollowUpUntilRetrySucceeds(readFails: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, date: start, options: WakeOptions(limit: 1))
        let (store, follow) = try await pendingFollowUp(for: plan, snooze: true)
        system.rejectCancellations = true
        system.readsFail = readFails
        #expect(await store.cancelFollowUp(follow.id) == false)
        let expected = readFails
            ? CocoaError(.fileReadNoPermission).localizedDescription
            : WakeScheduleError.unconfirmed.localizedDescription
        #expect(store.error == expected)
        #expect(system.live[follow.id] != nil)
        #expect(store.nextFollowUp(after: start) == follow)
        #expect(open().nextFollowUp(after: start) == follow)
        system.rejectCancellations = false
        system.readsFail = false
        #expect(await store.cancelFollowUp(follow.id))
        #expect(store.error == nil)
        #expect(system.live[follow.id] == nil)
    }

    @Test func rejectedWakeCheckCancellationCanBeRetriedAfterRestart() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, weekdays: Set(1...7), date: start, options: WakeOptions(verify: true))
        let (store, follow) = try await pendingFollowUp(for: plan, snooze: false)
        let registered = Set(system.live.keys)
        system.rejectCancellations = true
        system.readsFail = true
        #expect(await store.cancelFollowUp(follow.id) == false)
        #expect(store.error != nil)
        system.readsFail = false
        let reopened = open(after: 3601)
        await reopened.restoreSeries()
        #expect(reopened.nextFollowUp(after: start) == follow)
        #expect(system.cancellations.filter { $0 == follow.id }.count == 1)
        #expect(Set(system.live.keys) == registered)
        system.rejectCancellations = false
        #expect(await reopened.cancelFollowUp(follow.id))
        let final = open(after: 3602)
        await final.restoreSeries()
        #expect(final.nextFollowUp(after: start) == nil)
        #expect(final.plans == [plan])
        #expect(Set(system.live.keys) == registered.subtracting([follow.id]))
        #expect(system.writes.filter { $0.id == follow.id }.count == 1)
    }

    @Test func refusesToOverwriteUnreadableAlarmsAndRetriesWhenDataBecomesAccessible() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(weekdays: [3])
        #expect(await open().save(plan))
        let saved = try Data(contentsOf: file)
        let damaged = Data("invalid".utf8)
        try damaged.write(to: file)
        let store = open()
        #expect(store.warning == .unconfirmed)
        #expect(SleepAlarmPreview.current(in: store, now: start) == .warning(.unconfirmed))
        #expect(await store.save(WakePlan(date: start)) == false)
        #expect(try Data(contentsOf: file) == damaged)
        #expect(system.writes.count == 1)
        try saved.write(to: file)
        await store.restoreSeries()
        #expect(store.plans == [plan])
        #expect(store.warning == nil)
    }

    @Test func aSameIDWithTheWrongTimeDoesNotPassVerification() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = open()
        let plan = WakePlan(time: 390, date: start)
        #expect(await store.save(plan))
        let ticket = try #require(system.writes.first)
        system.live[ticket.id] = WakeRegistration(schedule: .fixed(start), state: .scheduled)
        await store.restoreSeries()
        #expect(system.writes == [ticket, ticket])
        #expect(system.live[ticket.id]?.schedule == .fixed(WakePlan.at(390, on: start)))
        #expect(store.lastVerified == start)
        system.live[ticket.id] = WakeRegistration(schedule: .fixed(start), state: .alerting)
        await store.restoreSeries()
        #expect(system.writes.count == 2)
        #expect(system.cancellations.isEmpty)
    }

    @Test func systemStopDoesNotFinishAnAlarmEvenWithoutChallenges() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await open().save(WakePlan(time: 360, date: start)))
        let source = try #require(system.writes.first)
        system.live.removeAll()
        let store = open(after: 3600)
        await store.begin(source.id)
        let run = try #require(store.active)
        let recovery = try #require(system.writes.last)
        #expect(run.quietUntil == start.addingTimeInterval(3605))
        #expect(run.recoveryID == recovery.id)
        #expect(recovery.recovery == true)
        #expect(recovery.date == run.quietUntil)
        #expect(!recovery.followUp)
        await store.begin(source.id)
        #expect(system.writes.count == 2)
        // The app was terminated during unlock. The second system stop must find the same run.
        let restored = open(after: 3606)
        #expect(restored.active?.id == run.id)
        system.live.removeAll()
        await restored.begin(recovery.id)
        let second = try #require(system.writes.last)
        #expect(restored.active?.id == run.id)
        #expect(restored.active?.beganAt == start.addingTimeInterval(3600))
        #expect(second.id != recovery.id)
        #expect(second.date == start.addingTimeInterval(3611))
        restored.playbackChanged(.ready, runID: run.id)
        #expect(system.live.isEmpty)
        #expect(restored.active != nil)
        #expect(await restored.finish(run))
        #expect(open().active == nil)
        await restored.begin(second.id)
        await restored.begin(source.id)
        #expect(restored.active == nil)
        #expect(system.live.isEmpty)
    }

    @Test func lockingTheScreenRearmsOnlyOneBackupUntilForegroundPlaybackIsReady() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await open().save(WakePlan(time: 360, date: start)))
        let source = try #require(system.writes.first)
        system.live.removeAll()
        let store = open(after: 3600)
        await store.begin(source.id)
        let run = try #require(store.active)
        store.playbackChanged(.ready, runID: run.id)
        #expect(system.live.isEmpty)
        await store.setBackgrounded(true)
        await store.setBackgrounded(true)
        store.playbackChanged(.ready, runID: run.id)
        #expect(system.live.count == 1)
        #expect(system.writes.count == 3)
        #expect(system.writes.last?.recovery == true)
        store.playbackChanged(.zeroVolume, runID: run.id)
        await store.setBackgrounded(false)
        #expect(system.live.count == 1)
        store.playbackChanged(.ready, runID: run.id)
        #expect(system.live.isEmpty)
        #expect(await store.finish(run))
        await store.setBackgrounded(true)
        #expect(system.live.isEmpty)
    }

    @Test func coldStartRepairsAMissingBackupWithoutExtendingTheQuietInterval() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await open().save(WakePlan(time: 360, date: start)))
        let source = try #require(system.writes.first)
        system.live.removeAll()
        await open(after: 3600).begin(source.id)
        let backup = try #require(system.writes.last)
        // A terminated process left an ID in the file but no registered alarm.
        system.live.removeAll()
        let restored = open(after: 3603)
        await restored.restoreSeries()
        await restored.restoreSeries()
        let run = try #require(restored.active)
        #expect(run.recoveryID == backup.id)
        #expect(system.writes == [source, backup, backup])
        #expect(system.live.count == 1)
        #expect(system.writes.last?.date == start.addingTimeInterval(3605))
        #expect(!restored.recoveryFailed)
        #expect(await restored.finish(run))
        #expect(system.live.isEmpty)
    }

    @Test func backupRepairsAnInvalidTimeWithoutDelayingAnEarlierAlert() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await open().save(WakePlan(time: 360, date: start)))
        let source = try #require(system.writes.first)
        system.live.removeAll()
        let store = open(after: 3600)
        await store.begin(source.id)
        let run = try #require(store.active)
        let id = try #require(run.recoveryID)
        let deadline = try #require(run.quietUntil)
        for offset in [-30.0, 3600.0] {
            system.live[id] = WakeRegistration(schedule: .fixed(deadline.addingTimeInterval(offset)), state: .scheduled)
            let count = system.writes.count
            await store.restoreSeries()
            #expect(system.writes.count == count + 1)
            #expect(system.writes.last?.id == id)
            #expect(system.live.count == 1)
            #expect(system.live[id]?.schedule == .fixed(deadline))
        }
        let count = system.writes.count
        system.live[id] = WakeRegistration(schedule: .fixed(deadline.addingTimeInterval(-2)), state: .scheduled)
        await store.restoreSeries()
        #expect(system.writes.count == count)
        system.live[id] = WakeRegistration(schedule: nil, state: .alerting)
        await store.restoreSeries()
        #expect(system.writes.count == count)
        #expect(await store.finish(run))
        #expect(system.live.isEmpty)
    }

    @Test func backupReadFailurePreservesTheIntentAndDoesNotDuplicateAnAlert() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await open().save(WakePlan(time: 360, date: start)))
        let source = try #require(system.writes.first)
        system.live.removeAll()
        let store = open(after: 3600)
        system.readsFail = true
        await store.begin(source.id)
        let run = try #require(store.active)
        let backup = try #require(run.recoveryID)
        #expect(store.recoveryFailed)
        #expect(system.live[backup] != nil)
        #expect(system.cancellations.isEmpty)
        system.readsFail = false
        system.live[backup] = WakeRegistration(schedule: nil, state: .alerting)
        await store.restoreSeries()
        #expect(!store.recoveryFailed)
        #expect(system.writes.count == 2)
        system.live.removeAll()
        await store.begin(backup)
        #expect(store.active?.id == run.id)
        #expect(store.active?.recoveryID != backup)
        #expect(system.writes.count == 3)
        #expect(await store.finish(run))
        #expect(system.live.isEmpty)
    }

    @Test func failedRecoveryRetriesWithoutAnotherSceneOrAudioEvent() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await open().save(WakePlan(time: 360, date: start)))
        let source = try #require(system.writes.first)
        system.live.removeAll()
        let store = open(after: 3600)
        system.rejectWrites = true
        await store.begin(source.id)
        let run = try #require(store.active)
        let backup = try #require(run.recoveryID)
        #expect(store.recoveryFailed)
        #expect(system.live.isEmpty)
        system.rejectWrites = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while store.recoveryFailed, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!store.recoveryFailed)
        #expect(system.writes.count == 2)
        #expect(system.writes.last?.id == backup)
        #expect(system.writes.last?.date == run.quietUntil)
        #expect(await store.finish(run))
        #expect(system.live.isEmpty)
    }

    @Test func retryAfterARejectedBackupReusesTheReservation() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await open().save(WakePlan(time: 360, date: start)))
        let source = try #require(system.writes.first)
        system.live.removeAll()
        let store = open(after: 3600)
        system.rejectWrites = true
        await store.begin(source.id)
        let run = try #require(store.active)
        let backup = try #require(run.recoveryID)
        #expect(store.recoveryFailed)
        #expect(system.live.isEmpty)
        system.rejectWrites = false
        await store.setBackgrounded(true)
        #expect(!store.recoveryFailed)
        #expect(system.live[backup] != nil)
        #expect(system.writes.count == 2)
        // Delivery of a late intent for the repaired ID must not leave two live alarms.
        await store.begin(backup)
        #expect(system.live.count == 1)
        #expect(system.live[backup] == nil)
        #expect(await store.finish(run))
        #expect(system.live.isEmpty)
    }

    @Test func anIntentReceivedBeforeUnlockIsNotLost() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, date: start)
        #expect(await open().save(plan))
        let source = try #require(system.writes.first)
        let data = try Data(contentsOf: file)
        try Data().write(to: file)
        let store = open(after: 3600)
        await store.begin(source.id)
        #expect(store.active == nil)
        try data.write(to: file)
        await store.restoreSeries()
        #expect(store.active?.plan == plan)
        #expect(store.active?.sourceID == source.id)
    }

    @Test func lateRegistrationCannotRingAfterExplicitConfirmation() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await open().save(WakePlan(time: 360, date: start)))
        let source = try #require(system.writes.first)
        let store = open(after: 3600)
        system.live.removeAll()
        system.pause = true
        let handoff = Task { await store.begin(source.id) }
        for _ in 0..<100 where system.deferred == nil { await Task.yield() }
        guard let continuation = system.deferred else {
            system.pause = false
            handoff.cancel()
            Issue.record("The registration did not reach the simulated handoff")
            return
        }
        let run = try #require(store.active)
        system.pause = false
        await store.restoreSeries()
        #expect(system.writes == [source])
        #expect(await store.finish(run, emergency: true))
        continuation.resume()
        await handoff.value
        #expect(system.live.isEmpty)
        #expect(open().active == nil)
    }

    @Test func emergencyExitClearsTheRecoveryWithoutSchedulingAnOptionalCheck() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let options = WakeOptions(steps: [WakeStep(kind: .math)], verify: true)
        #expect(await open().save(WakePlan(time: 360, date: start, options: options)))
        let alarm = try #require(system.writes.first)
        let store = open(after: 3600)
        system.live.removeAll()
        await store.begin(alarm.id)
        let run = try #require(store.active)
        #expect(!run.plan.options.steps.isEmpty)
        #expect(await store.finish(run, emergency: true))
        #expect(!system.writes.contains { $0.followUp })
        #expect(store.active == nil)
        #expect(system.live.isEmpty)
    }

    @Test func failedSnoozeKeepsTheAlarmAndChallengeActive() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let options = WakeOptions(steps: [WakeStep(kind: .typing)], limit: 1)
        #expect(await open().save(WakePlan(time: 360, date: start, options: options)))
        let alarm = try #require(system.writes.first)
        let store = open(after: 3600)
        system.live.removeAll()
        await store.begin(alarm.id)
        let run = try #require(store.active)
        system.rejectWrites = true
        #expect(await store.finish(run, snooze: true) == false)
        #expect(store.active?.id == run.id)
        #expect(store.active?.plan.options.limit == 1)
        #expect(system.live.count == 1)
        #expect(store.error != nil)
        system.rejectWrites = false
        #expect(await store.finish(run, snooze: true))
        #expect(system.live.count == 1)
        #expect(system.writes.last?.followUp == true)
        #expect(system.writes.last?.override?.limit == 0)
    }

    @Test func overlappingAlarmsDoNotReplaceAnUnfinishedChallenge() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let setup = open()
        let first = WakePlan(time: 360, date: start, options: WakeOptions(steps: [.init(kind: .typing)]))
        let second = WakePlan(time: 361, date: start)
        #expect(await setup.save(first))
        #expect(await setup.save(second))
        let firstTicket = try #require(system.writes.first)
        let secondTicket = try #require(system.writes.last)
        system.live.removeAll()
        let store = open(after: 3661)
        await store.begin(firstTicket.id)
        await store.begin(secondTicket.id)
        let run = try #require(store.active)
        #expect(run.plan.id == first.id)
        #expect(await store.finish(run))
        let next = try #require(store.active)
        #expect(next.plan.id == second.id)
        #expect(await store.finish(run) == false)
        #expect(await store.finish(next))
        #expect(store.active == nil)
        #expect(system.live.isEmpty)
    }

    @Test func previousVersionIsUpgradedOnlyAfterItsReplacementIsConfirmed() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, date: start)
        #expect(await open().save(plan))
        let old = try #require(system.writes.first)
        var data = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var tickets = try #require(data["tickets"] as? [[String: Any]])
        tickets[0].removeValue(forKey: "deliveryVersion")
        data["tickets"] = tickets
        try JSONSerialization.data(withJSONObject: data).write(to: file)
        let near = open(after: 3550)
        await near.restoreSeries()
        #expect(system.writes == [old])
        let earlier = open()
        system.rejectWrites = true
        await earlier.restoreSeries()
        #expect(system.live[old.id] != nil)
        system.rejectWrites = false
        await earlier.restoreSeries()
        #expect(system.writes.count == 2)
        #expect(system.live.count == 1)
        #expect(system.live[old.id] == nil)
        await earlier.restoreSeries()
        #expect(system.writes.count == 2)
    }

    @Test func validatesClockWeekdaysAndStateInsteadOfTrustingTheIdentifierAlone() throws {
        let plan = WakePlan(weekdays: [2, 6])
        let wanted = try WakeTicket(owner: plan.id, days: plan.weekdays).schedule(for: plan)
        let sorted = Alarm.Schedule.relative(.init(time: .init(hour: 7, minute: 0), repeats: .weekly([.friday, .monday])))
        #expect(WakeRegistration(schedule: sorted, state: .scheduled).confirms(wanted))
        #expect(!WakeRegistration(schedule: sorted, state: .paused).confirms(wanted))
        #expect(!WakeRegistration(schedule: .fixed(start), state: .scheduled).confirms(wanted))
        #expect(!WakeRegistration(schedule: nil, state: .scheduled).confirms(wanted))
        #expect(throws: WakeScheduleError.unconfirmed) {
            _ = try WakeTicket(owner: plan.id, days: [9]).schedule(for: plan)
        }
    }
}
