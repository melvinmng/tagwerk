import Foundation
import HealthBridge
import Testing
import TagwerkCore
@testable import Tagwerk

/// The way into the section "Warte auf" of the task list (the day page's line "n wartende Aufgaben ruhen").
@MainActor
struct WaitingNavigationTests {
    private func makeEnvironment() throws -> AppEnvironment {
        let container = try ModelContainerFactory.make(inMemory: true)
        return try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(), health: FakeHealthStore(),
                                  snapshotWriter: WidgetSnapshotWriter(directory: nil, reload: {}))
    }

    @Test func showWaiting_expandsAndSwitchesTab() throws {
        let environment = try makeEnvironment()
        environment.settings.waitingSectionExpanded = false
        environment.taskList.filter = .remote
        environment.taskList.remoteFilter = .jira
        environment.tasksPath = [.projectProgressOverview]
        #expect(environment.waitingRevealRequests == 0)
        environment.showWaiting()
        #expect(environment.settings.waitingSectionExpanded)
        #expect(environment.taskList.filter == .all)
        #expect(environment.taskList.remoteFilter == .jira)
        #expect(environment.tasksPath.isEmpty)
        #expect(environment.requestedTab == 1)
        #expect(environment.waitingRevealRequests == 1)
        // Every request counts, also when the section is open already: the list scrolls to it each time.
        environment.showWaiting()
        #expect(environment.waitingRevealRequests == 2)
    }

    @Test func environment_connectsTheWaitingStoreToTheTaskList() throws {
        let environment = try makeEnvironment()
        #expect(environment.taskList.activeItems == environment.taskList.items)
        #expect(environment.waitingStore.marks().isEmpty && environment.taskList.waitingMarks.isEmpty)
    }
}
