import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ProjectStatusDraftSourceTests {
    @Test func draftingNeverLoadsAProjectOrReadsTimeWithoutSelection() async throws {
        let reference = ProjectProgressReference(kind: .gitHubProject, id: "p", title: "Hidden")
        let recorder = ProjectProgressStoreTests.Recorder()
        let now = recorder.clock
        let key = TaskID(source: .github, rawValue: "a").key
        let range = ProjectRange(start: now.addingTimeInterval(-3600), end: now)
        let fact = ProjectItemFact(id: "a", title: "Private", status: "In progress")
        recorder.answers[reference.key] = .success(ProjectFactsLoad(facts: [fact], fetchedAt: now))
        var sources = recorder.sources()
        var reads = 0
        sources.catalog = { Issue.record("Unexpected catalog request"); return ProjectCatalog() }
        sources.time = { keys, window in
            reads += 1
            #expect(keys == [key])
            #expect(window == range)
            return ProjectTimeInputs(focus: [.init(taskKey: key, start: now.addingTimeInterval(-7200), end: now)])
        }
        let store = ProjectProgressStore(sources: sources, now: { now })
        #expect(store.draftLoad(for: reference) == nil)
        #expect(recorder.loads.isEmpty)
        await store.load(reference)
        let load = try #require(store.draftLoad(for: reference))
        let draft = store.statusDraft(for: reference, load: load, waitingKeys: [key], range: range,
                                      now: now, calendar: testCalendar(), includeTime: false)
        #expect(draft.render(blocks: [.waiting], format: .plain, language: .english).hasSuffix("1 task"))
        #expect(reads == 0)
        let timed = store.statusDraft(for: reference, load: load, waitingKeys: [], range: range,
                                      now: now, calendar: testCalendar(), includeTime: true)
        #expect(timed.render(blocks: [.time], format: .plain, language: .english).hasSuffix("60 min"))
        #expect(reads == 1)
        #expect(recorder.loads == [reference.key: 1])

        recorder.answers[reference.key] = .failure(.noAccess)
        await store.load(reference, force: true)
        #expect(store.draftLoad(for: reference) == nil)
        recorder.answers[reference.key] = .success(ProjectFactsLoad(facts: [fact], isTruncated: true, fetchedAt: now))
        await store.load(reference, force: true)
        #expect(store.draftLoad(for: reference) == nil)
        store.clearGitHub()
        #expect(store.draftLoad(for: reference) == nil)
    }

    @Test func saveOnlyCreatesAnExactFreeNoteAndRemovesFailedInsert() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let store = NoteStore(context: context)
        let existing = try #require(store.create(text: "Private"))
        existing.isLocked = true
        try context.save()
        let text = "# Status\n\n## In Arbeit\n- 1 Aufgabe"
        let failing = NoteStore(context: context, saveContext: { _ in throw CocoaError(.fileWriteUnknown) })
        #expect(!failing.saveStatusDraft(text))
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<NoteRecord>()) == 1)
        #expect(store.saveStatusDraft(text))
        let notes = try context.fetch(FetchDescriptor<NoteRecord>())
        #expect(notes.count == 2)
        let saved = try #require(notes.first { $0.id != existing.id })
        #expect(saved.text == text && saved.kind == .free && saved.folderID == nil)
        #expect(existing.isLocked && existing.text == "Private")
    }
}
