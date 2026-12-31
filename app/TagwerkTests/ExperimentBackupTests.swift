import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// Fixed civil dates and synthetic answers shared by the archive and private-cloud tests.
@MainActor
enum ExperimentSamples {
    final class Clock { var now = testNow() }
    static let start = PlanDay(date: testNow(), calendar: testCalendar())
    static let second = start.adding(days: 7, calendar: testCalendar())
    static let next = second.adding(days: 1, calendar: testCalendar())
    static let question = "Synthetic private question"

    static func focusPlan(start: PlanDay, calendar: Calendar) -> ExperimentPlan {
        ExperimentPlan(kind: .focusLength, question: question, a: "Short", b: "Long",
                       eligibility: "Study", metric: "Focus", low: "Low", high: "High",
                       start: start, weeks: 2, weekdays: [start.weekday(in: calendar)])
    }

    static func open(_ container: ModelContainer) -> ExperimentStore {
        ExperimentStore(container: container, now: { next.date(wallMinutes: 600, calendar: testCalendar()) },
                        calendar: testCalendar())
    }

    @discardableResult
    static func insert(in container: ModelContainer) throws -> (full: UUID, sparse: UUID) {
        let clock = Clock()
        let store = ExperimentStore(container: container, now: { clock.now }, calendar: testCalendar())
        let old = ExperimentPlan(kind: .buffer, question: question, prediction: "Private prediction",
                                 a: "First", b: "Second", eligibility: "Lecture", metric: "Private metric",
                                 low: "Low", high: "High", start: start, weeks: 4, weekdays: [2, 4])
        let full = try store.start(old) { true }
        try store.toggleRelease(id: full, on: start)
        try store.record(.rating(5), id: full, on: start, conflict: true)
        clock.now = second.date(wallMinutes: 600, calendar: testCalendar())
        try store.record(.rating(1), id: full, on: second)
        try store.record(.context(.exam), id: full, on: second)
        try store.stop(full)
        try store.conclude(full, with: .tryA)

        let long = ExperimentPlan(kind: .focusLength, question: question, a: "Short", b: "Long",
                                  eligibility: "Study", metric: "Focus", low: "Low", high: "High",
                                  start: second, weeks: 1_000_000, weekdays: Set(1...7))
        let sparse = try store.start(long) { true }
        try store.record(.rating(3), id: sparse, on: second)
        clock.now = next.date(wallMinutes: 600, calendar: testCalendar())
        try store.record(.actual(.other), id: sparse, on: second)
        try store.record(.omit(.cancelled), id: sparse, on: next)
        return (full, sparse)
    }
}

@MainActor
struct ExperimentBackupTests {
    private let container: ModelContainer
    private let service: BackupService
    private let material: BackupCrypto.KeyMaterial
    private let password = "Synthetic password"

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        service = try BackupService(context: container.mainContext, settings: AppSettings.current(in: container.mainContext),
                                    keyStore: .inMemory())
        let salt = Data(repeating: 42, count: 16)
        material = BackupCrypto.KeyMaterial(key: BackupCrypto.deriveKey(password: password, salt: salt, iterations: 1_000),
                                            salt: salt, iterations: 1_000)
    }

    private func target(_ container: ModelContainer, wakePlansRestorer: @escaping @MainActor ([WakePlan]) throws -> Void = { _ in }) throws -> BackupService {
        let context = container.mainContext
        return try BackupService(context: context, settings: AppSettings.current(in: context), keyStore: .inMemory(),
                                 wakePlansRestorer: wakePlansRestorer)
    }

    @Test func encryptedArchivesAndSafetyCopiesRestoreFullAndSparseDrawsWithoutExpansion() throws {
        let ids = try ExperimentSamples.insert(in: container)
        let original = ExperimentSamples.open(container)
        let expected = try ExperimentBackup.collect(in: container.mainContext)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.experimentsModuleEnabled = false
        let plain = try service.makeBackupFile(includePrivate: true).data
        for data in [plain, try service.makeBackupData(includePrivate: true), try service.makeSafetyCopyData()] {
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains(ExperimentSamples.question) && !text.contains("drawSeed"))
            #expect(!text.contains(ids.full.uuidString) && !text.contains(ids.sparse.uuidString))
            #expect(try service.inspectFile(data).entities.experiments == nil)
        }
        try service.enableEncryption(with: material)
        let file = try service.makeBackupFile(includePrivate: false).data
        let safety = try service.makeSafetyCopyData()
        let destination = try ModelContainerFactory.make(inMemory: true)
        let receiver = try target(destination)
        for data in [file, safety, file] {
            #expect(BackupCrypto.isEncrypted(data))
            let inspection = try receiver.inspectFile(data, password: password)
            #expect(inspection.entities.experiments == expected)
            #expect(inspection.counts.experiments == 2 && inspection.counts.experimentRatings == 3)
            try receiver.restore(inspection)
            let reopened = ExperimentSamples.open(destination)
            #expect(!reopened.loadFailed && reopened.experiments == original.experiments)
            let full = try #require(reopened.experiment(ids.full))
            #expect(full.details.drawSeed == nil && full.days.count == 8)
            #expect(full.details.conclusion == .tryA && full.days.first?.released == true)
            #expect(ExperimentComparison(days: full.days).higherA == 1)
            let sparse = try #require(reopened.experiment(ids.sparse))
            #expect(sparse.details.drawSeed == UInt64.max && sparse.days.count == 4)
            #expect(sparse.dayCount == 7_000_000 && sparse.entry(on: sparse.end) == original.active?.entry(on: sparse.end))
            #expect(sparse.entry(on: ExperimentSamples.next)?.omission == .cancelled)
            #expect(try destination.mainContext.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 12)
        }

        let counts = receiver.currentCounts()
        #expect(counts.experiments == 2 && counts.experimentRatings == 3)
        for older in [plain, try BackupCrypto.encrypt(plain, with: material)] {
            let inspection = try receiver.inspectFile(older, password: password)
            #expect(inspection.entities.experiments == nil)
            #expect(RestoreComparison.rows(device: counts, inspection: inspection).contains {
                $0.title == "Persönliche Experimente" && $0.file == nil && $0.device == 2
            })
            #expect(!RestoreComparison.warnsAboutExperiments(device: counts, inspection: inspection, encryptionEnabled: false))
            try receiver.restore(inspection)
            #expect(try ExperimentBackup.collect(in: destination.mainContext) == expected)
        }

        try original.delete(ids.full)
        try original.delete(ids.sparse)
        let empty = try service.inspectFile(service.makeBackupFile().data)
        #expect(empty.entities.experiments == [])
        let rows = RestoreComparison.rows(device: counts, inspection: empty)
        #expect(rows.contains { $0.title == "Persönliche Experimente" && $0.file == 0 && $0.hasFewerEntriesInBackup })
        #expect(rows.contains { $0.title == "Bewertete Versuchstage" && $0.device == 3 && $0.hasFewerEntriesInBackup })
        #expect(RestoreComparison.warnsAboutExperiments(device: counts, inspection: empty, encryptionEnabled: false))
        #expect(!RestoreComparison.warnsAboutExperiments(device: counts, inspection: empty, encryptionEnabled: true))
        try receiver.restore(empty)
        #expect(try ExperimentBackup.collect(in: destination.mainContext).isEmpty)
    }

    @Test func consecutiveExperimentsRestoreAcrossTheBerlinAndLosAngelesRoutineBoundary() throws {
        let berlin = testCalendar()
        var pacific = berlin
        pacific.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let clock = ExperimentSamples.Clock()
        let start = PlanDay(year: 2027, month: 1, day: 11)
        let last = start.adding(days: 7, calendar: berlin)
        let next = last.adding(days: 1, calendar: berlin)
        clock.now = start.date(wallMinutes: 450, calendar: berlin)
        let source = ExperimentStore(container: container, now: { clock.now }, calendar: berlin)
        let plan = ExperimentSamples.focusPlan(start: start, calendar: berlin)
        let earlier = try source.start(plan) { true }
        try source.record(.rating(4), id: earlier, on: start)
        clock.now = next.date(wallMinutes: 450, calendar: berlin)
        let later = try source.start(ExperimentSamples.focusPlan(start: next, calendar: berlin)) { true }
        #expect(source.today == next && source.active?.id == later && source.focusSuggestion == .a)
        #expect(source.experiment(earlier)?.details.stoppedOn == nil)

        let writer = try BackupService(context: container.mainContext, settings: AppSettings.current(in: container.mainContext),
                                       calendar: berlin, now: { clock.now }, keyStore: .inMemory())
        try writer.enableEncryption(with: material)
        let file = try writer.makeBackupFile().data
        let destination = try ModelContainerFactory.make(inMemory: true)
        let context = destination.mainContext
        let receiver = try BackupService(context: context, settings: AppSettings.current(in: context),
                                         calendar: pacific, now: { clock.now }, keyStore: .inMemory())
        let restored = ExperimentStore(container: destination, now: { clock.now }, calendar: pacific)
        let inspection = try receiver.inspectFile(file, password: password)
        try receiver.restore(inspection)
        restored.reload()
        #expect(!restored.loadFailed && restored.today == last)
        #expect(restored.active?.id == earlier && restored.focusSuggestion == .b)
        #expect(restored.openExperiments.map(\.id) == [earlier, later] && restored.history.isEmpty)
        #expect(restored.planned(on: next)?.id == later)
        #expect(restored.experiment(earlier)?.rated == 1)
        #expect(try ExperimentBackup.collect(in: context) == inspection.entities.experiments)

        clock.now = next.date(wallMinutes: 239, calendar: pacific)
        #expect(restored.active?.id == earlier && restored.focusSuggestion == .b)
        clock.now.addTimeInterval(60)
        #expect(restored.active?.id == later && restored.focusSuggestion == .a)
        #expect(restored.history.map(\.id) == [earlier])
        #expect(try ExperimentBackup.collect(in: context) == inspection.entities.experiments)
    }

    @Test func actualOverlapIsRejectedEvenWhenBothPeriodsAreInThePast() throws {
        let calendar = testCalendar()
        let start = PlanDay(year: 2020, month: 1, day: 6)
        func draw(start: PlanDay) throws -> ExperimentBackup {
            let plan = ExperimentPlan(kind: .custom, question: ExperimentSamples.question, a: "A", b: "B",
                                      eligibility: "Daily", metric: "Score", low: "Low", high: "High",
                                      start: start, weeks: 2, weekdays: Set(1...7))
            let days = try #require(ExperimentDay.schedule(start: start, weekdays: plan.weekdays,
                                                          weeks: plan.weeks, calendar: calendar, aFirst: { true }))
            let details = PersonalExperiment.Details(plan: plan, createdAt: start.startDate(in: calendar))
            return ExperimentBackup(id: UUID(), details: details, days: Array(days))
        }
        let first = try draw(start: start)
        let second = try draw(start: start.adding(days: 13, calendar: calendar))
        #expect(throws: ExperimentBackup.Failure.overlappingPlans) {
            try ExperimentBackup.validated([second, first], calendar: calendar)
        }
    }

    @Test func untouchedSeedRestoresWithoutRowsAndFirstEditPersistsExactlyOnePair() throws {
        let start = ExperimentSamples.next
        let plan = ExperimentPlan(kind: .custom, question: ExperimentSamples.question, a: "One", b: "Two",
                                  eligibility: "Daily", metric: "Answer", low: "Low", high: "High",
                                  start: start, weeks: 20, weekdays: Set(1...7))
        let original = ExperimentSamples.open(container)
        let id = try original.start(plan) { false }
        let expected = try #require(original.active)
        #expect(expected.details.drawSeed == 0 && expected.days.isEmpty)
        try service.enableEncryption(with: material)
        let inspection = try service.inspectFile(service.makeBackupFile().data)
        let destination = try ModelContainerFactory.make(inMemory: true)
        let receiver = try target(destination)
        try receiver.restore(inspection)
        let restored = ExperimentSamples.open(destination)
        #expect(restored.active == expected)
        try restored.record(.rating(4), id: id, on: start)
        #expect(try destination.mainContext.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 2)
        try receiver.restore(inspection)
        restored.reload()
        #expect(restored.active == expected)
        #expect(try destination.mainContext.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 0)
    }

    @Test func plainInjectionAndInvalidEncryptedRowsAreRejectedBeforeReplacement() throws {
        let ids = try ExperimentSamples.insert(in: container)
        let values = try ExperimentBackup.collect(in: container.mainContext)
        let full = try #require(values.first { $0.id == ids.full })
        let sparse = try #require(values.first { $0.id == ids.sparse })
        var envelope = try JSONDecoder().decode(BackupService.Envelope.self, from: service.makeBackupData())
        envelope.entities.experiments = values
        #expect(throws: BackupService.BackupError.damaged) { try service.inspectFile(JSONEncoder().encode(envelope)) }
        try service.enableEncryption(with: material)
        var wrongSeed = sparse.details
        wrongSeed.drawSeed = 0
        let incomplete = ExperimentBackup(id: sparse.id, details: sparse.details, days: Array(sparse.days.dropLast()))
        var duplicateDays = full.days
        duplicateDays[1] = duplicateDays[0]
        let plan = full.details.plan
        let reversed = try #require(ExperimentDay.schedule(start: plan.start, weekdays: plan.weekdays, weeks: plan.weeks,
                                                           calendar: testCalendar(), aFirst: { false }))
        var sameArm = full.days
        sameArm[0] = reversed[0]
        let invalid = [
            [full, full], [incomplete],
            [ExperimentBackup(id: full.id, details: full.details, days: sameArm)],
            [ExperimentBackup(id: full.id, details: full.details, days: duplicateDays)],
            [ExperimentBackup(id: full.id, details: full.details, days: Array(full.days.dropLast(2)))],
            [ExperimentBackup(id: sparse.id, details: wrongSeed, days: sparse.days)]
        ]
        for payload in invalid {
            envelope.entities.experiments = payload
            let bytes = try BackupCrypto.encrypt(JSONEncoder().encode(envelope), with: material)
            #expect(throws: BackupService.BackupError.damaged) { try service.inspectFile(bytes) }
        }
        #expect(try ExperimentBackup.collect(in: container.mainContext) == values)
    }

    @Test func conflictingFrozenDefinitionsAndUnreadableLocalRowsCannotReplaceOtherData() throws {
        try ExperimentSamples.insert(in: container)
        try service.enableEncryption(with: material)
        let incoming = try service.inspectFile(service.makeBackupFile().data)
        let destination = try ModelContainerFactory.make(inMemory: true)
        let receiver = try target(destination)
        let context = destination.mainContext
        let full = try #require(incoming.entities.experiments?.first { $0.details.drawSeed == nil })
        let plan = full.details.plan
        let opposite = try #require(ExperimentDay.schedule(start: plan.start, weekdays: plan.weekdays, weeks: plan.weeks,
                                                           calendar: testCalendar(), aFirst: { false }))
        let collision = ExperimentBackup(id: full.id, details: full.details, days: Array(opposite))
        try ExperimentBackup.replace([collision], in: context)
        context.insert(LocalTask(title: "Keep on failure"))
        try context.save()
        #expect(throws: BackupService.BackupError.damaged) { try receiver.restore(incoming) }
        #expect(try ExperimentBackup.collect(in: context) == [collision])

        let orphan = try ExperimentDayRecord(id: UUID(), entry: full.days[0])
        context.insert(orphan)
        try context.save()
        #expect(receiver.currentCounts().experimentsUnavailable)
        #expect(try receiver.inspectFile(receiver.makeBackupFile().data).entities.experiments == nil)
        try receiver.enableEncryption(with: material)
        #expect(throws: BackupService.BackupError.experimentsUnavailable) { try receiver.makeBackupFile() }
        #expect(throws: BackupService.BackupError.experimentsUnavailable) { try receiver.makeSafetyCopyData() }
        #expect(throws: BackupService.BackupError.experimentsUnavailable) { try receiver.restore(incoming) }
        #expect(try context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Keep on failure"])
        #expect(try context.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 9)
    }

    @Test(arguments: [true, false])
    func lateFailureRecoversBothTablesWithOrWithoutLocalKey(encrypted: Bool) throws {
        try ExperimentSamples.insert(in: container)
        try service.enableEncryption(with: material)
        let incoming = try service.makeBackupFile().data
        let destination = try ModelContainerFactory.make(inMemory: true)
        try ExperimentSamples.insert(in: destination)
        let before = try ExperimentBackup.collect(in: destination.mainContext)
        let replacement = try ExperimentBackup.collect(in: container.mainContext)
        var reachedAlarms = false
        let receiver = try target(destination) { _ in
            reachedAlarms = true
            #expect(try ExperimentBackup.collect(in: destination.mainContext) == replacement)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        if encrypted { try receiver.enableEncryption(with: material) }
        let inspection = try receiver.inspectFile(incoming, password: password)
        let safety = try receiver.makeSafetyCopyData()
        #expect(try receiver.inspectFile(safety).entities.experiments == (encrypted ? before : nil))
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try receiver.restore(inspection, recoveringFrom: safety)
        }
        #expect(reachedAlarms)
        #expect(try ExperimentBackup.collect(in: destination.mainContext) == before)
        #expect(!ExperimentSamples.open(destination).loadFailed)
        // The in-memory rollback is independent of whether the rest of the copy can be opened.
        reachedAlarms = false
        #expect(throws: BackupService.BackupError.recoveryFailed) {
            try receiver.restore(inspection, recoveringFrom: Data())
        }
        #expect(reachedAlarms)
        #expect(try ExperimentBackup.collect(in: destination.mainContext) == before)
    }
}
