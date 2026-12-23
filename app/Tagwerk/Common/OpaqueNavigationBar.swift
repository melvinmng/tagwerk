import SwiftUI

extension View {
    /// Match the scroll container so long rows cannot show through the navigation controls.
    func opaqueNavigationBar(_ background: Color = Color(.systemGroupedBackground)) -> some View {
        toolbarBackground(background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}
