import SwiftUI

/// A full-width form action. Its symbol is decorative, the wrapping title names the button.
struct FormActionLabel: View {
    private let title: String
    private let symbol: String
    private let destructive: Bool
    private let tint: Color

    init(_ title: LocalizedStringResource, systemImage: String, destructive: Bool = false, tint: Color = .accentColor) {
        self.init(verbatim: String(localized: title), systemImage: systemImage, destructive: destructive, tint: tint)
    }

    init(verbatim title: String, systemImage: String, destructive: Bool = false, tint: Color = .accentColor) {
        self.title = title
        self.symbol = systemImage
        self.destructive = destructive
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .frame(width: 26)
                .foregroundStyle(destructive ? Color.redText : tint)
                .accessibilityHidden(true)
            WrappingTextLabel(text: title, color: destructive ? UIColor(Color.redText) : .label)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }
}

extension View {
    /// A fixed corner radius keeps the ends clear of a second line at larger Dynamic Type sizes.
    func primaryFormAction() -> some View {
        buttonStyle(.borderedProminent)
            .foregroundStyle(Color(.systemBackground))
            .buttonBorderShape(.roundedRectangle(radius: 13))
            .multilineTextAlignment(.center)
    }

    func secondaryFormAction() -> some View {
        buttonStyle(.bordered)
            .buttonBorderShape(.roundedRectangle(radius: 13))
            .multilineTextAlignment(.center)
    }
}
