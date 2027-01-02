import SwiftUI

extension View {
    /// Align native separators to the card insets, even for rows whose first text follows a clock or icon.
    func groupedListRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
            .listRowInsets(.horizontal, 16)
    }
}
