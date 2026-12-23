import SwiftUI

/// A native single-selection menu with a wrapping current value. The picker still supplies
/// the checkmark and selection semantics even when the value needs its own line.
struct FormChoiceRow<Option: Hashable>: View {
    let title: LocalizedStringResource
    @Binding var selection: Option
    let options: [Option]
    let name: (Option) -> String

    var body: some View {
        Menu {
            Picker(selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(name(option)).tag(option)
                }
            } label: { Text(title) }
            .labelsHidden()
        } label: {
            AdaptiveValueRow {
                WrappingTextLabel(text: String(localized: title))
            } value: {
                HStack(spacing: 5) {
                    WrappingTextLabel(text: name(selection), color: UIColor(Color.secondaryText), compact: true)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(name(selection))
    }
}
