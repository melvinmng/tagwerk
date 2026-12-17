import Foundation
import TagwerkCore

extension TaskListModel {
    /// The follow-up days of the waiting marks that are on screen, for the notification plan: marks of open tasks that are listed, and
    /// marks of tasks that left the lists (their snapshot supplies the title). Marks without a follow-up day and marks of sources that
    /// are not shown stay out, because `waitingMarks` and `detachedWaitingMarks` only hold what is shown (plan A6).
    var followUpReminders: [FollowUpReminder] {
        var reminders: [FollowUpReminder] = []
        for item in items where !item.isCompleted {
            guard let info = waitingMarks[item.id.key], let day = info.followUp else { continue }
            reminders.append(FollowUpReminder(taskID: item.id, title: item.title, day: day, since: info.since, personName: info.personName))
        }
        for mark in detachedWaitingMarks {
            guard let id = mark.taskID, let day = mark.followUp else { continue }
            reminders.append(FollowUpReminder(taskID: id, title: mark.title, day: day, since: mark.since, personName: mark.personName))
        }
        return reminders
    }
}
