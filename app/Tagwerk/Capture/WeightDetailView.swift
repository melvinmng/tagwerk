import SwiftUI
import TagwerkCore

/// The weight (decisions KG3a and KG4b): chart with points, 7-day mean and goal line, the figures below it and the list of the
/// measurements with their source. Own entries can be deleted from the edit sheet or the context menu.
struct WeightDetailView: View {
    @Bindable var model: TrendModel
    @State private var failure: WeightWriteFailure?
    @State private var sheet: WeightSheetTarget?
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct WeightSheetTarget: Identifiable {
        let weight: WeightValue?
        var id: String { weight.map { $0.id.uuidString } ?? "new" }
    }

    var body: some View {
        List {
            Section {
                AdaptiveSegments(title: "Zeitraum",
                                 selection: Binding(get: { model.weightPeriod }, set: { model.selectWeightPeriod($0) }),
                                 options: WeightPeriod.allCases) {
                    switch $0 {
                    case .week: Text("Woche")
                    case .month: Text("Monat")
                    case .threeMonths: Text("3 Monate")
                    case .year: Text("Jahr")
                    }
                }
                .listRowSeparator(.hidden, edges: .bottom)
                headline
                if hasChartData {
                    WeightChart(measurements: model.visibleMeasurements, meanLine: model.meanLine, targets: model.targetSegments,
                                calendar: model.calendar, summary: model.weightSummary)
                }
            } footer: {
                if model.meanLine.count > 1 {
                    WrappingTextLabel.footnote("Das Gewicht schwankt von Tag zu Tag. Der Mittelwert zeigt den Verlauf.")
                }
            }
            if model.showsBodyFat {
                Section {
                    BodyFatChart(measurements: model.visibleMeasurements, calendar: model.calendar)
                }
            }
            if model.plan.targetWeightKg != nil || model.summary.sinceStart != nil || model.summary.trendPerWeek != nil {
                figures
            }
            if model.offersBodyAccess {
                Section {
                    Button("Gewicht aus Health lesen") { Task { await model.capture.allowBodyAccess(); await model.reload() } }
                } footer: {
                    Text("Tagwerk liest dann Messungen anderer Apps, zum Beispiel einer Waage. iOS teilt Tagwerk nicht mit, ob du das Lesen erlaubt hast; ohne Erlaubnis sieht es so aus, als gäbe es keine fremden Messungen.")
                        .foregroundStyle(.secondaryText)
                }
            }
            if model.summary.latest != nil {
                measurementSection
            }
        }
        .opaqueNavigationBar()
        .navigationTitle("Gewicht")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { sheet = WeightSheetTarget(weight: nil) } label: { Label("Gewicht erfassen", systemImage: "plus") }
            }
        }
        .alert(item: $failure) { $0.alert }
        .sheet(item: $sheet) { target in
            WeightSheet(model: model.capture, existing: target.weight) { Task { await model.reload() } }
        }
        // The capsule of an undone entry is drawn by the tab; the entries are read again once it is undone.
        .onChange(of: model.capture.undoneCount) { Task { await model.reload() } }
        .task { await model.reload() }
    }

    private var hasChartData: Bool {
        let count = model.visibleMeasurements.count
        return count > 1 || model.meanLine.count > 1 || model.targetSegments.count > 1
            || (count > 0 && !model.targetSegments.isEmpty)
    }

    @ViewBuilder
    private var headline: some View {
        if let mean = model.summary.mean {
            VStack(alignment: .leading, spacing: 2) {
                Text(WeightFormat.kilograms(mean)).font(.title2.weight(.semibold)).monospacedDigit()
                Text("7-Tage-Mittel · heute").font(.subheadline).foregroundStyle(.secondaryText)
            }
            .accessibilityElement(children: .combine)
        } else if let latest = model.summary.latest {
            VStack(alignment: .leading, spacing: 2) {
                Text(WeightFormat.kilograms(latest.kilograms)).font(.title2.weight(.semibold)).monospacedDigit()
                let date = DateText.numericDate(latest.day, calendar: model.calendar)
                WrappingTextLabel(text: String(localized: "Letzte Messung vom \(date)"), style: .subheadline,
                                  color: UIColor(Color.secondaryText))
                WrappingTextLabel.footnote("Für ein 7-Tage-Mittel fehlen Messungen: es braucht mindestens drei in sieben Tagen.")
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                WrappingTextLabel(text: String(localized: "Noch keine Messung."), style: .headline)
                Button {
                    sheet = WeightSheetTarget(weight: nil)
                } label: {
                    FormActionLabel("Gewicht erfassen", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("trend.firstWeight")
            }
            .padding(.vertical, 4)
        }
    }

    /// Target, change since the start, the trend of the last four weeks, the distance to the target and the projection.
    private var figures: some View {
        let summary = model.summary
        return Section {
            if let target = model.plan.targetWeightKg { figure("Ziel", WeightFormat.kilograms(target)) }
            if let change = summary.sinceStart { figure("Seit Start", WeightFormat.change(change)) }
            if let trend = summary.trendPerWeek { figure("Trend · 4 Wochen", WeightFormat.changePerWeek(trend)) }
            if let status = WeightFormat.targetStatus(remaining: summary.remainingToTarget) {
                WrappingTextLabel(text: status)
            }
            if let projection = summary.projection {
                Text(WeightFormat.projection(projection, calendar: model.calendar)).font(.subheadline)
                Text("Eine gerade Fortschreibung des Trends, keine Vorhersage. Der tatsächliche Verlauf flacht meist ab.")
                    .font(.footnote).foregroundStyle(.secondaryText)
            }
            if let pace = model.paceLimit {
                Label {
                    Text(WeightFormat.paceHint(trend: pace.trend, limit: pace.limit))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline)
            }
        } header: {
            Text("Kennzahlen").foregroundStyle(.secondaryText)
        } footer: {
            Text("„Seit Start“ vergleicht das heutige Mittel mit dem ersten Mittel, das es gibt. Tagwerk gibt keine medizinische Beratung.")
                .foregroundStyle(.secondaryText)
        }
    }

    private func figure(_ title: LocalizedStringResource, _ value: String) -> some View {
        AdaptiveValueRow {
            WrappingTextLabel(text: String(localized: title))
        } value: {
            Text(value).font(.body.weight(.medium)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var measurementSection: some View {
        Section {
            if model.measurementList.isEmpty {
                Text("Keine Messungen in diesem Zeitraum.").foregroundStyle(.secondaryText)
            }
            ForEach(model.measurementList) { measurement in
                if measurement.isOwn {
                    let original = WeightValue(id: measurement.id, date: measurement.date, kilograms: measurement.kilograms,
                                               bodyFatPercent: measurement.bodyFatPercent)
                    Button {
                        sheet = WeightSheetTarget(weight: original)
                    } label: { row(measurement) }
                        .tint(.primary)
                        .contextMenu {
                            Button(role: .destructive) {
                                Task {
                                    let result = await model.capture.deleteWeight(original)
                                    if result != .saved { failure = result == .conflict ? .conflict : .deletion }
                                    await model.reload()
                                }
                            } label: { Label("Löschen", systemImage: "trash") }
                        }
                } else {
                    row(measurement)
                }
            }
        } header: {
            Text("Messungen").foregroundStyle(.secondaryText)
        } footer: {
            if model.measurementList.contains(where: { !$0.isOwn }) {
                Text("Messungen anderer Apps änderst oder löschst du in der App, die sie geschrieben hat.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    /// "18. Nov. 2026, 07:05" in the time zone of the app's calendar.
    private var measurementStyle: Date.FormatStyle {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = model.calendar.timeZone
        return style
    }

    private func row(_ measurement: WeightMeasurement) -> some View {
        AdaptiveValueRow {
            VStack(alignment: .leading, spacing: 2) {
                WrappingTextLabel(text: measurement.date.formatted(measurementStyle), style: .subheadline)
                WrappingTextLabel(text: measurement.sourceName ?? String(localized: "Tagwerk"), style: .caption1,
                                  color: UIColor(Color.secondaryText))
                if model.markedWeightIDs.contains(measurement.id) {
                    WrappingTextLabel(text: String(localized: "Zählt für den Trend"), style: .caption1, bold: true)
                }
            }
        } value: {
            VStack(alignment: typeSize >= .xxLarge ? .leading : .trailing, spacing: 2) {
                Text(WeightFormat.kilograms(measurement.kilograms)).font(.headline).monospacedDigit()
                if model.settings.bodyFatEnabled, let fat = measurement.bodyFatPercent {
                    Text(WeightFormat.bodyFat(fat)).font(.caption).foregroundStyle(.secondaryText).monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
