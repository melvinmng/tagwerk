import SwiftUI
import TagwerkCore

/// Seven local days, with assignments beside their remaining effort and due date.
struct WeekCapacitySections: View {
    let overview: WeekCapacityOverview
    let model: WeekPlanningModel
    @Environment(\.locale) private var locale

    var body: some View {
        Section {
            if !overview.hasCalendarAccess {
                Label("Ohne Kalenderzugriff fehlen Termine und Zeitblöcke.", systemImage: "calendar.badge.exclamationmark")
                    .foregroundStyle(.orangeText)
            }
            Text("Frei nach Terminen, Pausen, Fahrzeiten, Puffern, Zeitblöcken und Wiederholungen. Eine Tageszuordnung reserviert keine Uhrzeit.")
                .font(.footnote).foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !overview.earlier.isEmpty {
            Section {
                ForEach(overview.earlier) { row in taskRow(row).groupedListRow() }
            } header: {
                Text("Vor dieser Woche fällig").foregroundStyle(.secondaryText)
            }
        }
        ForEach(overview.days) { day in
            Section {
                daySummary(day)
                    .groupedListRow()
                ForEach(day.rows) { row in taskRow(row).groupedListRow() }
                ForEach(day.additionalOccurrences) { item in
                    occurrenceRow(title: item.title, minutes: item.minutes)
                        .groupedListRow()
                }
                ForEach(day.events) { event in
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.title)
                            if let time = event.time {
                                Text("Kalenderfrist · \(DateText.time(time, calendar: model.calendar, locale: locale))")
                                    .font(.subheadline).foregroundStyle(.secondaryText)
                            } else {
                                Text("Kalenderfrist").font(.subheadline).foregroundStyle(.secondaryText)
                            }
                        }
                    } icon: { Image(systemName: "flag.fill") }
                    .groupedListRow()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func daySummary(_ day: WeekCapacityOverview.Day) -> some View {
        let capacity = day.source.capacity
        let overflow = Int(clamping: Int128(capacity.recurringOverflowMinutes) + Int128(max(0, day.assignedMinutes - capacity.freeMinutes)))
        return VStack(alignment: .leading, spacing: 5) {
            Text(date(day.id)).font(.headline)
            Text(freeText(day)).font(.title3.weight(.semibold)).monospacedDigit()
            if day.assignedMinutes > 0 {
                Text("Zugeordnet · \(CapacityText.duration(day.assignedMinutes)) offen")
                    .font(.subheadline).foregroundStyle(.secondaryText)
            }
            if overflow > 0 {
                Text("\(CapacityText.duration(overflow)) zu viel").foregroundStyle(.orangeText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(AccessibilityID.WeekPlanning.day(day.id.dayKey))
    }

    private func occurrenceRow(title: String, minutes: Int, detail: String? = nil) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text("Wiederholung · \(CapacityText.duration(minutes)) offen")
                    .font(.subheadline).foregroundStyle(.secondaryText)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondaryText)
                }
            }
        } icon: { Image(systemName: "repeat") }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.WeekPlanning.task)
    }

    @ViewBuilder
    private func taskRow(_ row: WeekCapacityOverview.Row) -> some View {
        let detail = details(row)
        VStack(alignment: .leading, spacing: 6) {
            if let minutes = row.occurrenceMinutes {
                occurrenceRow(title: row.task.title, minutes: minutes, detail: detail.isEmpty ? nil : detail)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.task.title).font(.body.weight(.medium))
                    Text(detail).font(.subheadline).foregroundStyle(.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(AccessibilityID.WeekPlanning.task)
            }
            if !row.choices.isEmpty {
                Menu {
                    ForEach(overview.days.filter { row.choices.contains($0.id) }) { day in
                        Button(choice(day, for: row.task)) {
                            Task {
                                if await model.assign(row.task, to: day.id) {
                                    let message = String(localized: "„\(row.task.title)“ für \(date(day.id)) eingeplant.")
                                    AccessibilityNotification.Announcement(message).post()
                                }
                            }
                        }
                        .accessibilityIdentifier(AccessibilityID.WeekPlanning.choice(day.id.dayKey))
                    }
                } label: {
                    Label("Tag zuordnen", systemImage: "calendar.badge.plus")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .disabled(model.isAssigning)
                .accessibilityLabel("„\(row.task.title)“ einem Tag zuordnen")
                .accessibilityValue(detail)
                .accessibilityIdentifier(AccessibilityID.WeekPlanning.assign)
            }
        }
    }

    private func date(_ day: PlanDay) -> String {
        if day.year != model.plannedWeek.year {
            return DateText.shortWeekday(day, calendar: model.calendar, locale: locale)
                + " " + DateText.numericDate(day, calendar: model.calendar, locale: locale)
        }
        return WeekPlanningSheet.dayText(day, calendar: model.calendar, locale: locale)
    }

    private func freeText(_ day: WeekCapacityOverview.Day) -> String {
        if day.id < overview.today { return String(localized: "Vergangen") }
        if day.source.isDayOff { return String(localized: "kein Arbeitstag") }
        return String(localized: "\(CapacityText.duration(day.source.capacity.freeMinutes)) frei")
    }

    private func choice(_ day: WeekCapacityOverview.Day, for task: TaskItem) -> String {
        var parts = [date(day.id), freeText(day)]
        if day.id.isAfterDueDate(task.due) { parts.append(String(localized: "nach Fälligkeit")) }
        return parts.joined(separator: " · ")
    }

    private func details(_ row: WeekCapacityOverview.Row) -> String {
        var parts: [String] = []
        if let assigned = row.assigned {
            parts.append(String(localized: "Geplant am \(date(assigned))"))
            if assigned.isAfterDueDate(row.task.due) { parts.append(String(localized: "nach Fälligkeit")) }
        }
        if !row.blocks.isEmpty {
            let days = row.blocks.map(date).joined(separator: ", ")
            parts.append(String(localized: "Zeitblöcke · \(days)"))
        }
        if let due = row.task.due {
            var when = date(PlanDay(due))
            if due.hasTime { when += " " + DateText.time(due.startDate(in: model.calendar), calendar: model.calendar, locale: locale) }
            parts.append(String(localized: "Fällig am \(when)"))
        }
        if row.isRecurring {
            if row.occurrenceMinutes == nil { parts.append(String(localized: "Wiederholung")) }
        } else if let minutes = row.effort?.remainingMinutes {
            parts.append(String(localized: "\(CapacityText.duration(minutes)) offen"))
            if row.effort?.adjustedTotalMinutes != nil { parts.append(String(localized: "Dauer nach Historie angepasst.")) }
        } else {
            parts.append(String(localized: "Aufwand fehlt"))
        }
        return parts.joined(separator: " · ")
    }
}
