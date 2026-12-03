import SwiftUI
import TagwerkCore

/// A card of the board (#355): the title, the second line, the marks and the fields of the view. Colour only ever appears as the dot
/// in front of the value of a single-select field; the text keeps its own tone.
struct ProjectBoardCard: View {
    let fact: ProjectItemFact
    let layout: ProjectBoardLayout
    /// The name of the column the card is in, for the VoiceOver label.
    let column: String
    let now: Date
    let calendar: Calendar
    /// Opens the card (the editor or the issue on GitHub); `nil` when there is nothing to open.
    var onOpen: (() -> Void)?
    /// The columns the card can be moved to, and its own column (ticked, not selectable), in the order of the board. Empty when the card
    /// cannot be moved right now: then there is no menu and no action.
    var moveEntries: [MoveEntry] = []
    /// The move of the card is being written: it shows a progress indicator instead of the menu.
    var isMoving = false
    var onMove: (ProjectBoardColumn.Key) -> Void = { _ in }
    /// The text the card carries when it is dragged onto the column bar (`ProjectBoardDrag`); `nil` when it cannot be dragged: no
    /// target, being written, or accessibility text sizes (there the bar is a picker).
    var dragPayload: String?

    /// One column in the menu "Verschieben nach".
    struct MoveEntry: Identifiable, Equatable {
        var key: ProjectBoardColumn.Key
        var title: String
        var isCurrent: Bool
        var id: String { key.id }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL

    private var canMove: Bool { moveEntries.contains { !$0.isCurrent } }

    /// The card is one element for VoiceOver (label, button trait, the actions that move it); the menu next to it is an element of its
    /// own, so it can be found and used without opening the card.
    var body: some View {
        let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                               : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        row {
            card
            if isMoving {
                ProgressView().minimumTapTarget().accessibilityLabel(ProjectBoardTexts.moveButtonTitle)
            } else if canMove {
                menu
            }
        }
    }

    private var card: some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ProjectBoardTexts.cardAccessibilityLabel(fact, layout: layout, column: column, now: now, calendar: calendar))
            .accessibilityAddTraits(onOpen == nil ? [] : .isButton)
            .accessibilityIdentifier(AccessibilityID.ProjectBoard.card(fact.title))
            .accessibilityActions {
                if !isMoving {
                    ForEach(moveEntries.filter { !$0.isCurrent }) { entry in
                        Button(ProjectBoardTexts.moveAction(to: entry.title)) { onMove(entry.key) }
                    }
                }
                if let url = fact.url { Button("Auf GitHub öffnen") { openURL(url) } }
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen?() }
            .contextMenu { if !isMoving { menuItems } }
            .modifier(DragModifier(payload: dragPayload, fact: fact, meta: ProjectBoardTexts.cardMeta(fact, layout: layout)))
    }

    /// "•••" at the edge of the card; the written-out button "Verschieben …" below the text at accessibility text sizes.
    private var menu: some View {
        Menu {
            menuItems
        } label: {
            if typeSize.isAccessibilitySize {
                Text(ProjectBoardTexts.moveButtonTitle)
            } else {
                Image(systemName: "ellipsis").minimumTapTarget().accessibilityLabel(ProjectBoardTexts.moveButtonTitle)
            }
        }
        .menuOrder(.fixed)
        // Inside a list row a plain button would take the tap of the whole row.
        .buttonStyle(.borderless)
        .accessibilityIdentifier(AccessibilityID.ProjectBoard.cardMenu(fact.title))
    }

    /// The items of the menu and of the context menu: the move targets and the link to the issue.
    @ViewBuilder
    private var menuItems: some View {
        if canMove {
            Section(ProjectBoardTexts.moveMenuTitle) {
                ForEach(moveEntries) { entry in
                    Button { onMove(entry.key) } label: {
                        if entry.isCurrent { Label(entry.title, systemImage: "checkmark") } else { Text(verbatim: entry.title) }
                    }
                    .disabled(entry.isCurrent)
                }
            }
        }
        if let url = fact.url {
            Button { openURL(url) } label: { Label("Auf GitHub öffnen", systemImage: "arrow.up.right.square") }
        }
    }

    /// The visible content of the card without its actions.
    private var content: some View {
        let meta = ProjectBoardTexts.cardMeta(fact, layout: layout)
        let tags = ProjectBoardTexts.cardTags(fact, layout: layout, now: now, calendar: calendar)
        let fields = ProjectBoardTexts.cardFields(fact, layout: layout, now: now, calendar: calendar)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !fact.isOpen { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).accessibilityHidden(true) }
                Text(fact.title).font(.body.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
            }
            if !meta.isEmpty { Text(meta).font(.caption).foregroundStyle(.secondaryText) }
            if !tags.isEmpty || !fields.isEmpty {
                marks(tags: tags, fields: fields)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The marks wrap onto several lines; at accessibility text sizes they stand one below the other.
    @ViewBuilder
    private func marks(tags: [ProjectBoardTexts.CardTag], fields: [ProjectBoardTexts.CardFieldText]) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                  : AnyLayout(ProjectBoardFlowLayout(spacing: 6))
        layout {
            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                mark(tag.text, color: nil, isWarning: tag.isWarning)
            }
            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                mark(field.text, color: field.color, isWarning: false)
            }
        }
    }

    private func mark(_ text: String, color: ProjectOptionColor?, isWarning: Bool) -> some View {
        HStack(spacing: 4) {
            if let color { OptionColorDot(color: color) }
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(isWarning ? Color.orangeText : Color.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
    }
}

/// Lays its children out in rows and starts a new row when the next one does not fit.
struct ProjectBoardFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        // Placed with the same width they were measured with: an unspecified proposal lets a long mark keep its single-line width,
        // so it runs past the card while its row keeps the height of the wrapped text (an empty gap below it).
        let proposal = ProposedViewSize(width: bounds.width, height: nil)
        for (subview, origin) in zip(subviews, result.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: proposal)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - spacing)
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), origins)
    }
}

/// Makes the card draggable while it has a payload. The preview shows the title and the second line only.
private struct DragModifier: ViewModifier {
    let payload: String?
    let fact: ProjectItemFact
    let meta: String

    func body(content: Content) -> some View {
        if let payload {
            content.draggable(payload) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if !meta.isEmpty { Text(meta).font(.caption2) }
                }
                .padding(10)
                .frame(maxWidth: 260, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemGroupedBackground)))
            }
        } else {
            content
        }
    }
}
