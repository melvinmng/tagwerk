import SwiftUI
import TagwerkCore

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
                ForEach(model.followUps) { task in row(task).groupedListRow() }
            } header: {
                Text(DayWaitingText.followUpTitle).foregroundStyle(.secondaryText)
                    .accessibilityIdentifier(AccessibilityID.PlanWaiting.followUp)
            } footer: {
                WrappingTextLabel(text: DayWaitingText.followUpFooter, style: .footnote,
                                  color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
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
                    AppTelemetry.client.record(.planningAssign)
                    Task { await model.commitToShownDay(task.id) }
                }
                .buttonStyle(.bordered).tint(.primary)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            WrappingTextLabel(text: task.title)
            if let info = model.taskList.waitingDisplayInfo(for: task) {
                let overdue = info.followUp.map { $0 < model.today } ?? false
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "hourglass")
                        .font(.caption)
                        .foregroundStyle(overdue ? Color.orangeText : Color.secondaryText)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: DayWaitingText.followUpLine(info, today: model.today, calendar: model.calendar),
                                      style: .caption1,
                                      color: UIColor(named: overdue ? "TextOrange" : "TextSecondary") ?? .secondaryLabel)
                }
            }
        }
    }
}
