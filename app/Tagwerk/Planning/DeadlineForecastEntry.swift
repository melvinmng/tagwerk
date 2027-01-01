import SwiftUI
import TagwerkCore

/// The entry and its sheet share one observation, including the simulation and day-level warnings.
struct DeadlineForecastEntry: View {
    let scope: DeadlineForecastScope
    @State private var model = DeadlineForecastModel()
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "calendar.badge.clock").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fristenprognose").font(.headline)
                    switch model.state {
                    case .loading: Text("Wird geladen …")
                    case .noCalendar: Text("Kalenderzugriff fehlt").foregroundStyle(.orangeText)
                    case .failed: Text("Prognose nicht verfügbar").foregroundStyle(.orangeText)
                    case .loaded(let report): ForecastSummary(report: report)
                    }
                }
                .font(.subheadline)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondaryText).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.Forecast.entry)
        .background {
            if !presented { ForecastRefresh(scope: scope, model: model) }
        }
        .sheet(isPresented: $presented, onDismiss: { model.simulate = false }) {
            DeadlineForecastSheet(model: model)
                .background { ForecastRefresh(scope: scope, model: model) }
                .modifier(UITestAppearance())
        }
    }
}

/// Keep refreshes on the visible surface even when the presenting list disappears behind the sheet.
private struct ForecastRefresh: View {
    let scope: DeadlineForecastScope
    let model: DeadlineForecastModel
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase

    private struct Request: Equatable {
        let scope: DeadlineForecastScope
        let minute: Int
        let reload: Int
        let refresh: Int
        let simulate: Bool
        let defaultMinutes: Int
        let history: Bool
        let phase: ScenePhase
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let request = Request(scope: scope, minute: Int(context.date.timeIntervalSinceReferenceDate / 60),
                                  reload: environment.planning.pendingClearToken,
                                  refresh: model.refresh, simulate: model.simulate, defaultMinutes: environment.settings.defaultTaskMinutes,
                                  history: environment.settings.effortHistoryInPlanning, phase: phase)
            Color.clear.task(id: request) {
                guard phase == .active else { return }
                await model.load(scope: scope, service: environment.deadlineCapacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ForecastSummary: View {
    let report: DeadlineForecastReport
    @Environment(\.locale) private var locale

    var body: some View {
        let until = DateText.numericDate(report.last, calendar: report.calendar, locale: locale)
        if let focus = report.peak.flatMap({ $0.shortage > 0 ? $0 : nil }) ?? report.limits.last {
            let when = ForecastText.date(focus.id, calendar: report.calendar, locale: locale)
            let balance = focus.balance
            let effort = ForecastText.span(balance.nominalOpenMinutes, balance.correctedOpenMinutes)
            if focus.shortage > 0 {
                Text("Bis \(when) fehlen bis zu \(CapacityText.duration(focus.shortage)).")
                    .foregroundStyle(.orangeText)
            } else {
                Text("Bis \(when)").foregroundStyle(.secondaryText)
            }
            Text("\(effort) offen · \(CapacityText.duration(balance.freeMinutes)) frei")
        } else {
            Text("Keine Frist bis \(until).")
        }
        if !report.tightDays.isEmpty {
            Text("Engpasstage · \(report.tightDays.count)").foregroundStyle(.orangeText)
        }
        if report.missingCount > 0 {
            Text("Fehlende Schätzungen · \(report.missingCount)").foregroundStyle(.orangeText)
        }
        if report.simulation != nil {
            Text("Simulation mit Standarddauer").foregroundStyle(.secondaryText)
        }
        if case .project(_, _, true) = report.scope {
            Text("Projektdaten sind unvollständig oder veraltet.").foregroundStyle(.orangeText)
        }
    }
}

enum ForecastText {
    static func date(_ due: DueDate, calendar: Calendar, locale: Locale) -> String {
        let date = DateText.numericDate(PlanDay(due), calendar: calendar, locale: locale)
        guard due.hasTime else { return date }
        return date + " · " + DateText.time(due.startDate(in: calendar), calendar: calendar, locale: locale)
    }

    static func span(_ a: Int, _ b: Int) -> String {
        if a == b { return CapacityText.duration(a) }
        return CapacityText.duration(min(a, b)) + " – " + CapacityText.duration(max(a, b))
    }
}

private struct DeadlineForecastSheet: View {
    @Bindable var model: DeadlineForecastModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        NavigationStack {
            List {
                switch model.state {
                case .loading: ProgressView("Wird geladen …")
                case .loaded(let report): content(report)
                case .noCalendar:
                    Text("Ohne Kalenderzugriff fehlen Termine und Zeitblöcke.")
                    retry
                case .failed:
                    Text("Prognose nicht verfügbar")
                    retry
                }
            }
            .navigationTitle("Fristenprognose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { dismiss() } }
            }
        }
    }

    private var retry: some View {
        Button("Erneut versuchen") { model.refresh += 1 }
    }

    @ViewBuilder private func content(_ report: DeadlineForecastReport) -> some View {
        @Bindable var settings = environment.settings
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if case .project(let reference, _, _) = report.scope {
                    Text(reference.title).font(.headline)
                    Text("Alle offenen Projektaufgaben mit Frist im Vergleich zu deiner freien Zeit.")
                        .font(.subheadline).foregroundStyle(.secondaryText)
                }
                ForecastSummary(report: report)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.Forecast.summary)
            NavigationLink {
                ForecastDays(model: model)
            } label: {
                Label("Engpässe und Tageskapazität", systemImage: "calendar")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier(AccessibilityID.Forecast.days)
            if !report.candidates.isEmpty {
                NavigationLink {
                    ForecastTasks(model: model)
                } label: {
                    Label("Aufgaben vorziehen", systemImage: "arrow.uturn.backward")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier(AccessibilityID.Forecast.advance)
            }
        }
        Section {
            if report.missingCount > 0 {
                let duration = CapacityText.duration(settings.defaultTaskMinutes)
                WrappingToggle("Fehlende Schätzungen mit \(duration) simulieren", isOn: $model.simulate)
                    .accessibilityIdentifier(AccessibilityID.Forecast.simulation)
            }
            WrappingToggle("Erfahrungswerte in der Planung nutzen", isOn: $settings.effortHistoryInPlanning)
                .accessibilityIdentifier(AccessibilityID.Forecast.history)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Jede Frist zählt den offenen Aufwand bis dahin. Freie Zeit berücksichtigt Termine, Puffer, Fahrzeiten, Pausen, Zeitblöcke und Wiederholungen. Einzelne Zeitfenster können zu kurz sein.")
                if report.usesHistory {
                    Text("Die Spanne vergleicht Schätzung und Erfahrungswert. Ohne passende Messungen bleibt die Schätzung gleich. Der Schalter gilt für die gesamte Planung.")
                }
                if report.missingCount > 0 {
                    Text("Ohne Simulation bleiben Aufgaben ohne Schätzung aus der Summe. Die Simulation ändert keine Aufgaben.")
                }
            }
            .foregroundStyle(.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(report.limits) { limit in
            ForecastLimitSection(limit: limit, report: report)
        }
    }
}

private struct ForecastLimitSection: View {
    let limit: DeadlineForecastReport.Limit
    let report: DeadlineForecastReport
    @Environment(\.locale) private var locale

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 5) {
                Text(ForecastText.date(limit.id, calendar: report.calendar, locale: locale))
                    .font(.headline).accessibilityAddTraits(.isHeader)
                if limit.risk.isOverdue { Text("Überfällig").foregroundStyle(.orangeText) }
                let balance = limit.balance
                Text("Freie Zeit · \(CapacityText.duration(balance.freeMinutes))")
                Text("Geschätzter Rest · \(CapacityText.duration(balance.nominalOpenMinutes))")
                if report.usesHistory {
                    let span = ForecastText.span(balance.nominalOpenMinutes, balance.correctedOpenMinutes)
                    Text("Mit Erfahrungswerten · \(CapacityText.duration(balance.correctedOpenMinutes))")
                    if balance.nominalOpenMinutes != balance.correctedOpenMinutes {
                        Text("Aufwandsspanne · \(span)").font(.subheadline).foregroundStyle(.secondaryText)
                    }
                }
                if limit.shortage > 0 {
                    Text("Fehlende Zeit · \(ForecastText.span(balance.nominalShortfallMinutes, balance.correctedShortfallMinutes))")
                        .fontWeight(.semibold).foregroundStyle(.orangeText)
                }
                if limit.risk.missingEstimateCount > 0 {
                    Text("Fehlende Schätzungen · \(limit.risk.missingEstimateCount)").foregroundStyle(.orangeText)
                    if report.simulation != nil {
                        Text("Ohne Standarddauer · \(CapacityText.duration(limit.risk.known.nominalOpenMinutes))")
                            .font(.subheadline).foregroundStyle(.secondaryText)
                    }
                }
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.Forecast.limit)
            ForEach(limit.tasks) { task in
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                    if task.isEpic { Text("Epic").font(.subheadline).foregroundStyle(.secondaryText) }
                    if task.priority == .p1 { Text(verbatim: "P1").font(.subheadline.weight(.bold)) }
                    if (task.estimateMinutes ?? 0) <= 0 {
                        Text("Aufwand fehlt").font(.subheadline).foregroundStyle(.orangeText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            ForEach(limit.occurrences) { item in
                Label(item.title, systemImage: "repeat")
            }
            ForEach(limit.laterMilestones) { item in
                Label((item.isEpic ? "Epic" : "P1") + " · " + item.title, systemImage: "flag")
            }
            ForEach(limit.epics.indices, id: \.self) { index in
                Label("Epic · \(limit.epics[index].title)", systemImage: "flag")
            }
            ForEach(limit.events) { event in
                Label("Kalenderfrist · \(event.title)", systemImage: "calendar")
            }
            ForEach(limit.placements, id: \.subContainerID) { placement in
                Label("Projektfrist · \(placement.subContainerName)", systemImage: "folder")
            }
        }
    }
}
