import SwiftUI

/// A full-width form action. Its symbol is decorative, the wrapping title names the button.
struct FormActionLabel: View {
    private let title: String
    private let symbol: String
    private let destructive: Bool

    init(_ title: LocalizedStringResource, systemImage: String, destructive: Bool = false) {
        self.init(verbatim: String(localized: title), systemImage: systemImage, destructive: destructive)
    }

    init(verbatim title: String, systemImage: String, destructive: Bool = false) {
        self.title = title
        self.symbol = systemImage
        self.destructive = destructive
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 26)
                .foregroundStyle(destructive ? Color.redText : Color.accentColor)
                .accessibilityHidden(true)
            WrappingTextLabel(text: title, color: destructive ? UIColor(Color.redText) : .label)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }
}
