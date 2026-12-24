import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The capsule with "Rückgängig" appears and the row goes before the write of the completion has ended; a failed write
/// brings the row back. "Rückgängig" while the write is still running waits for it.
@MainActor
struct TaskListModelUndoOfferTests {
    let provider = FakeTaskProvider(source: .local, tasks: [makeTask("Bericht", source: .local), makeTask("Zweite", source: .local)])
    let id = TaskID(source: .local, rawValue: "Bericht")

    private func makeModel() async -> TaskListModel {
        let model = TaskListModel(providers: [provider], now: testNow, calendar: testCalendar())
        await model.reload()
        return model
    }

    @Test func complete_offersUndoAndRemovesTheRowBeforeTheWriteEnds() async {
        let model = await makeModel()
        let gate = Gate()
        provider.applyGate = gate
        var offers: [TaskListModel.UndoOffer] = []
        model.onUndoOffered = { offers.append($0) }

        let completion = Task { await model.complete(id) }
        await gate.waitUntilEntered()
        #expect(offers.map(\.title) == ["Bericht"])
        #expect(!model.items.contains { $0.id == id })
        // Undoable only after the write: it needs the item as written.
        #expect(model.lastCompleted == nil)

        gate.open()
        let written = await completion.value
        #expect(written?.id == id)
        #expect(model.lastCompleted?.id == id)
        #expect(model.undoToken == offers[0].token)
        #expect(!model.items.contains { $0.id == id })
    }

    @Test func complete_whenTheWriteFails_bringsTheRowBackWithdrawsTheOfferAndReportsTheError() async {
        let model = await makeModel()
        provider.applyError = .failed("Speichern nicht möglich")
        var offers: [TaskListModel.UndoOffer] = []
        var withdrawn: [UUID] = []
        var failed: [TaskID] = []
        model.onUndoOffered = { offers.append($0) }
        model.onUndoWithdrawn = { withdrawn.append($0) }
        model.onCompletionFailed = { failed.append($0) }

        let result = await model.complete(id)

        #expect(result == nil)
        #expect(model.items.contains { $0.id == id })
        #expect(model.lastCompleted == nil)
        #expect(withdrawn == offers.map(\.token))
        #expect(failed == [id])
        #expect(model.lastError == "Speichern nicht möglich")
    }

    @Test func undoComplete_whileTheWriteRuns_waitsForItAndReopensTheTask() async {
        let model = await makeModel()
        let gate = Gate()
        provider.applyGate = gate

        let completion = Task { await model.complete(id) }
        await gate.waitUntilEntered()
        let undo = Task { await model.undoComplete() }
        for _ in 0..<20 { await Task.yield() }
        // The undo has not written anything yet: it waits for the completion.
        #expect(provider.appliedEdits.count == 1)

        gate.open()
        _ = await completion.value
        await undo.value

        #expect(provider.appliedEdits.count == 2)
        #expect(provider.tasks.first { $0.id == id }?.isCompleted == false)
        #expect(model.items.contains { $0.id == id })
        #expect(model.lastCompleted == nil)
    }

    @Test func undoComplete_whenTheWriteFailed_doesNothing() async {
        let model = await makeModel()
        provider.applyError = .failed("Speichern nicht möglich")
        await model.complete(id)
        provider.applyError = nil
        await model.undoComplete()
        #expect(provider.appliedEdits.count == 1)
    }

    @Test func expireUndo_whileTheWriteRuns_keepsTheCompletionFromBecomingUndoable() async {
        let model = await makeModel()
        let gate = Gate()
        provider.applyGate = gate
        var offers: [TaskListModel.UndoOffer] = []
        model.onUndoOffered = { offers.append($0) }

        let completion = Task { await model.complete(id) }
        await gate.waitUntilEntered()
        model.expireUndo(token: offers[0].token)
        gate.open()
        let written = await completion.value

        #expect(written?.id == id && written?.isCompleted == true)
        #expect(model.lastCompleted == nil)
        #expect(!model.items.contains { $0.id == id })
    }

    @Test func expireUndo_ofAnOlderOffer_doesNotCloseTheNewerOne() async {
        let model = await makeModel()
        var offers: [TaskListModel.UndoOffer] = []
        model.onUndoOffered = { offers.append($0) }
        await model.complete(id)
        await model.complete(TaskID(source: .local, rawValue: "Zweite"))
        #expect(offers.count == 2)
        model.expireUndo(token: offers[0].token)
        #expect(model.lastCompleted?.id.rawValue == "Zweite")
    }

    @Test func didSave_withACompletion_offersUndoAfterTheWrite() async {
        let model = await makeModel()
        var offers: [TaskListModel.UndoOffer] = []
        model.onUndoOffered = { offers.append($0) }
        var saved = model.items.first { $0.id == id }!
        saved.isCompleted = true
        model.didSave(saved)
        #expect(offers.map(\.title) == ["Bericht"])
        #expect(model.lastCompleted?.id == id)
    }

    @Test func didSave_withoutACompletion_offersNothing() async {
        let model = await makeModel()
        var offers: [TaskListModel.UndoOffer] = []
        model.onUndoOffered = { offers.append($0) }
        var saved = model.items.first { $0.id == id }!
        saved.title = "Bericht neu"
        model.didSave(saved)
        #expect(offers.isEmpty)
    }

    /// The row of a repeating reminder goes at once; the reminder stays open with its next date, and "Rückgängig" puts the earlier date back.
    @Test func complete_ofARepeatingReminder_offersUndoAndUndoPutsTheEarlierDateBack() async {
        let due = DueDate(year: 2026, month: 11, day: 18, hour: 12)
        let next = DueDate(year: 2026, month: 11, day: 19, hour: 12)
        var task = makeTask("Training", source: .reminders, due: due)
        task.recurrence = Recurrence(rule: .daily(interval: 1), start: PlanDay(due), end: nil, count: nil)
        let repeating = FakeTaskProvider(source: .reminders, tasks: [task])
        repeating.advanceDueOnCompletion = { _ in next }
        let model = TaskListModel(providers: [repeating], now: testNow, calendar: testCalendar())
        await model.reload()
        var offers: [TaskListModel.UndoOffer] = []
        model.onUndoOffered = { offers.append($0) }

        await model.complete(task.id)
        #expect(offers.count == 1)
        #expect(model.items.first { $0.id == task.id }?.due == next)

        await model.undoComplete()
        #expect(model.items.filter { $0.id == task.id }.map(\.due) == [due])
    }
}
