import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct UndatedInboxTests {
    private func item(_ source: TaskSource, _ id: String = "same", people: [String]? = nil) -> TaskItem {
        TaskItem(id: TaskID(source: source, rawValue: id), title: "Same title", notes: nil, due: nil,
                 priority: nil, estimateMinutes: nil, isCompleted: false,
                 container: TaskContainer(id: "selected", name: "List", colorHex: nil), url: nil,
                 version: "v1", editableFields: [.due], assignees: people)
    }

    private func rows(_ tasks: [TaskItem]) -> [TaskItem] {
        UndatedInbox.rows(tasks, githubLogin: "alex", jiraAccount: "ID", reminderLists: ["selected"])
    }

    @Test func pendingOrOfflineIsNeverAConfirmedZeroAndRevocationHidesOldRows() {
        #expect(InboxEntry(count: 0, confirmed: false) == .check)
        #expect(InboxEntry(count: 0, confirmed: true) == .hidden)
        #expect(InboxEntry(count: 1, confirmed: true) == .populated(1))
        #expect(InboxEntry(count: 1, confirmed: false) == .populated(nil))
        #expect(InboxEntry(count: 1, confirmed: false, accessible: false) == .hidden)
        #expect(InboxEntry(count: 0, confirmed: true, accessible: false) == .hidden)
    }

    @Test func combinesSelectedListsAndOwnIssuesOncePerSourceEvenWithAStartDate() {
        let reminder = item(.reminders)
        var github = item(.github, people: ["sam", "Alex"])
        github.earliestStartDay = PlanDay(year: 2027, month: 1, day: 1)
        let jira = item(.jira, people: ["ID"])
        let tasks = [reminder, github, jira, github, reminder, jira, item(.local)]
        #expect(rows(tasks).map(\.id) == [github.id, jira.id, reminder.id])
        #expect(UndatedInbox.rows(tasks, githubLogin: nil, jiraAccount: nil, reminderLists: []).isEmpty)
    }

    @Test func excludesUnassignedForeignUnknownAndUnselectedSources() {
        var excluded = item(.reminders)
        excluded.container = TaskContainer(id: "shopping", name: "Other", colorHex: nil)
        #expect(rows([excluded, item(.github, "unknown"), item(.github, "empty", people: []),
                      item(.github, "other", people: ["sam"]), item(.jira, "empty", people: []),
                      item(.jira, "other", people: ["id"]), item(.jira, "unknown")]).isEmpty)
    }

    @Test func onlyTheConfirmedDueDateOrCompletionRemovesEachRow() {
        for var task in [item(.reminders), item(.github, people: ["alex"]), item(.jira, people: ["ID"])] {
            task.due = DueDate(year: 2027, month: 2, day: 1)
            #expect(rows([task]).isEmpty)
            task.due = nil
            #expect(rows([task]) == [task])
            task.isCompleted = true
            #expect(rows([task]).isEmpty)
        }
    }
}
