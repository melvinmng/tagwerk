import AIKit
import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct EventLinkReliabilityTests {
    private enum Failure: Error { case read, write }

    @MainActor
    private final class Faults {
        var failRead = false
        var failWrite = false
        var saves = 0

        func store(in context: ModelContext) -> EventLinkStore {
            EventLinkStore(context: context, fetchLinks: { context in
                if self.failRead { throw Failure.read }
                return try context.fetch(FetchDescriptor<EventTaskLink>())
            }, saveContext: { context in
                self.saves += 1
                if self.failWrite { throw Failure.write }
                try context.save()
            })
        }
    }

    private let faults = Faults()
    private let original = ProbeHarness.task("Original")
    private let replacement = ProbeHarness.task("Replacement")

    private func model() async throws -> PlanningModel {
        let harness = try ProbeHarness(tasks: [original, replacement])
        harness.store("e", title: replacement.title, from: harness.at(18, 14))
        let context = harness.container.mainContext
        let blocks = BlockPlanner(store: harness.calendarStore, planStore: harness.planStore, links: faults.store(in: context),
                                  settings: harness.settings, calendar: harness.calendar)
        await harness.taskList.reload()
        let model = PlanningModel(taskList: harness.taskList, calendarStore: harness.calendarStore, reminderStore: harness.accessStore,
                                  planStore: harness.planStore, efforts: RecurringEffortStore(context: context),
                                  blocks: blocks, settings: harness.settings, marks: EventMarkStore(context: context),
                                  now: testNow, calendar: harness.calendar)
        await model.reload()
        return model
    }

    @Test func readFailureNeverWritesOrReplacesManualMatchWithAutomaticMatch() async throws {
        let model = try await model()
        #expect(await model.link(eventID: "e", to: original.id))
        faults.failRead = true
        #expect(await model.link(eventID: "e", to: replacement.id) == false)
        #expect(await model.unlink(eventID: "e") == false)
        #expect(faults.saves == 1)
        await model.reload()
        #expect(model.linkOrigin(eventID: "e") == .manual)
        #expect(model.days.first?.links["e"] == original.id)
        faults.failRead = false
        #expect(await model.unlink(eventID: "e"))
        #expect(model.linkOrigin(eventID: "e") == .automatic)
        #expect(model.linkedTask(eventID: "e")?.id == replacement.id)
    }

    @Test func failedWritesPreserveOtherEditsAndCannotLeakIntoLaterSave() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let links = faults.store(in: context)
        #expect(links.link(eventID: "e", to: original.id))
        let originalRecord = try #require(context.fetch(FetchDescriptor<EventTaskLink>()).first)
        let createdAt = originalRecord.createdAt
        let settings = try AppSettings.current(in: context)
        settings.bufferMinutes = 37
        faults.failWrite = true
        #expect(!links.link(eventID: "new", to: replacement.id))
        #expect(links.manualLinks() == ["e": original.id])
        #expect(!links.link(eventID: "e", to: replacement.id))
        #expect(links.manualLinks() == ["e": original.id])
        #expect(!links.unlink(eventID: "e"))
        #expect(links.manualLinks() == ["e": original.id])
        #expect(settings.bufferMinutes == 37)
        #expect(context.hasChanges)
        try context.save()
        let reader = ModelContext(container)
        let records = try reader.fetch(FetchDescriptor<EventTaskLink>())
        #expect(records.count == 1)
        #expect(records.first?.eventKey == "e")
        #expect(records.first?.taskKey == original.id.key)
        #expect(records.first?.createdAt == createdAt)
        #expect(try AppSettings.current(in: reader).bufferMinutes == 37)
        faults.failWrite = false
        #expect(links.link(eventID: "new", to: replacement.id))
        #expect(links.link(eventID: "e", to: replacement.id))
        #expect(links.manualLinks()["e"] == replacement.id)
        #expect(links.unlink(eventID: "e"))
        #expect(EventLinkStore(context: ModelContext(container)).manualLinks() == ["new": replacement.id])
    }

    @Test func pickerStaysOpenUntilRetryAndUnlinkCanBeRetried() async throws {
        let model = try await model()
        let submission = EventLinkSubmission()
        var dismissals = 0
        faults.failWrite = true
        let first = submission.submit(change: { await model.link(eventID: "e", to: original.id) }, onSuccess: { dismissals += 1 })
        #expect(submission.submit(change: { true }) == nil)
        await first?.value
        #expect(submission.failed)
        #expect(!submission.isSubmitting)
        #expect(dismissals == 0)
        #expect(model.linkOrigin(eventID: "e") == .automatic)
        faults.failWrite = false
        await submission.submit(change: { await model.link(eventID: "e", to: original.id) }, onSuccess: { dismissals += 1 })?.value
        #expect(!submission.failed)
        #expect(dismissals == 1)
        faults.failWrite = true
        await submission.submit(change: { await model.unlink(eventID: "e") })?.value
        #expect(submission.failed)
        #expect(model.linkedTask(eventID: "e")?.id == original.id)
        faults.failWrite = false
        await submission.submit(change: { await model.unlink(eventID: "e") })?.value
        #expect(!submission.failed)
        #expect(model.linkOrigin(eventID: "e") == .automatic)
    }

    @Test func commandReportsReadAndWriteErrorsBeforeSuccessfulRetry() async throws {
        let model = try await model()
        let tools = AppTools(taskList: model.taskList, planning: model, planner: nil, events: { _ in [] })
        let call = ToolCall(id: "c", name: "link_event_to_task", arguments: Data(#"{"event_id":"e","task_id":"local:Original"}"#.utf8))
        for read in [true, false] {
            faults.failRead = read
            faults.failWrite = !read
            let output = await tools.run(call)
            let result = try #require(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
            #expect(result["error"] as? String == String(localized: "Speichern fehlgeschlagen. Bitte erneut versuchen."))
            #expect(result["ok"] == nil)
        }
        faults.failWrite = false
        let output = await tools.run(call)
        #expect(output == AppTools.json(["ok": true]))
        #expect(model.linkedTask(eventID: "e")?.id == original.id)
    }
}
