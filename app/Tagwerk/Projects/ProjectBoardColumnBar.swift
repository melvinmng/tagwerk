import SwiftUI
import TagwerkCore

/// The bar of the columns of the board (variant C of the mockups): every column with its option colour, name and number of cards, in
/// a row that scrolls sideways. At accessibility text sizes it is a picker named "Spalte" instead.
struct ProjectBoardColumnBar: View {
    let columns: [ProjectBoardColumn]
    let fieldName: String?
    @Binding var selection: ProjectBoardColumn.Key
    /// A card was dropped onto an entry; returns whether the drop is taken. `nil` switches dropping off.
    var onDrop: ((ProjectBoardColumn.Key, [String]) -> Bool)?
    /// The entry under the finger while a card is dragged over the bar; it gets a dashed outline when it is a target.
    @State private var outline = ProjectBoardDropOutline()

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
        // A drag can end without `isTargeted(false)` (see `ProjectBoardDropOutline`): the outline never outlives the cases that end it.
        .onChange(of: selection) { outline.clear() }
        .onChange(of: onDrop == nil) { outline.clear() }
        .onDisappear { outline.clear() }
        .task(id: outline.key) {
            guard outline.key != nil else { return }
            try? await Task.sleep(for: ProjectBoardDropOutline.staleAfter)
            if !Task.isCancelled { outline.clear() }
        }
        .accessibilityIdentifier(AccessibilityID.ProjectBoard.columnBar)
    }

    private func entry(_ column: ProjectBoardColumn) -> some View {
        let isSelected = column.key == selection
        let title = ProjectBoardTexts.columnTitle(column, fieldName: fieldName)
        // One element: a `Button` with the label and the value set from outside left the texts of its label as a second element ("Ready"
        // and "Ready, 2"), and so did `.ignore` on a plain view (the text of the name stayed as a static text of its own). The entry is a
        // plain view with a tap gesture whose texts are combined into one element; the label and the value replace the combined text.
        return HStack(spacing: 6) {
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
        // The outline of a drop target is the sign itself, not a colour: dashed, in the accent colour.
        .overlay(Capsule().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [5, 3]))
            .opacity(outline.isShown(for: column.key, isDropTarget: isDropTarget(column)) ? 1 : 0))
        .contentShape(Capsule())
        .onTapGesture { selection = column.key }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(ProjectBoardTexts.columnValue(count: column.count))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(AccessibilityID.ProjectBoard.column(column.key.id))
        .dropDestination(for: String.self) { items, _ in
            // The drag ends with the drop, taken or refused; the report `isTargeted(false)` is not relied on.
            outline.clear()
            // The card that is dragged lies in the chosen column, so a column takes it when it is a target and not that one.
            guard isDropTarget(column) else { return false }
            return onDrop?(column.key, items) ?? false
        } isTargeted: { isTargeted in
            outline.report(column.key, isTargeted: isTargeted)
        }
        // The session reports its own end: the finger left the entry, the drop was made or refused, or the drag was cancelled.
        .onDropSessionUpdated { session in
            switch session.phase {
            case .exiting, .ended, .dataTransferCompleted: outline.report(column.key, isTargeted: false)
            default: break
            }
        }
    }

    private func isDropTarget(_ column: ProjectBoardColumn) -> Bool {
        onDrop != nil && column.isTarget && column.key != selection
    }
}
