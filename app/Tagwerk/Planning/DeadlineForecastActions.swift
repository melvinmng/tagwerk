import SwiftUI
import TagwerkCore

struct ForecastDays: View {
    let model: DeadlineForecastModel
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @State private var hoursDay: PlanDay?
    @State private var probe: EventProbeLaunch?

    var body: some View {
        List {
            if case .loaded(let report) = model.state {
                if !report.tightDays.isEmpty {
                    Section {
                        ForEach(report.tightDays) { day in row(day, report: report).groupedListRow() }
                    } header: {
                        Text("Engpasstage").foregroundStyle(.secondaryText)
                    }
                }
                Section {
                    ForEach(report.days.filter { !$0.isTight }) { day in row(day, report: report).groupedListRow() }
                } header: {
                    Text("Weitere Tage").foregroundStyle(.secondaryText)
                }
            } else {
                Text("Prognose nicht verfügbar")
            }
        }
        .navigationTitle("Tageskapazität")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $hoursDay) { day in
            DayOverrideSheet(day: day, model: environment.planning) { value in
                environment.planning.setDayOverride(value, on: day)
                Task { await environment.planning.reload() }
            }
            .modifier(UITestAppearance())
        }
        .eventProbeSheet(planning: environment.planning, launch: $probe) { _ in model.refresh += 1 }
    }

    private func row(_ day: DeadlineForecastReport.Day, report: DeadlineForecastReport) -> some View {
        let date = DateText.numericDate(day.id, calendar: report.calendar, locale: locale)
        return VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                Text(date).font(.headline)
                Text("\(CapacityText.duration(day.capacity.freeMinutes)) frei")
                if day.capacity.recurringMinutes > 0 {
                    Text("Wiederholungen · \(CapacityText.duration(day.capacity.recurringMinutes))")
                }
                if day.assignedMinutes > 0 {
                    Text("Zugeordnet · \(CapacityText.duration(day.assignedMinutes)) offen")
                }
                if day.missingCount > 0 {
                    Text("Fehlende Schätzungen · \(day.missingCount)").foregroundStyle(.orangeText)
                }
                if day.deadlineShortage > 0 {
                    Text("Bis zur Frist fehlen bis zu \(CapacityText.duration(day.deadlineShortage)).").foregroundStyle(.orangeText)
                }
                if day.capacity.recurringOverflowMinutes > 0 {
                    Text("Wiederholungen · \(CapacityText.duration(day.capacity.recurringOverflowMinutes)) zu viel")
                        .foregroundStyle(.orangeText)
                }
                if day.assignedOverflow > 0 {
                    Text("Tageszuordnung · \(CapacityText.duration(day.assignedOverflow)) zu viel")
                        .foregroundStyle(.orangeText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Button { probe = EventProbeLaunch(draft: environment.planning.newEventDraft(on: day.id)) } label: {
                Label("Termin testen", systemImage: "scope")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            .accessibilityValue(Text(date))
            .accessibilityIdentifier(AccessibilityID.Forecast.probe)
            Button { hoursDay = day.id } label: {
                Label("Arbeitstag anpassen", systemImage: "clock")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            .accessibilityValue(Text(date))
            .accessibilityIdentifier(AccessibilityID.Forecast.hours)
        }
        .buttonStyle(.borderless)
        .multilineTextAlignment(.leading)
    }
}

struct ForecastTasks: View {
    let model: DeadlineForecastModel
    @Environment(\.locale) private var locale
    @State private var editing: TaskItem?
    @State private var selection: DeadlineForecastReport.Candidate?

    var body: some View {
        List {
            if case .loaded(let report) = model.state {
                if report.candidates.isEmpty { Text("Keine Aufgabe lässt sich weiter vorziehen.") }
                ForEach(report.candidates) { candidate in
                    Button {
                        if candidate.hasBlocks { editing = candidate.task } else { selection = candidate }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(candidate.task.title).font(.headline)
                            if let date = candidate.due {
                                let due = ForecastText.date(date, calendar: report.calendar, locale: locale)
                                Text("Fällig am \(due)").foregroundStyle(.secondaryText)
                            }
                            if let day = candidate.assignment {
                                Text("Geplant am \(DateText.numericDate(day, calendar: report.calendar, locale: locale))")
                                    .foregroundStyle(.secondaryText)
                            }
                            if candidate.hasBlocks {
                                Label("Zeitblöcke bearbeiten", systemImage: "calendar.badge.clock")
                            } else {
                                Label("Früheren Tag wählen", systemImage: "calendar")
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    }
                    .accessibilityIdentifier(AccessibilityID.Forecast.task)
                }
            } else {
                Text("Prognose nicht verfügbar")
            }
        }
        .navigationTitle("Aufgaben vorziehen")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing, onDismiss: { model.refresh += 1 }) { item in
            AppTaskEditorSheet(item: item, respectsOffline: true).modifier(UITestAppearance())
        }
        .sheet(item: $selection) { candidate in
            if case .loaded(let report) = model.state {
                EarlierForecastDay(candidate: candidate, report: report, model: model).modifier(UITestAppearance())
            }
        }
    }
}

private struct EarlierForecastDay: View {
    let candidate: DeadlineForecastReport.Candidate
    let report: DeadlineForecastReport
    let model: DeadlineForecastModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(candidate.task.title).font(.headline)
                    Text("Nur der Planungstag ändert sich. Die Fälligkeit bleibt erhalten. Die Zuordnung reserviert keine Uhrzeit.")
                        .foregroundStyle(.secondaryText)
                }
                ForEach(report.days.filter { candidate.permits($0.id) }) { day in
                    let date = DateText.numericDate(day.id, calendar: report.calendar, locale: locale)
                    Button {
                        guard !saving else { return }
                        saving = true
                        Task { await save(day.id, date: date) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(date)
                            Text("\(CapacityText.duration(day.capacity.freeMinutes)) frei").foregroundStyle(.secondaryText)
                            if day.assignedMinutes > 0 {
                                Text("Zugeordnet · \(CapacityText.duration(day.assignedMinutes)) offen").foregroundStyle(.secondaryText)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                    }
                    .disabled(saving)
                    .accessibilityIdentifier(AccessibilityID.Forecast.earlierDay)
                }
            }
            .navigationTitle("Früheren Tag wählen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() }.disabled(saving) }
            }
            .alert("Hinweis", isPresented: $failed) {
                Button("OK") { dismiss() }
            } message: {
                Text("Die Aufgabe konnte nicht vorgezogen werden. Prüfe die Aufgabe und ihre Zeitblöcke.")
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func save(_ day: PlanDay, date: String) async {
        defer { saving = false; model.refresh += 1 }
        do {
            try await environment.deadlineCapacity.advance(candidate, to: day, in: report.scope)
            dismiss()
            AccessibilityNotification.Announcement(String(localized: "„\(candidate.task.title)“ für \(date) eingeplant.")).post()
        } catch {
            failed = true
        }
    }
}
