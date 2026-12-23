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
        if typeSize >= .xxLarge {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(figures.indices, id: \.self) { index in
                    GridRow(alignment: .firstTextBaseline) {
                        Text(figures[index].number, format: .number)
                            .font(.headline.monospacedDigit())
                        WrappingTextLabel(text: String(localized: figures[index].title), style: .caption1,
                                          color: UIColor(Color.secondaryText))
                    }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                ForEach(figures.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(figures[index].number, format: .number)
                            .font(.title2.weight(.semibold)).monospacedDigit()
                        Text(figures[index].title).font(.caption).foregroundStyle(.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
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
