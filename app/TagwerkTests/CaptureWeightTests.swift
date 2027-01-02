import Foundation
import HealthBridge
import SwiftData
import SwiftUI
import Testing
import TagwerkCore
@testable import Tagwerk

/// Entering a weight in the capture model, the quick-entry layout and the morning row.
@MainActor
struct CaptureWeightTests {
    let container: ModelContainer
    let store: IntakeStore
    let settings: AppSettings
    let calendar = Calendar.tagwerk
    let clock = Clock()

    final class Clock { var now = Date() }

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = IntakeStore(context: container.mainContext)
        settings = try AppSettings.current(in: container.mainContext)
        clock.now = PlanDay(year: 2026, month: 11, day: 18).startDate(in: .tagwerk).addingTimeInterval(7 * 3600 + 5 * 60)
    }

    func make(_ health: FakeHealthStore) -> CaptureModel {
        let clock = self.clock
        let mirror = HealthMirror(store: store, health: health, now: { clock.now })
        return CaptureModel(store: store, mirror: mirror, health: health, settings: settings, calendar: calendar,
                            now: { clock.now }, waitsForHealth: true)
    }

    private func weight(_ kg: Double = 82.1) -> WeightValue { WeightValue(id: UUID(), date: clock.now, kilograms: kg) }

    @Test func submissionBlocksRepeatedTapsAndKeepsItsIdentityForRetry() {
        var submission = WeightSubmission()
        let id = submission.newID
        let first = submission.begin()
        let repeated = submission.begin()
        #expect(first && !repeated)
        submission.retryAfterFailure()
        #expect(submission.attempted && !submission.busy)
        let retry = submission.begin()
        #expect(retry && submission.newID == id)
    }

    @Test func failedInsertCanRetryWithoutPrematureDismissalUndoOrHealth() async {
        let health = FakeHealthStore()
        let model = make(health)
        let entry = WeightValue(id: UUID(), date: clock.now, kilograms: 81.7, bodyFatPercent: 18.3)
        var commits = 0
        store.saveWeightContext = { _ in throw CocoaError(.fileWriteUnknown) }
        let failed = await model.saveWeight(entry, original: nil) { commits += 1 }
        #expect(failed == .failed && commits == 0)
        #expect(store.weight(entry.id) == nil && model.undo == nil)
        #expect(health.groupRequests(.body) == 0 && health.weights.isEmpty)
        store.saveWeightContext = { try $0.save() }
        let retry = await model.saveWeight(entry, original: nil) {
            #expect(store.weight(entry.id) == entry)
            #expect(health.groupRequests(.body) == 0)
            commits += 1
        }
        let notice = model.undo
        let duplicate = await model.saveWeight(entry, original: nil) { commits += 1 }
        #expect(retry == .saved && duplicate == .conflict && commits == 1)
        #expect(notice?.action == .remove(entry.id) && model.undo == notice)
        #expect(health.weights.map(\.version) == [1])
    }

    @Test func failedEditAndDeleteKeepOriginalVersionAndHealthState() async {
        let health = FakeHealthStore()
        let model = make(health)
        let original = weight()
        await model.saveWeight(original, original: nil)
        let notice = model.undo
        var edited = original
        edited.date = clock.now.addingTimeInterval(-60)
        edited.kilograms = 80
        edited.bodyFatPercent = 19
        store.saveWeightContext = { _ in throw CocoaError(.fileWriteUnknown) }
        #expect(await model.saveWeight(edited, original: original) == .failed)
        #expect(await model.deleteWeight(original) == .failed)
        #expect(store.weight(original.id) == original && store.healthSynced(original.id))
        #expect(store.dueDeletions(now: .distantFuture).isEmpty)
        #expect(model.undo == notice && health.weights.map(\.version) == [1])
        store.saveWeightContext = { try $0.save() }
        #expect(await model.saveWeight(edited, original: original) == .saved)
        #expect(health.weights.map(\.version) == [1, 2])
    }

    @Test func staleMeasurementCannotOverwriteDeleteOrRecreateAnotherContextsChanges() async {
        let health = FakeHealthStore()
        let model = make(health)
        let original = weight()
        store.addWeight(original)
        let other = IntakeStore(context: ModelContext(container))
        var changed = original
        changed.bodyFatPercent = 22
        #expect(other.saveWeight(changed, original: original) == .saved)
        var draft = original
        draft.kilograms = 83
        #expect(await model.saveWeight(draft, original: original) == .conflict)
        #expect(await model.deleteWeight(original) == .conflict)
        #expect(other.weight(original.id) == changed)
        #expect(other.deleteWeight(changed, healthNotBefore: clock.now).0 == .saved)
        #expect(await model.saveWeight(draft, original: original) == .conflict)
        #expect(IntakeStore(context: ModelContext(container)).weight(original.id) == nil)
        #expect(model.undo == nil && health.weights.isEmpty && health.groupRequests(.body) == 0)
    }

    @Test func weightStartDate_respectsEntryContextAndExistingMeasurements() {
        let model = make(FakeHealthStore())
        let yesterday = model.day.adding(days: -1, calendar: calendar)
        #expect(WeightSheet.startDate(existing: nil, initialDate: model.entryDate, now: model.currentDate) == clock.now)
        model.show(yesterday)
        let dailyStart = WeightSheet.startDate(existing: nil, initialDate: model.entryDate, now: model.currentDate)
        #expect(PlanDay(date: dailyStart, calendar: calendar) == yesterday)
        #expect(calendar.dateComponents([.hour, .minute, .second], from: dailyStart)
                == calendar.dateComponents([.hour, .minute, .second], from: clock.now))
        #expect(WeightSheet.startDate(existing: nil, initialDate: nil, now: model.currentDate) == clock.now)
        let existing = weight()
        #expect(WeightSheet.startDate(existing: existing, initialDate: dailyStart, now: model.currentDate) == existing.date)
    }

    @Test func dailyWeightAcrossDaylightSaving_isSavedAndMirroredOnDisplayedDay() async throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let clock = self.clock
        clock.now = try #require(berlin.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 9, minute: 30)))
        let health = FakeHealthStore()
        let mirror = HealthMirror(store: store, health: health, now: { clock.now })
        let model = CaptureModel(store: store, mirror: mirror, health: health, settings: settings, calendar: berlin,
                                 now: { clock.now }, waitsForHealth: true)
        let yesterday = PlanDay(year: 2026, month: 3, day: 28)
        model.show(yesterday)
        let start = WeightSheet.startDate(existing: nil, initialDate: model.entryDate, now: model.currentDate)
        #expect(PlanDay(date: start, calendar: berlin) == yesterday)
        #expect(berlin.component(.hour, from: start) == 9 && berlin.component(.minute, from: start) == 30)
        #expect(clock.now.timeIntervalSince(start) == 23 * 3600)
        let entry = WeightValue(id: UUID(), date: start, kilograms: 82.1)
        await model.saveWeight(entry, original: nil)
        #expect(store.weight(entry.id)?.date == start)
        #expect(model.current.latestWeight == entry)
        #expect(model.current.hasEntries && !model.current.hasLogEntries)
        #expect(model.page(for: model.today).latestWeight == nil)
        #expect(health.weights.first?.date == start)
        #expect(model.undo?.action == .remove(entry.id))
        model.show(model.today)
        #expect(model.page(for: yesterday).latestWeight == entry)
        await model.undoLast()
        #expect(store.weight(entry.id) == nil && health.weights.isEmpty)
        #expect(!model.page(for: yesterday).hasEntries)
    }

    @Test func saveWeight_storesIt_offersUndo_andAsksTheBodyGroupOnce() async {
        let health = FakeHealthStore()
        let model = make(health)
        let entry = weight()
        await model.saveWeight(entry, original: nil)
        #expect(store.weight(entry.id) == entry)
        #expect(model.undo?.action == .remove(entry.id))
        #expect(health.groupRequests(.body) == 1)
        #expect(health.weights.map(\.kilograms) == [82.1], "the entry is mirrored once the group was asked")
        await model.saveWeight(weight(81.8), original: nil)
        #expect(health.groupRequests(.body) == 1, "the sheet of iOS appears at the first weight only")
    }

    @Test func saveWeight_withoutConnectedHealth_asksNothing() async {
        let health = FakeHealthStore(access: .notDetermined)
        let model = make(health)
        await model.saveWeight(weight(), original: nil)
        #expect(health.groupRequests(.body) == 0)
        #expect(health.weights.isEmpty)
        #expect(store.latestWeight()?.kilograms == 82.1, "the entry is kept in Tagwerk")
    }

    @Test func undo_removesTheNewWeight_andItsHealthCopy() async {
        let health = FakeHealthStore()
        let model = make(health)
        let entry = weight()
        await model.saveWeight(entry, original: nil)
        await model.undoLast()
        #expect(store.weight(entry.id) == nil)
        #expect(health.weights.isEmpty, "the mirrored sample is removed with the entry")
    }

    @Test func editWeight_keepsOneEntry_withAHigherVersion() async {
        let health = FakeHealthStore()
        let model = make(health)
        var entry = weight()
        await model.saveWeight(entry, original: nil)
        let original = entry
        entry.kilograms = 81.5
        await model.saveWeight(entry, original: original)
        #expect(store.weights(in: DateInterval(start: clock.now.addingTimeInterval(-60), end: clock.now.addingTimeInterval(60))).count == 1)
        #expect(health.weights.map(\.version) == [1, 2])
    }

    @Test func deleteAndUndoWeight_refreshTheDailyWeightOverview() async {
        let model = make(FakeHealthStore(access: .notDetermined))
        let first = WeightValue(id: UUID(), date: clock.now.addingTimeInterval(-3600), kilograms: 82.1, bodyFatPercent: 20)
        let later = weight(81.8)
        await model.saveWeight(first, original: nil)
        await model.saveWeight(later, original: nil)
        #expect(model.weightOverview.today == first.kilograms)

        #expect(await model.deleteWeight(first) == .saved)
        #expect(store.weight(first.id) == nil)
        #expect(model.undo?.action == .restore(first.id))
        #expect(model.weightOverview.today == later.kilograms)
        #expect(model.weightOverview.latest == later.kilograms)

        await model.undoLast()
        #expect(store.weight(first.id) == first)
        #expect(model.weightOverview.today == first.kilograms)
        #expect(model.weightOverview.latest == first.kilograms)
    }

    @Test func latestKnownKilograms_takesTheNewestOwnOrForeignValue() async {
        let health = FakeHealthStore()
        health.setGroupAccess(.asked, for: .body)
        let model = make(health)
        #expect(await model.latestKnownKilograms() == nil)
        health.foreignWeights = [ForeignWeight(id: UUID(), date: clock.now.addingTimeInterval(-86_400), kilograms: 83.3, sourceName: "Waage")]
        #expect(await model.latestKnownKilograms() == 83.3)
        store.addWeight(weight(82.0))
        #expect(await model.latestKnownKilograms() == 82.0)
    }

    @Test func allowBodyAccess_asksTheGroupOnceFromTheSettings() async {
        let health = FakeHealthStore()
        let model = make(health)
        await model.allowBodyAccess()
        #expect(health.groupRequests(.body) == 1)
        #expect(model.bodyAccess == .asked)
        await model.allowBodyAccess()
        #expect(health.groupRequests(.body) == 1)
    }

    /// #316: the one consent of the Health card covers the weight, so the first weight is written without another sheet.
    @Test func weightAfterTheHealthCard_isWrittenWithoutASecondSheet() async {
        let health = FakeHealthStore(access: .notDetermined, stepsAccess: .notAsked)
        let model = make(health)
        await model.reload()
        await model.connectHealth()
        #expect(model.weightWriteAccess == .allowed)
        let entry = weight()
        await model.saveWeight(entry, original: nil)
        #expect(health.groupRequests(.body) == 0)
        #expect(health.weights.map(\.kilograms) == [82.1])
        #expect(model.isInHealth(entry.id))
    }

    /// #316: a refused write permission is visible and the entry waits, instead of failing silently.
    @Test func weightWithARefusedWritePermission_staysLocal_andTheStatusSaysSo() async {
        let health = FakeHealthStore()
        health.setGroupAccess(.asked, for: .body)
        health.setWriteAccess(.denied, for: .weight)
        health.incompleteWrites = true
        let model = make(health)
        let entry = weight()
        await model.saveWeight(entry, original: nil)
        #expect(store.weight(entry.id) == entry, "the entry is kept in Tagwerk")
        #expect(model.weightWriteAccess == .denied)
        #expect(!model.isInHealth(entry.id), "it stays marked for a later retry")
    }

    @Test func weightWriteStatus_followsTheSheetOfTheBodyGroup() async {
        let health = FakeHealthStore()
        let model = make(health)
        await model.reload()
        #expect(model.weightWriteAccess == .notAsked)
        await model.allowBodyAccess()
        #expect(model.weightWriteAccess == .allowed)
    }

    // MARK: Layout and row

    @Test func quickEntry_handsEachActionAFullRowAtTheLargestSizes() {
        #expect(QuickEntryLayout.columns(for: .large) == 4)
        #expect(QuickEntryLayout.columns(for: .xLarge) == 2)
        #expect(QuickEntryLayout.columns(for: .accessibility2) == 2)
        #expect(QuickEntryLayout.columns(for: .accessibility3) == 1)
        #expect(QuickEntryLayout.columns(for: .accessibility5) == 1)
    }

    @Test func quickEntry_fitsTheLongestLocalizedLabelBeforeLayingOutARow() {
        let labels: [CGFloat] = [46, 44, 71, 58]
        #expect(ActionGridLayout.columns(width: 308, gap: 8, idealWidths: labels, maximumColumns: 4) == 4)
        #expect(ActionGridLayout.columns(width: 307, gap: 8, idealWidths: labels, maximumColumns: 4) == 2)
        #expect(ActionGridLayout.columns(width: 309, gap: 8, idealWidths: labels, maximumColumns: 2) == 2)
        #expect(ActionGridLayout.columns(width: 309, gap: 8, idealWidths: labels, maximumColumns: 1) == 1)
        #expect(ActionGridLayout.columns(width: 260, gap: 8, idealWidths: [82, 82, 92], maximumColumns: 3) == 1)
    }

    @Test func morningRow_hiddenWhenSwitchedOff_andOnOtherDays() {
        let today = PlanDay(year: 2026, month: 11, day: 18)
        #expect(MorningSheet.showsWeightRow(enabled: true, day: today, today: today))
        #expect(!MorningSheet.showsWeightRow(enabled: false, day: today, today: today))
        #expect(!MorningSheet.showsWeightRow(enabled: true, day: today.adding(days: -1, calendar: calendar), today: today))
        #expect(settings.morningWeightEnabled, "on by default: the row replaces a notification")
        #expect(!settings.bodyFatEnabled, "off by default (decision KG4b)")
    }
}
