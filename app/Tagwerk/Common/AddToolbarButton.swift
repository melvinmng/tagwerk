import SwiftUI

/// A shortcut to the same editor as the add row at the end of a list.
struct AddToolbarButton: View {
    let title: LocalizedStringKey
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier(identifier)
    }
}
