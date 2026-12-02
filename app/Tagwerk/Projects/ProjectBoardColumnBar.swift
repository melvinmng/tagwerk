import SwiftUI
import TagwerkCore

/// The bar of the columns of the board (variant C of the mockups): every column with its option colour, name and number of cards, in
/// a row that scrolls sideways. At accessibility text sizes it is a picker named "Spalte" instead.
struct ProjectBoardColumnBar: View {
    let columns: [ProjectBoardColumn]
    let fieldName: String?
    @Binding var selection: ProjectBoardColumn.Key

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            picker
        } else {
            bar
        }
    }

    // MARK: Picker (accessibility sizes)

    private var picker: some View {
        Picker(ProjectBoardTexts.columnPickerTitle, selection: $selection) {
            ForEach(columns) { column in
                Text(verbatim: ProjectBoardTexts.pickerEntry(column, fieldName: fieldName)).tag(column.key)
            }
        }
        .pickerStyle(.menu)
        .padding(.horizontal)
        .frame(minHeight: 44)
        .accessibilityIdentifier(AccessibilityID.ProjectBoard.columnPicker)
    }

    // MARK: Bar

    private var bar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(columns) { column in entry(column).id(column.key) }
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            // The chosen entry scrolls into view, so it is never the one that is cut off at the edge.
            .onChange(of: selection, initial: true) { _, key in
                withAnimation { proxy.scrollTo(key, anchor: .center) }
            }
        }
        .accessibilityIdentifier(AccessibilityID.ProjectBoard.columnBar)
    }

    private func entry(_ column: ProjectBoardColumn) -> some View {
        let isSelected = column.key == selection
        let title = ProjectBoardTexts.columnTitle(column, fieldName: fieldName)
        return Button { selection = column.key } label: {
            HStack(spacing: 6) {
                if let color = column.color { OptionColorDot(color: color) }
                Text(verbatim: title).lineLimit(1)
                Text("\(column.count)").monospacedDigit().fontWeight(.semibold)
            }
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            // The chosen entry is marked by a fill and an outline, not by colour alone.
            .background(Capsule().fill(isSelected ? Color(.systemFill) : Color(.quaternarySystemFill)))
            .overlay(Capsule().strokeBorder(Color.primary, lineWidth: isSelected ? 1.5 : 0))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(ProjectBoardTexts.columnValue(count: column.count))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(AccessibilityID.ProjectBoard.column(column.key.id))
    }
}
