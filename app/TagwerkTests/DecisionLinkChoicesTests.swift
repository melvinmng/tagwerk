import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct DecisionLinkChoicesTests {
    private func environment(store: InMemoryReminderStore) throws -> AppEnvironment {
        try AppEnvironment(modelContainer: ModelContainerFactory.make(inMemory: true),
                           notificationCenter: FakeNotificationCenter(), health: FakeHealthStore(),
                           snapshotWriter: WidgetSnapshotWriter(directory: nil, reload: {}), reminderStore: store)
    }

    @Test func aCachedReminderDisappearsOnDeselectionShoppingAssignmentOrLostAccess() async throws {
        let reminders = InMemoryReminderStore(
            lists: [ListInfo(id: "list", title: "Test", colorHex: nil, kind: .calDAV)],
            records: [ReminderRecord(id: "1", title: "Private", notes: nil, due: nil, ekPriority: 0,
                                     isCompleted: false, listID: "list", lastModified: nil)])
        let app = try environment(store: reminders)
        app.settings.selectedReminderListIDs = ["list"]
        await app.taskList.reload(only: [.reminders])
        let choices = DecisionLinkChoices(environment: app)
        let reads = reminders.openReminderCalls
        let key = TaskID(source: .reminders, rawValue: "1")
        #expect(choices.tasks.map(\.id) == [key])
        app.settings.selectedReminderListIDs = []
        #expect(choices.tasks.isEmpty)
        app.settings.selectedReminderListIDs = ["list"]
        app.settings.shoppingListID = "list"
        #expect(choices.tasks.isEmpty)
        app.settings.shoppingListID = nil
        #expect(choices.tasks.map(\.id) == [key])
        reminders.accessState = .denied
        #expect(choices.tasks.isEmpty)
        #expect(choices.projects.map(\.id) == [.local])
        #expect(reminders.openReminderCalls == reads)
    }

    @Test func onlyCurrentProjectPlacementsAreShownAndAnUnverifiedJiraProviderIsIgnored() async throws {
        let app = try environment(store: InMemoryReminderStore())
        app.settings.remoteModuleEnabled = true
        app.settings.selectedProjectIDs = ["P"]
        var task = makeTask("Example", source: .github)
        task.statuses = [SubContainerStatus(subContainerID: "P", subContainerName: "Project", current: "Open",
                                            options: [], isWritable: false)]
        let github = FakeTaskProvider(source: .github, tasks: [task, makeTask("Outside", source: .github)])
        await app.taskList.register(github, reloadOnlySource: true)
        let jira = FakeTaskProvider(source: .jira, tasks: [makeTask("Unverified", source: .jira)])
        await app.taskList.register(jira, reloadOnlySource: true)
        let choices = DecisionLinkChoices(environment: app)
        #expect(choices.tasks.map(\.id) == [task.id])
        app.settings.selectedProjectIDs = ["Other"]
        #expect(choices.tasks.isEmpty)
        app.settings.selectedProjectIDs = ["P"]
        app.settings.remoteModuleEnabled = false
        #expect(choices.tasks.isEmpty)
        app.settings.remoteModuleEnabled = true
        github.offlineSince = testNow()
        await app.taskList.reload(only: [.github])
        #expect(choices.tasks.isEmpty)
    }

    #if DEBUG && targetEnvironment(simulator)
    @Test func jiraNeedsTheActiveSessionEvenWhileTheListStillContainsItsTasks() async throws {
        let app = try environment(store: InMemoryReminderStore())
        app.settings.remoteModuleEnabled = true
        let jira = app.jira.installDemo()
        await app.taskList.register(jira, reloadOnlySource: true)
        let choices = DecisionLinkChoices(environment: app)
        let item = try #require(app.taskList.items.first { $0.id.source == .jira })
        #expect(choices.tasks.contains { $0.id == item.id })
        jira.api.session.invalidate()
        #expect(choices.tasks.isEmpty)
    }
    #endif
}
