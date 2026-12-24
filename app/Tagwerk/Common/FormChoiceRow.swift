import SwiftUI

/// A native single-selection menu with a wrapping current value. The picker still supplies
/// the checkmark and selection semantics even when the value needs its own line.
struct FormChoiceRow<Option: Hashable>: View {
    private let title: String
    @Binding var selection: Option
    let options: [Option]
    let name: (Option) -> String
    private var symbol: ((Option) -> String)?

    init(title: LocalizedStringResource, selection: Binding<Option>, options: [Option],
         symbol: @escaping (Option) -> String, name: @escaping (Option) -> String) {
        self.init(title: title, selection: selection, options: options, name: name)
        self.symbol = symbol
    }

    init(title: LocalizedStringResource, selection: Binding<Option>, options: [Option], name: @escaping (Option) -> String) {
        self.init(verbatim: String(localized: title), selection: selection, options: options, name: name)
    }

    init(verbatim title: String, selection: Binding<Option>, options: [Option], name: @escaping (Option) -> String) {
        self.title = title
        _selection = selection
        self.options = options
        self.name = name
    }

    var body: some View {
        Menu {
            Picker(selection: $selection) {
                ForEach(options, id: \.self) { option in
                    if let symbol {
                        Label(name(option), systemImage: symbol(option)).tag(option)
                    } else {
                        Text(name(option)).tag(option)
                    }
                }
            } label: { Text(title) }
            .labelsHidden()
        } label: {
            FormChoiceLabel(title: title, value: name(selection), symbol: symbol?(selection))
        }
        // The entire row opens the picker, including the space between the two labels.
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityActivationPoint(.center)
        .accessibilityLabel(Text(title))
        .accessibilityValue(name(selection))
    }
}

/// Use the same wrapping rule and touch area for single and multiple choices, including searchable sheets.
struct FormChoiceLabel: View {
    let title: String
    let value: String
    var symbol: String? = nil
    var loading = false

    var body: some View {
        AdaptiveValueRow {
            WrappingTextLabel(text: title)
                .allowsHitTesting(false)
        } value: {
            HStack(spacing: 5) {
                if loading { ProgressView().controlSize(.small).accessibilityHidden(true) }
                if let symbol {
                    Image(systemName: symbol)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.secondaryText)
                        .accessibilityHidden(true)
                }
                WrappingTextLabel(text: value, color: UIColor(Color.secondaryText), compact: true)
                    .allowsHitTesting(false)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}
