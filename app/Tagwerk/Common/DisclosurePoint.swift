import SwiftUI

/// A privacy disclosure or a protection setting. Only the text carries meaning, so at large
/// accessibility sizes the illustration gives way to a full-width paragraph.
struct DisclosurePoint: View {
    private let symbol: String
    private let text: LocalizedStringKey
    private let detail: LocalizedStringKey?
    private let emphasizesTitle: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ symbol: String, _ text: LocalizedStringKey) {
        self.symbol = symbol
        self.text = text
        self.detail = nil
        self.emphasizesTitle = false
    }

    init(_ symbol: String, title: LocalizedStringKey, detail: LocalizedStringKey? = nil) {
        self.symbol = symbol
        self.text = title
        self.detail = detail
        self.emphasizesTitle = true
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .foregroundStyle(.tint)
                    .frame(minWidth: 26)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(text).fontWeight(emphasizesTitle ? .semibold : nil)
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondaryText) }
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
