import SwiftUI

/// A privacy disclosure or a protection setting. Only the text carries meaning, so at large
/// accessibility sizes the illustration gives way to a full-width paragraph.
struct DisclosurePoint: View {
    private enum Content {
        case paragraph(LocalizedStringResource)
        case heading(LocalizedStringKey, LocalizedStringKey?)
    }

    private let symbol: String
    private let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ symbol: String, _ text: LocalizedStringResource) {
        self.symbol = symbol
        self.content = .paragraph(text)
    }

    init(_ symbol: String, title: LocalizedStringKey, detail: LocalizedStringKey? = nil) {
        self.symbol = symbol
        self.content = .heading(title, detail)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .foregroundStyle(.tint)
                    .frame(minWidth: 26)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                switch content {
                case .paragraph(let resource):
                    WrappingTextLabel.paragraph(resource)
                case .heading(let title, let detail):
                    Text(title).fontWeight(.semibold)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(.secondaryText) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension DeviceBiometry {
    var protectionSymbol: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "eye"
        case .none: "lock"
        }
    }
}
