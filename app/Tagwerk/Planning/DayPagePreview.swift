import SwiftUI
import TagwerkCore

/// The neighbouring day beside the shown page while its plan is not loaded yet: the date and a progress indicator.
/// Once the plan is there, the preview is the real page itself (`DayView.preview(of:)`).
struct DayPagePreview: View {
    let model: PlanningModel
    let day: PlanDay

    var body: some View {
        let range = day...day
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(PlanHeaderText.caption(scope: .day, anchor: day, today: model.today, range: range, calendar: model.calendar))
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondaryText)
                Text(PlanHeaderText.title(scope: .day, anchor: day, range: range, calendar: model.calendar))
                    .font(.title3.bold())
            }
            ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            Spacer()
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .background(Color(.systemBackground), ignoresSafeAreaEdges: [])
    }
}

/// The neighbouring week while the page is dragged: one row per day with capacity and planned tasks, no interaction.
struct WeekPagePreview: View {
    let model: PlanningModel
    let weekStart: PlanDay
    let plans: [DayPlan]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if plans.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
                ForEach(plans) { plan in
                    VStack(alignment: .leading, spacing: 4) {
                        WeekDayHeader(plan: plan, calendar: model.calendar, isToday: plan.day == model.today)
                        weekRows(of: plan)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .scrollDisabled(true)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .background(Color(.systemBackground))
    }

    /// The rows the shown week has for this day, in the same order and rows, without interaction.
    @ViewBuilder
    private func weekRows(of plan: DayPlan) -> some View {
        let content = model.weekContent(for: plan)
        let marks = DayPageExtras(deadlineEventIDs: Set(content.timed.compactMap { $0.deadline?.eventID }))
        Group(subviews: Group {
            ForEach(content.weekRows) { row in
                switch row {
                case .deadline(let deadline):
                    WeekDeadlineLine(deadline: deadline, calendar: model.calendar)
                case .allDay(let event):
                    TimelineLine(allDay: event, source: plan.copySources[event.id],
                                 reminderMark: model.reminderMark(for: event, taskID: plan.links[event.id]))
                case .timed(let entry):
                    if let taskID = entry.taskID {
                        BlockEntryRow(model: model, plan: plan, event: entry.event, taskID: taskID, marks: marks, trips: entry.trips) {}
                    } else {
                        EventEntryRow(model: model, plan: plan, event: entry.event, marks: marks, trips: entry.trips) {}
                    }
                }
            }
            ForEach(plan.assigned) { task in Text(task.title).font(.subheadline).lineLimit(1) }
        }) { rows in
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider() }
                    row
                }
            }
        }
    }
}
