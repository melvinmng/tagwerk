import SwiftUI

/// A name or description with a trailing value or action. Give numbers their own line before a
/// larger font makes them wrap independently from the unit, without duplicating interactive views.
struct AdaptiveValueRow<Detail: View, Value: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let detail: () -> Detail
    @ViewBuilder let value: () -> Value

    var body: some View {
        AdaptiveValueLayout(typeSize: typeSize) {
            detail().frame(maxWidth: .infinity, alignment: .leading)
            value().layoutPriority(1)
        }
    }
}

/// A long address or account name must not squeeze its label down to a single letter.
/// Keep the original controls alive when a change to the value or window width changes the direction.
struct AdaptiveValueLayout: Layout {
    let typeSize: DynamicTypeSize
    var stackAtLargeType = true
    var stackedAlignment: HorizontalAlignment = .leading
    private var vertical: Bool { stackAtLargeType && typeSize >= .xxLarge }
    private static let gap: CGFloat = 10

    func requiresStack(width: CGFloat?, idealWidths: [CGFloat]) -> Bool {
        if vertical { return true }
        guard let width, idealWidths.count > 1 else { return false }
        let needed = idealWidths.reduce(0, +) + Self.gap * CGFloat(idealWidths.count - 1)
        return needed > width
    }

    private func stack(for proposal: ProposedViewSize, subviews: Subviews) -> AnyLayout {
        let widths = vertical ? [] : subviews.map { $0.sizeThatFits(.unspecified).width }
        return requiresStack(width: proposal.width, idealWidths: widths)
            ? AnyLayout(VStackLayout(alignment: stackedAlignment, spacing: 5))
            : AnyLayout(HStackLayout(spacing: Self.gap))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let layout = stack(for: proposal, subviews: subviews)
        var storage = layout.makeCache(subviews: subviews)
        return layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &storage)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = stack(for: proposal, subviews: subviews)
        var storage = layout.makeCache(subviews: subviews)
        layout.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &storage)
    }
}
