import SwiftUI

/// The resting count describes projects, while the other two figures cover tasks over a period.
struct ProjectFigures: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let completed: Int
    let created: Int
    var resting: Int? = nil

    private var values: [(number: Int, title: LocalizedStringResource)] {
        if let resting {
            [(completed, "Erledigt (7 Tage)"), (created, "Neu (7 Tage)"), (resting, "Ruhend")]
        } else {
            [(completed, "Erledigt"), (created, "Neu")]
        }
    }

    var body: some View {
        let figures = values
        let stacked = typeSize >= .xxLarge
        let group = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        let pair = stacked
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        group {
            ForEach(figures.indices, id: \.self) { index in
                pair {
                    WrappingTextLabel(text: figures[index].number.formatted(), style: .title2, compact: true,
                                      digitWeight: .semibold)
                        .fixedSize(horizontal: true, vertical: true)
                    WrappingTextLabel(text: String(localized: figures[index].title), style: .caption1,
                                      color: UIColor(Color.secondaryText))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Keep a project source or trend aligned with its icon when the text needs more than one line.
struct ProjectIndicator: View {
    let title: String
    let symbol: String
    var style: UIFont.TextStyle = .subheadline
    var color: Color = .secondaryText
    var bold = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(style == .caption1 ? .caption : .subheadline)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 24)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            WrappingTextLabel(text: title, style: style, color: UIColor(color), bold: bold)
        }
    }
}

struct ProjectReloadButton: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var compact = false
    let reload: () -> Void

    var body: some View {
        Button(action: reload) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                if !compact || !typeSize.isAccessibilitySize {
                    Text("Erneut laden").fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Erneut laden")
        .accessibilityIdentifier(AccessibilityID.ProjectProgress.retry)
    }
}
