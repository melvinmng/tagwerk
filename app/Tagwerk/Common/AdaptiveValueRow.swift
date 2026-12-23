import SwiftUI

/// A name or description with a trailing value or action. Give numbers their own line before a
/// larger font makes them wrap independently from the unit, without duplicating interactive views.
struct AdaptiveValueRow<Detail: View, Value: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let detail: () -> Detail
    @ViewBuilder let value: () -> Value

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            detail().frame(maxWidth: .infinity, alignment: .leading)
            value().layoutPriority(1)
        }
    }
}
