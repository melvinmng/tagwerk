import SwiftUI
import TagwerkCore

/// The row "Board" on the page of a project (entry E-a): the distribution of the items on the columns as text and as a bar. It opens
/// the board as a page of its own.
struct ProjectBoardEntryRow: View {
    let reference: ProjectProgressReference
    let load: ProjectFactsLoad

    var body: some View {
        let columns = ProjectBoardRules.columns(facts: load.facts, layout: load.layout)
        let subtitle = ProjectBoardTexts.entrySubtitle(columns: columns, fieldName: ProjectBoardTexts.fieldName(of: load.layout))
        NavigationLink(value: TasksDestination.projectBoard(reference)) {
            VStack(alignment: .leading, spacing: 6) {
                Text(ProjectBoardTexts.title).font(.body.weight(.semibold))
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondaryText) }
                ProjectBoardDistributionBar(columns: columns, fieldName: ProjectBoardTexts.fieldName(of: load.layout))
            }
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ProjectBoardTexts.title)
        .accessibilityValue(subtitle)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AccessibilityID.ProjectBoard.entryRow)
    }
}

/// The distribution of the cards on the columns, one segment per column with cards, as wide as its share. Only a picture: the text next
/// to it says the same, so VoiceOver skips it.
struct ProjectBoardDistributionBar: View {
    let columns: [ProjectBoardColumn]
    let fieldName: String?

    private static let gap: CGFloat = 2

    var body: some View {
        let shown = columns.filter { $0.count > 0 }
        let total = shown.reduce(0) { $0 + $1.count }
        GeometryReader { proxy in
            let available = proxy.size.width - Self.gap * CGFloat(max(shown.count - 1, 0))
            HStack(spacing: Self.gap) {
                ForEach(shown) { column in
                    Rectangle().fill(fill(column)).frame(width: max(2, available * CGFloat(column.count) / CGFloat(max(total, 1))))
                }
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    /// The colour of the option; the columns without one are grey, "Offen" takes the accent colour and "Erledigt" is dimmed.
    private func fill(_ column: ProjectBoardColumn) -> Color {
        if let color = column.color { return color.color }
        switch column.key {
        case .open: return .accentColor
        case .done: return Color(.systemGray3)
        case .noValue, .option, .unknown: return Color(.systemGray4)
        }
    }
}
