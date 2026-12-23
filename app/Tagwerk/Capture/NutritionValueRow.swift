import SwiftUI

/// The editable value and its unit stay together when the name needs its own line.
struct NutritionValueRow: View {
    let title: Text
    let unit: String
    @Binding var value: Double?
    var revision = 0
    var identifier: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var unitWidth: CGFloat = 34

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            title.fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Spacer(minLength: 0)
                let field = DecimalField(value: $value).id(revision).accessibilityLabel(title)
                if let identifier {
                    field.accessibilityIdentifier(identifier)
                } else {
                    field
                }
                Text(verbatim: unit)
                    .foregroundStyle(.secondaryText)
                    .fixedSize()
                    .frame(minWidth: unitWidth, alignment: .leading)
            }
        }
    }
}
