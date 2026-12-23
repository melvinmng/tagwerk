import SwiftUI

/// Keep the opened form legible over a busy calendar or list. At larger font sizes a half-height
/// sheet leaves too little room for both the form and its navigation controls.
private struct FormSheetPresentation: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    let requiresFullHeight: Bool

    func body(content: Content) -> some View {
        content
            .presentationBackground(Color(.systemGroupedBackground))
            .presentationDetents(requiresFullHeight || typeSize >= .xxLarge ? [.large] : [.medium, .large])
    }
}

extension View {
    func formSheetPresentation(requiresFullHeight: Bool = false) -> some View {
        modifier(FormSheetPresentation(requiresFullHeight: requiresFullHeight))
            // A sheet starts a new presentation, outside the test window's SwiftUI environment.
            .modifier(UITestAppearance())
    }
}
