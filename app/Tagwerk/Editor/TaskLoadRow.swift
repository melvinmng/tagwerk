import SwiftUI
import TagwerkCore

/// The row "Anspruch" of the task editor: four choices (no rating, low, medium, high) and, next to the title, where the shown value
/// comes from (design §12 d). The segments are buttons of their own, because a value that comes from a list default or an AI estimate
/// is shown as selected and a tap on it must still set it as the person's own rating, which a system segmented control does not report.
/// With the accessibility text sizes the choices move into a menu (design §13).
struct TaskLoadRow: View {
    let rated: RatedLoad?
    /// Name of the list of the task, for the caption of a default that comes from the list.
    let listName: String
    /// A choice: a level, or `nil` for "Keine Angabe".
    let choose: (CognitiveLoad?) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Anspruch")
                    if rated != nil { caption }
                }
                menu
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Anspruch")
                    Spacer(minLength: 8)
                    caption
                }
                segments
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.TaskLoad.row)
    }

    private var caption: some View {
        Group {
            if rated?.source == .ai {
                Label(captionText, systemImage: "sparkle").foregroundStyle(.assistantAccent)
            } else {
                Text(captionText).foregroundStyle(.secondaryText)
            }
        }
        .font(.caption)
        .multilineTextAlignment(.trailing)
        .accessibilityIdentifier(AccessibilityID.TaskLoad.caption)
    }

    private var captionText: String { TaskLoadText.caption(for: rated, listName: listName) }

    private var segments: some View {
        HStack(spacing: 2) {
            ForEach(TaskLoadText.choices, id: \.self) { choice in
                let isSelected = rated?.level == choice
                Button { choose(choice) } label: {
                    Text(TaskLoadText.segmentTitle(choice))
                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isSelected ? Color(.secondarySystemGroupedBackground) : .clear, in: Capsule())
                        .overlay(Capsule().stroke(isSelected ? Color.secondary.opacity(0.35) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(TaskLoadText.choiceName(choice))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier(AccessibilityID.TaskLoad.option(TaskLoadText.identifierName(choice)))
            }
        }
        .padding(2)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private var menu: some View {
        Menu {
            ForEach(TaskLoadText.choices, id: \.self) { choice in
                Button { choose(choice) } label: {
                    if rated?.level == choice {
                        Label(TaskLoadText.choiceName(choice), systemImage: "checkmark")
                    } else {
                        Text(TaskLoadText.choiceName(choice))
                    }
                }
                .accessibilityIdentifier(AccessibilityID.TaskLoad.option(TaskLoadText.identifierName(choice)))
            }
        } label: {
            HStack(spacing: 8) {
                Text(TaskLoadText.choiceName(rated?.level))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.subheadline)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(AccessibilityID.TaskLoad.menu)
    }
}
