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
        let value = name(selection)
        // The labels determine the row height. A single native menu owns the
        // entire touch surface, including taps directly on either UILabel.
        HStack(spacing: 5) {
            AdaptiveValueRow {
                WrappingTextLabel(text: title)
            } value: {
                HStack(spacing: 5) {
                    if let symbol {
                        Image(systemName: symbol(selection))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundStyle(.secondaryText)
                    }
                    WrappingTextLabel(text: value, color: UIColor(Color.secondaryText), compact: true)
                }
            }
            FormChoiceIndicator().hidden()
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay {
            menu
                .accessibilityLabel(Text(title))
                .accessibilityValue(value)
        }
    }

    private var menu: some View {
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
            FormChoiceIndicator()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
        }
    }
}

private struct FormChoiceIndicator: View {
    var body: some View {
        Image(systemName: "chevron.up.chevron.down")
            .font(.caption.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(.secondaryText)
    }
}

/// Labels for searchable sheets and multiple-choice menus.
struct FormChoiceLabel: View {
    let title: String
    let value: String
    var loading = false

    var body: some View {
        AdaptiveValueRow {
            Text(verbatim: title)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        } value: {
            HStack(spacing: 5) {
                if loading { ProgressView().controlSize(.small).accessibilityHidden(true) }
                Text(verbatim: value)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                FormChoiceIndicator().accessibilityHidden(true)
            }
        }
        .font(.body)
        .lineLimit(nil)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}
