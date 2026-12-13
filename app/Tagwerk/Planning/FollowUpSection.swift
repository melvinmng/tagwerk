import SwiftUI
import TagwerkCore

/// Identifiers of the waiting places of the day page.
extension AccessibilityID {
    enum PlanWaiting {
        /// The header of the section "Nachfassen" on today's page.
        static let followUp = "plan.followUp"
        static func actions(_ title: String) -> String { "plan.followUp.actions.\(title)" }
        /// The first line of the row "n wartende Aufgaben ruhen"; the button beside it has `hintShow`.
        static let waitingHint = "plan.waitingHint"
        static let hintShow = "plan.waitingHint.show"
    }
}

/// The section "Nachfassen" of today's day page (list mode): waiting tasks whose follow-up is due and that the page would not show
/// otherwise. The rows are like the other open tasks of the page, with the follow-up line and the button "Heute"; a task only counts
/// towards the load once it is planned (WA13a).
struct FollowUpSection: View {
    let model: PlanningModel
    let onOpenTask: (TaskID) -> Void
    let menuActions: (TaskItem) -> TaskMenuActions
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !model.followUps.isEmpty {
            Section {
                ForEach(model.followUps) { task in row(task) }
            } header: {
                Text(DayWaitingText.followUpTitle).foregroundStyle(.secondaryText)
                    .accessibilityIdentifier(AccessibilityID.PlanWaiting.followUp)
            } footer: {
                Text(DayWaitingText.followUpFooter).foregroundStyle(.secondaryText)
            }
        }
    }

    private func row(_ task: TaskItem) -> some View {
        // At accessibility sizes the button moves under the texts, as in the other task rows of the page.
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
        return layout {
            FollowUpTexts(model: model, task: task)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { onOpenTask(task.id) }
                .contextMenu { TaskContextMenu(item: task, actions: menuActions(task)) }
            HStack {
                Button(DayPanelText.commitTitle(day: model.today, today: model.today, calendar: model.calendar)) {
                    Task { await model.commitToShownDay(task.id) }
                }
                .buttonStyle(.bordered)
                FollowUpActionsMenu(task: task)
            }
        }
    }
}

struct FollowUpActionsMenu: View {
    let task: TaskItem

    var body: some View {
        Menu {
            WaitingMenuSection(item: task)
        } label: {
            Label("Aktionen", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .menuOrder(.fixed)
        .accessibilityIdentifier(AccessibilityID.PlanWaiting.actions(task.title))
    }
}

/// Title and follow-up line of a due follow-up. The line has the symbol, the person and the day; the warning tone only for a day
/// that has passed, and the words say the same.
struct FollowUpTexts: View {
    let model: PlanningModel
    let task: TaskItem
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 2) {
            Text(task.title).lineLimit(isLarge ? nil : 2)
            if let info = model.taskList.waitingMarks[task.id.key] {
                let overdue = info.followUp.map { $0 < model.today } ?? false
                Label(DayWaitingText.followUpLine(info, today: model.today, calendar: model.calendar), systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(overdue ? Color.orangeText : Color.secondaryText)
                    .lineLimit(isLarge ? nil : 2)
            }
        }
    }
}
