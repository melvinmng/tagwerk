import SwiftUI

/// Both the toolbar and the large-text action grid use the same cancellation decision.
struct FinanceDraftActions: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @State private var showsDiscardConfirmation = false

    let title: Text
    let cancelID: String
    let saveID: String
    let canSave: Bool
    let hasChanges: Bool
    let save: () -> Void

    func body(content: Content) -> some View {
        content
            .modifier(FinanceSheetActions(title: title, cancelID: cancelID, saveID: saveID,
                                          canSave: canSave, save: save, cancel: cancel))
            .interactiveDismissDisabled(hasChanges)
            .alert("Ungesicherte Änderungen verwerfen?", isPresented: $showsDiscardConfirmation) {
                Button("Verwerfen", role: .destructive) { dismiss() }
                Button("Weiter bearbeiten", role: .cancel) {}
            }
    }

    private func cancel() {
        if hasChanges {
            showsDiscardConfirmation = true
        } else {
            dismiss()
        }
    }
}
