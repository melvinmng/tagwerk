import Charts
import SwiftUI
import TagwerkFinance

struct FinanceForecastChart: View {
    let snapshot: FinanceForecastSnapshot
    let calendar: Calendar
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let points = Array(snapshot.forecast.months.enumerated())
        let buffer = snapshot.input.buffer.cents
        Chart {
            ForEach(points, id: \.offset) { index, point in
                AreaMark(x: .value("Monat", index), yStart: .value("Untergrenze", point.lower.cents),
                         yEnd: .value("Obergrenze", point.upper.cents))
                    .foregroundStyle(Color.accentColor.opacity(0.16))
                LineMark(x: .value("Monat", index), y: .value("Prognose", point.middle.cents))
                    .foregroundStyle(Color.accentColor)
                if !point.plannedItemIDs.isEmpty {
                    PointMark(x: .value("Monat", index), y: .value("Prognose", point.middle.cents))
                        .symbol(.diamond).foregroundStyle(.orangeText)
                }
            }
            RuleMark(y: .value("Puffer", buffer))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(.secondaryText)
        }
        .chartXScale(range: .plotDimension(startPadding: 22, endPadding: 22))
        .chartXAxis {
            AxisMarks(values: typeSize >= .xxLarge ? [0, 5, 11] : [0, 4, 8, 11]) { value in
                AxisTick()
                if let index = value.as(Int.self), points.indices.contains(index) {
                    AxisValueLabel {
                        Text(verbatim: FinanceText.monthName(points[index].element.month, calendar: calendar, abbreviated: true))
                            .fixedSize()
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                if let cents = value.as(Int64.self) {
                    AxisValueLabel {
                        Text(verbatim: FinanceText.axisAmount(cents))
                            .fixedSize()
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
        }
        // The month table provides every value at the user's full text size.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(height: typeSize.isAccessibilitySize ? 260 : 220)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FinanceText.forecastSummary(snapshot, calendar: calendar))
        .accessibilityIdentifier("financeForecast.chart")
    }
}

struct FinanceForecastSparkline: View {
    let forecast: Forecast

    var body: some View {
        Chart(Array(forecast.months.enumerated()), id: \.offset) { index, point in
            LineMark(x: .value("Monat", index), y: .value("Prognose", point.middle.cents))
                .foregroundStyle(Color.accentColor)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 36)
        .accessibilityHidden(true)
    }
}
