import Charts
import SwiftUI
import TagwerkCore

/// The weight chart (decision KG3a): a point for every measurement, the 7-day mean as a line and the target weight as a dashed line
/// that steps where the goal plan changes. VoiceOver reads the summary, not the single marks.
struct WeightChart: View {
    let measurements: [WeightMeasurement]
    let meanLine: [(day: PlanDay, kilograms: Double)]
    let targets: [TargetSegment]
    let calendar: Calendar
    let summary: String
    @Environment(\.dynamicTypeSize) private var typeSize

    private func date(_ day: PlanDay) -> Date { day.startDate(in: calendar) }

    var body: some View {
        Chart {
            ForEach(measurements) { measurement in
                PointMark(x: .value("Zeit", measurement.date), y: .value("Gewicht", measurement.kilograms))
                    .symbolSize(28)
                    .foregroundStyle(Color.secondaryText)
            }
            ForEach(Array(meanLine.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Zeit", date(point.day).addingTimeInterval(12 * 3600)), y: .value("7-Tage-Mittel", point.kilograms),
                         series: .value("Linie", "mean"))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
            }
            ForEach(Array(targets.enumerated()), id: \.offset) { index, segment in
                RuleMark(xStart: .value("Von", date(segment.first)), xEnd: .value("Bis", date(segment.last.adding(days: 1, calendar: calendar))),
                         y: .value("Ziel", segment.kilograms))
                    .foregroundStyle(Color.green)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .measurementAxis(dates: chartDates, calendar: calendar)
        .readableValueAxis()
        .environment(\.calendar, calendar)
        .chartWithLegend(plotHeight: typeSize.isAccessibilitySize ? 230 : 190) {
            if !measurements.isEmpty { ChartLegendEntry(String(localized: "Messungen"), mark: .point) }
            if meanLine.count > 1 { ChartLegendEntry(String(localized: "7-Tage-Mittel"), mark: .line) }
            if !targets.isEmpty { ChartLegendEntry(String(localized: "Zielgewicht"), mark: .target) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gewicht")
        .accessibilityValue(summary)
        .accessibilityIdentifier(AccessibilityID.Trend.weightChart)
    }

    private var chartDates: [Date] {
        let boundaries = targets.flatMap { [date($0.first), date($0.last.adding(days: 1, calendar: calendar))] }
        return measurements.map(\.date) + meanLine.map { date($0.day) } + boundaries
    }
}

/// The body fat as its own small chart under the weight chart: a different scale, so a second line in the same chart would flatten
/// both. Only drawn with the switch on and at least one value.
struct BodyFatChart: View {
    let measurements: [WeightMeasurement]
    let calendar: Calendar

    var body: some View {
        let points = measurements.compactMap { measurement in measurement.bodyFatPercent.map { (measurement.date, $0) } }
        let lastValue = points.last.map { WeightFormat.bodyFat($0.1) } ?? ""
        let date = points.last.map { DateText.numericDate(PlanDay(date: $0.0, calendar: calendar), calendar: calendar) }
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveValueRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Körperfett").font(.headline)
                    if let date { Text(date).font(.caption).foregroundStyle(.secondaryText) }
                }
            } value: {
                Text(lastValue).font(.headline).monospacedDigit()
            }
            if points.count > 1 {
                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Zeit", point.0), y: .value("Körperfett", point.1))
                            .foregroundStyle(Color.orangeText)
                        PointMark(x: .value("Zeit", point.0), y: .value("Körperfett", point.1))
                            .symbolSize(24)
                            .foregroundStyle(Color.orangeText)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .measurementAxis(dates: points.map { $0.0 }, calendar: calendar)
                .readableValueAxis()
                .environment(\.calendar, calendar)
                .frame(height: 145)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Körperfett")
        .accessibilityValue([lastValue, date].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier(AccessibilityID.Trend.bodyFatChart)
    }
}
