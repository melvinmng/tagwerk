import Charts
import SwiftUI

extension View {
    func readableValueAxis() -> some View {
        chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(collisionResolution: .greedy(minimumSpacing: 4))
                    .foregroundStyle(Color.secondaryText)
            }
        }
        // Keep enough room for the plot. The legend and the values outside the plot
        // use the reader's full size and VoiceOver has the complete summary.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// The time and progress plots share the same weeks, even for an arbitrary date range.
    func projectWeekAxis(count: Int, size: DynamicTypeSize) -> some View {
        let labels = size.isAccessibilitySize ? 3 : (size >= .xxLarge ? 4 : 5)
        let step = max(1, (count + labels - 1) / labels)
        return chartXAxis {
            AxisMarks(values: .stride(by: .weekOfYear, count: step)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day().month(.defaultDigits), collisionResolution: .greedy(minimumSpacing: 6))
                    .foregroundStyle(Color.secondaryText)
            }
        }
    }

    /// A long selected period can still contain only a few days of measurements.
    /// Label the actual span, including the time for multiple readings on a single day.
    func measurementAxis(dates: [Date], calendar: Calendar) -> some View {
        let days = dates.min().flatMap { first in
            dates.max().flatMap { last in
                calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: last)).day
            }
        } ?? 0
        return chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                if days == 0 {
                    AxisValueLabel(format: .dateTime.hour().minute(), collisionResolution: .greedy(minimumSpacing: 6))
                        .foregroundStyle(Color.secondaryText)
                } else if days > 90 {
                    AxisValueLabel(format: .dateTime.month(.abbreviated), collisionResolution: .greedy(minimumSpacing: 6))
                        .foregroundStyle(Color.secondaryText)
                } else {
                    AxisValueLabel(format: .dateTime.day().month(.defaultDigits), collisionResolution: .greedy(minimumSpacing: 6))
                        .foregroundStyle(Color.secondaryText)
                }
            }
        }
    }

    /// The plot keeps its height when the legend needs more space at larger text sizes.
    func chartWithLegend<Legend: View>(plotHeight: CGFloat, @ViewBuilder legend: () -> Legend) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            self.chartLegend(.hidden).frame(height: plotHeight)
            WrappingRowLayout(spacing: 10) { legend() }
                .font(.caption)
        }
    }
}

struct ChartLegendEntry: View {
    enum Mark {
        case bar(Color), point, line, band, diamond, dashedLine, target
    }

    let title: String
    let mark: Mark
    let style: UIFont.TextStyle

    init(_ title: String, mark: Mark, style: UIFont.TextStyle = .caption1) {
        self.title = title
        self.mark = mark
        self.style = style
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            sample
                .frame(width: 16, height: 10)
                .accessibilityHidden(true)
            WrappingTextLabel(text: title, style: style, color: UIColor(Color.secondaryText), compact: true)
        }
    }

    @ViewBuilder private var sample: some View {
        switch mark {
        case .bar(let color):
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10)
        case .point:
            Circle().fill(Color.secondaryText).frame(width: 7, height: 7)
        case .line:
            Capsule().fill(Color.accentColor).frame(height: 2)
        case .band:
            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.16))
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(Color.accentColor.opacity(0.6)) }
        case .diamond:
            Image(systemName: "diamond.fill").resizable().scaledToFit().foregroundStyle(.orangeText)
        case .dashedLine: dash(.secondaryText)
        case .target: dash(.green)
        }
    }

    private func dash(_ color: Color) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<3) { _ in Rectangle().fill(color) }
        }
        .frame(height: 2)
    }
}
