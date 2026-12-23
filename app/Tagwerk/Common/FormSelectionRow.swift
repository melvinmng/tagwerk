import SwiftUI

/// The checkmark and VoiceOver selection always reflect the same state.
/// Keeping the checkmark column reserved prevents long list names reflowing on each tap.
struct FormSelectionRow: View {
    let title: Text
    var color: Color? = nil
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        FormSelectionButton(isSelected: isSelected, action: action) {
            HStack(spacing: 10) {
                if let color {
                    Circle().fill(color).frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                }
                title
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityLabel(title)
    }
}

/// Reserve the same trailing column in text, project and multi-line selection rows.
struct FormSelectionButton<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
