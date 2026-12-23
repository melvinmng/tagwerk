import Charts
import SwiftUI

extension View {
    func readableValueAxis() -> some View {
        chartYAxis {
            AxisMarks { _ in
                AxisGridLine()
                AxisValueLabel().foregroundStyle(Color.secondaryText)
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
        case bar(Color), line, band, diamond, dashedLine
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
        case .line:
            Capsule().fill(Color.accentColor).frame(height: 2)
        case .band:
            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.16))
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(Color.accentColor.opacity(0.6)) }
        case .diamond:
            Image(systemName: "diamond.fill").resizable().scaledToFit().foregroundStyle(.orangeText)
        case .dashedLine:
            HStack(spacing: 2) {
                ForEach(0..<3) { _ in Rectangle().fill(Color.secondaryText) }
            }
            .frame(height: 2)
        }
    }
}
