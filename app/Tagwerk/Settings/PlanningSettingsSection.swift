import RemindersKit
import SwiftUI
import TagwerkCore

/// "Planen" settings: working hours per weekday, plan calendar, deadline calendars, default duration.
struct PlanningSettingsSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Binding var calendars: [ListInfo]
    @State private var calendarError: String?

    var body: some View {
        @Bindable var settings = environment.settings
        Section {
            NavigationLink("Arbeitszeit je Wochentag", value: SettingsDestination.workSchedule)
            planCalendarRow
            NavigationLink(value: SettingsDestination.deadlineCalendars) {
                LabeledContent("Deadline-Kalender") {
                    Text(verbatim: deadlineSummary).foregroundStyle(.secondaryText)
                }
            }
            ValueStepper("Standarddauer", value: $settings.defaultTaskMinutes, in: 15...240, step: 15, kind: .durationMinutes,
                         unit: "min", display: CapacityText.duration)
            ValueStepper("Dauer neuer Termine", value: $settings.defaultEventMinutes, in: 15...240, step: 15, kind: .durationMinutes,
                         unit: "min", display: CapacityText.duration)
            NavigationLink(value: SettingsDestination.travel) {
                LabeledContent("Fahrzeit") {
                    Text(verbatim: TravelText.settingsSummary(
                        enabled: settings.travelTimeEnabled, transport: settings.travelTransport, hasHome: settings.homePlace != nil))
                        .foregroundStyle(.secondaryText)
                }
            }
            Toggle("Termine zusammenfassen (mit Rückfrage)", isOn: $settings.mergeDuplicateEvents)
            NavigationLink(value: SettingsDestination.dayPlanner) {
                LabeledContent("Tagesplaner") {
                    Text(verbatim: DayPlannerSettingsView.varietyName(settings.dayPlannerRules.variety))
                        .foregroundStyle(.secondaryText)
                }
            }
            .accessibilityIdentifier(AccessibilityID.TaskLoad.settingsRow)
            NavigationLink("Zusammenfassen-Regeln", value: SettingsDestination.mergeRules)
            Button("Zusammenfassungen zurücksetzen") { Task { await environment.planning.resetMergeDecisions() } }
            NavigationLink("Kalender-Diagnose", value: SettingsDestination.calendarDiagnostics)
        } header: {
            Text("Planen")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Termine aus Deadline-Kalendern (z. B. Klausuren) gelten als wichtige Deadlines. Einzelne Termine aus anderen Kalendern lassen sich im Termin-Blatt als Deadline markieren; die Markierung liegt nur in Tagwerk auf diesem Gerät, der Kalender bleibt unverändert. Aufgaben ohne Aufwand zählen mit der Standarddauer. Gleiche Termine in mehreren Kalendern fasst Tagwerk erst nach deiner Zustimmung zusammen.")
                .foregroundStyle(.secondaryText)
        }
        .onChange(of: settings.deadlineCalendarIDs) { _, _ in Task { await environment.planning.reload() } }
        .onChange(of: settings.mergeDuplicateEvents) { _, _ in Task { await environment.planning.reload() } }
    }

    @ViewBuilder private var planCalendarRow: some View {
        @Bindable var settings = environment.settings
        let writable = calendars.filter { environment.gateway.planCalendar(id: $0.id) != nil }
        if environment.gateway.planCalendar(id: settings.planCalendarID) == nil {
            Button("Plan-Kalender „Tagwerk“ anlegen") {
                do {
                    settings.planCalendarID = try environment.gateway.createPlanCalendar(named: "Tagwerk").id
                    calendars = environment.gateway.calendars()
                } catch {
                    calendarError = TaskListModel.message(for: error)
                }
            }
            if let calendarError { Text(calendarError).font(.caption).foregroundStyle(.redText) }
        }
        Picker("Plan-Kalender", selection: $settings.planCalendarID) {
            Text("Keiner").tag(String?.none)
            ForEach(writable) { Text($0.title).tag(Optional($0.id)) }
        }
    }

    private var deadlineSummary: String {
        let count = environment.settings.deadlineCalendarIDs?.count ?? 0
        return count == 0 ? String(localized: "Keine") : "\(count)"
    }
}

/// The page "Arbeitszeit": working hours of every weekday.
struct WorkScheduleSettingsView: View {
    @Environment(AppEnvironment.self) private var environment

    /// Calendar weekday numbers (1 = Sunday) with their names, in the order of the app calendar (Monday first).
    private static var weekdays: [(Int, String)] {
        let calendar = Calendar.tagwerk
        let names = DateText.fullWeekdaySymbols(calendar: calendar)
        return names.enumerated().map { index, name in ((calendar.firstWeekday - 1 + index) % 7 + 1, name) }
    }

    var body: some View {
        Form {
            ForEach(Self.weekdays, id: \.0) { weekday, name in
                WeekdayHoursRow(name: name, hours: hoursBinding(weekday))
            }
        }
        .navigationTitle("Arbeitszeit")
    }

    private func hoursBinding(_ weekday: Int) -> Binding<WorkHours?> {
        Binding(
            get: { environment.settings.weekSchedule.hoursByWeekday[weekday] },
            set: { value in
                var schedule = environment.settings.weekSchedule
                schedule.hoursByWeekday[weekday] = value
                environment.settings.weekSchedule = schedule
                Task { await environment.planning.reload() }
            }
        )
    }
}

/// One weekday: working or free, with start and end.
private struct WeekdayHoursRow: View {
    let name: String
    @Binding var hours: WorkHours?

    var body: some View {
        VStack(alignment: .leading) {
            Toggle(name, isOn: Binding(
                get: { hours != nil },
                set: { hours = $0 ? WorkHours(startMinutes: 540, endMinutes: 1080) : nil }
            ))
            if let current = hours {
                HStack {
                    DatePicker("Beginn", selection: time(current.startMinutes) { hours?.startMinutes = $0 }, displayedComponents: .hourAndMinute)
                    Image(systemName: "arrow.forward").font(.footnote.weight(.medium))
                        .foregroundStyle(.secondaryText).accessibilityHidden(true)
                    DatePicker("Ende", selection: time(current.endMinutes) { hours?.endMinutes = $0 }, displayedComponents: .hourAndMinute)
                }
                .labelsHidden()
            }
        }
    }

    private func time(_ minutes: Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        let calendar = Calendar.tagwerk
        return Binding(
            get: { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now },
            set: { date in
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                set((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            }
        )
    }
}
