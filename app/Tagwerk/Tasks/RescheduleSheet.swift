import SwiftUI
import TagwerkCore

/// Date picker for "Datum wählen …" when moving a task.
struct RescheduleDateSheet: View {
    let planning: Bool
    let item: TaskItem
    let calendar: Calendar
    let onPick: (DueDate) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(item: TaskItem, planning: Bool = false, plannedDay: PlanDay? = nil, calendar: Calendar, now: Date,
         onPick: @escaping (DueDate) -> Void) {
        self.planning = planning
        self.item = item
        self.calendar = calendar
        self.onPick = onPick
        _date = State(initialValue: Self.initialDate(due: item.due, planning: planning, plannedDay: plannedDay,
                                                       calendar: calendar, now: now))
    }

    static func initialDate(due: DueDate?, planning: Bool, plannedDay: PlanDay?, calendar: Calendar, now: Date) -> Date {
        if planning, let plannedDay { return plannedDay.startDate(in: calendar) }
        return due?.startDate(in: calendar) ?? now
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(item.title).font(.headline)
                    if planning, let due = item.due?.startDate(in: calendar) {
                        AdaptiveValueRow {
                            Text("Fälligkeit")
                        } value: {
                            Text(verbatim: due.formatted(date: .abbreviated, time: .omitted))
                                .foregroundStyle(.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.compact)
                    Text(planning ? String(localized: "Nur der Plantag ändert sich.") : String(localized: "Nur die Fälligkeit ändert sich."))
                        .font(.footnote).foregroundStyle(.secondaryText)
                }.padding()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    onPick(DueDate(date: date, includeTime: false, calendar: calendar))
                    dismiss()
                } label: {
                    let day = date.formatted(date: .abbreviated, time: .omitted)
                    Group {
                        if planning { Text("Für \(day) einplanen") }
                        else { Text("Fällig am \(day)") }
                    }.frame(maxWidth: .infinity, minHeight: 32)
                }
                .primaryFormAction()
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
            .environment(\.calendar, calendar)
            .navigationTitle(planning ? String(localized: "Einplanen") : String(localized: "Fälligkeit ändern"))
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
            }
        }
    }
}
