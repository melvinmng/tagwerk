import RemindersKit
import SwiftUI
import TagwerkCore

/// "Planen" settings: working hours per weekday, plan calendar, deadline calendars, default duration.
struct PlanningSettingsSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var calendarError: String?

    var body: some View {
        @Bindable var settings = environment.settings
        Section {
            NavigationLink("Arbeitszeit je Wochentag", value: SettingsDestination.workSchedule)
            WrappingToggle("Fristenprognose", isOn: $settings.deadlineForecastEnabled)
                .accessibilityHint("Zeigt freie Zeit und offenen Aufwand in Woche, Monat und Projektfortschritt.")
                .accessibilityIdentifier(AccessibilityID.Forecast.setting)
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
        let writable = environment.deviceSources.calendars.filter(\.isWritable)
        if environment.deviceSources.calendarAccess != .fullAccess {
            Text("Für Zeitblöcke braucht Tagwerk vollen Kalenderzugriff.").foregroundStyle(.secondaryText)
        } else {
            calendarPicker(writable: writable)
        }
    }

    @ViewBuilder private func calendarPicker(writable: [ListInfo]) -> some View {
        @Bindable var settings = environment.settings
        if environment.gateway.planCalendar(id: settings.planCalendarID) == nil {
            Button("Plan-Kalender „Tagwerk“ anlegen") {
                do {
                    settings.planCalendarID = try environment.gateway.createPlanCalendar(named: "Tagwerk").id
                    Task { await environment.refreshDeviceSources(forceReload: true) }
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
    @Environment(\.locale) private var locale
    @State private var pendingCopy: WeekSchedule.HoursCopy?

    /// Calendar weekday numbers (1 = Sunday) with their names, in the order of the app calendar (Monday first).
    private var weekdays: [(Int, String)] {
        let calendar = Calendar.tagwerk
        let names = DateText.fullWeekdaySymbols(calendar: calendar, locale: locale)
        return names.enumerated().map { index, name in ((calendar.firstWeekday - 1 + index) % 7 + 1, name) }
    }

    var body: some View {
        let schedule = environment.settings.weekSchedule
        Form {
            ForEach(weekdays, id: \.0) { weekday, name in
                let copy = schedule.hoursCopy(from: weekday)
                WeekdayHoursRow(name: name, hours: hoursBinding(weekday), canCopy: copy != nil) {
                    pendingCopy = copy
                }
            }
        }
        .navigationTitle("Arbeitszeit")
        .alert("Arbeitszeit kopieren?", isPresented: Binding(
            get: { pendingCopy != nil },
            set: { if !$0 { pendingCopy = nil } }
        ), presenting: pendingCopy) { copy in
            Button("Kopieren") { applyCopy(copy) }
            Button("Abbrechen", role: .cancel) {}
        } message: { copy in
            let source = weekdays.first { $0.0 == copy.sourceWeekday }?.1 ?? ""
            let targets = weekdays.filter { copy.destinationWeekdays.contains($0.0) }.map(\.1)
                .formatted(.list(type: .and).locale(locale))
            let start = DateText.time(minutes: copy.hours.startMinutes, calendar: .tagwerk, locale: locale)
            let end = DateText.time(minutes: copy.hours.endMinutes, calendar: .tagwerk, locale: locale)
            Text("Die Arbeitszeit von \(source) beginnt um \(start) und endet um \(end). Sie ersetzt die Zeiten für \(targets).")
        }
    }

    private func hoursBinding(_ weekday: Int) -> Binding<WorkHours?> {
        Binding(
            get: { environment.settings.weekSchedule.hoursByWeekday[weekday] },
            set: { value in
                var schedule = environment.settings.weekSchedule
                schedule.hoursByWeekday[weekday] = value
                save(schedule)
            }
        )
    }

    private func applyCopy(_ copy: WeekSchedule.HoursCopy) {
        var schedule = environment.settings.weekSchedule
        guard schedule.applyHoursCopy(copy) else { return }
        save(schedule)
    }

    private func save(_ schedule: WeekSchedule) {
        environment.settings.weekSchedule = schedule
        Task { await environment.planning.reload() }
    }
}

/// One weekday: working or free, with start and end.
private struct WeekdayHoursRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let name: String
    @Binding var hours: WorkHours?
    let canCopy: Bool
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading) {
            Toggle(isOn: Binding(
                get: { hours != nil },
                set: { hours = $0 ? WorkHours(startMinutes: 540, endMinutes: 1080) : nil }
            )) {
                Text(verbatim: name).fixedSize(horizontal: false, vertical: true)
            }
            if let current = hours {
                let start = DatePicker("Beginn", selection: time(current.startMinutes) { hours?.startMinutes = $0 },
                                       displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .accessibilityLabel("Beginn")
                let end = DatePicker("Ende", selection: time(current.endMinutes) { hours?.endMinutes = $0 },
                                     displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .accessibilityLabel("Ende")
                if typeSize >= .xxLarge {
                    VStack(alignment: .leading) {
                        Text("Beginn").accessibilityHidden(true)
                        start
                        Text("Ende").accessibilityHidden(true)
                        end
                    }
                } else {
                    HStack {
                        start
                        Image(systemName: "arrow.forward").font(.footnote.weight(.medium))
                            .foregroundStyle(.secondaryText).accessibilityHidden(true)
                        end
                    }
                }
                Button(action: onCopy) {
                    Text("Arbeitszeit von \(name) kopieren")
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!canCopy)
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
