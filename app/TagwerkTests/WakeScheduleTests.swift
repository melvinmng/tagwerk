@preconcurrency import AlarmKit
import Foundation
import Testing
@testable import Tagwerk

@MainActor
private final class WakeTestScheduler: WakeScheduling {
    var authorized = true
    var accessRequests = 0
    var live: [UUID: WakeRegistration] = [:]
    var writes: [WakeTicket] = []
    var cancellations: [UUID] = []
    var omitNextRegistration = false
    var readsFail = false
    var rejectWrites = false

    func requestAccess() async throws -> Bool {
        accessRequests += 1
        return authorized
    }

    func registrations() throws -> [UUID: WakeRegistration] {
        if readsFail { throw CocoaError(.fileReadNoPermission) }
        return live
    }

    func schedule(_ ticket: WakeTicket, plan: WakePlan) async throws {
        if rejectWrites { throw WakeScheduleError.unconfirmed }
        writes.append(ticket)
        if omitNextRegistration {
            omitNextRegistration = false
            return
        }
        live[ticket.id] = WakeRegistration(schedule: try ticket.schedule(for: plan), state: .scheduled)
    }

    func cancel(_ id: UUID) throws {
        cancellations.append(id)
        live.removeValue(forKey: id)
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
        await atWake.dismissSimple(fired.id)
        let check = try #require(system.writes.last)
        #expect(check.followUp)
        #expect(atWake.nextFollowUp(after: start)?.date == check.date)
        #expect(atWake.nextFollowUp(after: start)?.title == String(localized: "Wach-Prüfung"))
        #expect(check.override?.verify == false)
        #expect(check.date == start.addingTimeInterval(3901))
        system.live.removeAll()
        let beforeCheck = open(after: 3840)
        await beforeCheck.restoreSeries()
        #expect(system.writes == [fired, check, check])
        system.live.removeAll()
        let afterCheck = open(after: 3902)
        await afterCheck.restoreSeries()
        #expect(system.live.isEmpty)
        #expect(system.writes.count == 3)
    }

    @Test func snoozeKeepsItsLimitAndCanBeCancelledWithTheOwningPlan() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let plan = WakePlan(time: 360, weekdays: Set(1...7), options: WakeOptions(snooze: 2, limit: 1))
        let store = open()
        #expect(await store.save(plan))
        #expect(await store.finish(WakeRun(plan: plan), snooze: true))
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
        await open().restoreSeries()
        #expect(system.live.isEmpty)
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
