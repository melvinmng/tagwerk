import SwiftUI

/// A project or account can have a much longer name than the space between the back and action buttons.
/// For long names the toolbar names the page and the list starts with the complete name.
struct DetailNavigationTitle: ViewModifier {
    let name: String
    let fallback: LocalizedStringResource
    @Binding var showsHeading: Bool

    static func requiredWidth(for name: String) -> CGFloat {
        // Allow one 44-point control, a margin and a gap on each side of the centered title.
        let controls: CGFloat = 2 * (16 + 44 + 12)
        let font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        return ceil((name as NSString).size(withAttributes: [.font: font]).width) + controls
    }

    func body(content: Content) -> some View {
        let minimum = Self.requiredWidth(for: name)
        return content
            .onGeometryChange(for: Bool.self) { $0.size.width < minimum } action: { showsHeading = $0 }
            .navigationTitle(showsHeading ? Text(fallback) : Text(verbatim: name))
            .navigationBarTitleDisplayMode(.inline)
    }
}
