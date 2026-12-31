import Foundation
import RemindersKit
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct CalendarImportTests {
    @Test func copyArrivingAfterPreviewOnlyBlocksItsOwnCalendar() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        var draft = harness.draft("Meeting", from: harness.at(18, 12))
        #expect(!model.containsCopy(draft))
        let copy = harness.store("sync", title: draft.title, from: draft.start, calendarID: draft.calendarID)

        let blocked = try await model.importEvent(draft)
        #expect(blocked == nil)
        #expect(harness.calendarStore.writes.isEmpty)
        #expect(harness.calendarStore.storedEvents == [copy])

        draft.calendarID = "work"
        let created = try await model.importEvent(draft)
        #expect(created?.calendarID == "work")
        let repeated = try await model.importEvent(draft)
        #expect(repeated == nil)
        #expect(harness.calendarStore.writes == [.createEvent])
    }

    @Test func lostTargetDoesNotRedirectTheImport() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        var draft = harness.draft("Meeting", from: harness.at(18, 12))
        #expect(model.importCalendars.contains { $0.id == draft.calendarID })

        harness.calendarStore.calendars[0] = ListInfo(id: "plan", title: "Plan", colorHex: nil, kind: .calDAV, isWritable: false)
        let readOnly = try await model.importEvent(draft)
        #expect(readOnly == nil)
        harness.calendarStore.calendars.removeFirst()
        let removed = try await model.importEvent(draft)
        #expect(removed == nil)
        #expect(harness.calendarStore.writes.isEmpty)

        draft.calendarID = "work"
        let created = try await model.importEvent(draft)
        #expect(created?.calendarID == "work")
        #expect(harness.calendarStore.writes == [.createEvent])
    }

    @Test func lostAccessCannotTurnAnUnreadableCalendarIntoAnEmptyOne() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let draft = harness.draft("Meeting", from: harness.at(18, 12))
        #expect(!model.containsCopy(draft))
        for access in [AccessState.writeOnly, .denied] {
            harness.calendarStore.calendarAccessState = access
            let blocked = try await model.importEvent(draft)
            #expect(blocked == nil)
            #expect(model.importCalendars.isEmpty)
        }
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func cancelledCopyAndDifferentEndDoNotBlockAnActiveEvent() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let draft = harness.draft("Meeting", from: harness.at(18, 12))
        var cancelled = harness.store("old", title: draft.title, from: draft.start, calendarID: draft.calendarID)
        cancelled.isCancelled = true
        harness.calendarStore.storedEvents = [cancelled]
        harness.store("short", title: draft.title, from: draft.start, minutes: 30, calendarID: draft.calendarID)
        let created = try await model.importEvent(draft)
        #expect(created?.end == draft.end)
        #expect(harness.calendarStore.writes == [.createEvent])
        #expect(harness.calendarStore.event(id: cancelled.id) == cancelled)
    }
}
