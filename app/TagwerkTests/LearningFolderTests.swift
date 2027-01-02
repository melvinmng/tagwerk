import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct LearningFolderTests {
    @Test func disablingEitherFeaturePreservesTheOtherButDropsDependentRoutes() {
        let folder = TasksDestination.learningFolder(UUID())
        #expect(!TasksDestination.learning.closesLearningRoute(disabling: .recall, learningEnabled: true))
        #expect(TasksDestination.learning.closesLearningRoute(disabling: .studyGoals, learningEnabled: false))
        #expect(TasksDestination.recall.closesLearningRoute(disabling: .recall, learningEnabled: true))
        #expect(!TasksDestination.recall.closesLearningRoute(disabling: .studyGoals, learningEnabled: true))
        #expect(TasksDestination.studyGoals.closesLearningRoute(disabling: .studyGoals, learningEnabled: true))
        #expect(folder.closesLearningRoute(disabling: .notes, learningEnabled: true))
        #expect(!folder.closesLearningRoute(disabling: .studyGoals, learningEnabled: true))
        #expect(folder.closesLearningRoute(disabling: .studyGoals, learningEnabled: false))
    }

    @Test func markingPreservesTheFolderAndRejectsStaleAndUnknownMetadata() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = NoteStore(context: container.mainContext)
        let folder = try store.createFolder(name: "Statistics")
        let note = try #require(store.create(text: "Interval", folderID: folder.id))
        let original = try #require(LearningFolders.choices(store.folders()).first)
        #expect(!original.marked)
        #expect(store.markLearningFolder(original, marked: true))
        let selected = try #require(LearningFolders.choices(store.folders()).first)
        #expect(selected.marked)
        let data = try #require(folder.learningData)
        let marker = try JSONDecoder().decode(LearningFolders.Marker.self, from: data)
        #expect(marker.version == 1 && !marker.paused)
        #expect(!store.markLearningFolder(original, marked: true))
        #expect(store.markLearningFolder(selected, marked: false))
        #expect(folder.learningData == nil)
        #expect(LearningFolders.choices(store.folders()).first?.marked == false)
        #expect(note.folderID == folder.id && note.text == "Interval")

        let current = try #require(LearningFolders.choices(store.folders()).first)
        let journal = store.ensureJournalFolder()
        folder.parentID = journal.id
        #expect(!store.markLearningFolder(current, marked: true))
        #expect(folder.learningData == current.metadata)
        folder.parentID = nil

        folder.learningData = Data(#"{"version":1,"paused":true}"#.utf8)
        #expect(LearningFolders.choices(store.folders()).isEmpty)
        #expect(!store.markLearningFolder(current, marked: true))

        let future = Data(#"{"version":2,"paused":false}"#.utf8)
        folder.learningData = future
        #expect(!store.markLearningFolder(original, marked: true))
        #expect(folder.learningData == future)
        #expect(LearningFolders.choices(store.folders()).isEmpty)
    }

    @Test func failedSaveRestoresThePreviousMarker() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let folder = NoteFolderRecord(name: "Statistics")
        context.insert(folder)
        try context.save()
        let store = NoteStore(context: context, saveContext: { _ in throw CocoaError(.fileWriteUnknown) })
        let choice = try #require(LearningFolders.choices(store.folders()).first)
        #expect(!store.markLearningFolder(choice, marked: true))
        #expect(folder.learningData == nil)
    }

    @Test func incompleteAmbiguousAndPrivateAncestryNeverCreatesALink() {
        let root = NoteFolderRecord(name: "Root", role: .journal)
        let child = NoteFolderRecord(name: "Child", parentID: root.id)
        #expect(LearningFolders.choices([root, child]).isEmpty)
        #expect(LearningFolders.choices([child]).isEmpty)
        root.roleRaw = "unknown"
        #expect(LearningFolders.choices([root, child]).isEmpty)
        root.roleRaw = nil
        root.learningData = Data(#"{"version":1,"paused":true}"#.utf8)
        #expect(LearningFolders.choices([root, child]).isEmpty)
        root.learningData = nil
        #expect(LearningFolders.choices([root, root, child]).isEmpty)
        root.parentID = child.id
        #expect(LearningFolders.choices([root, child]).isEmpty)
    }
}
