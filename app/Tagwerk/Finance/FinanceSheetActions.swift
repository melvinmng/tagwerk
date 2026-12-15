import SwiftUI

/// Lets the title and actions grow outside the system navigation bar at accessibility sizes.
struct FinanceSheetActions: ViewModifier {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.dismiss) private var dismiss

    let title: Text
    let cancelID: String
    let saveID: String
    let canSave: Bool
    let save: () -> Void

    func body(content: Content) -> some View {
        if textSize.isAccessibilitySize {
            content
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    title.font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.systemBackground))
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 8) {
                        Button(action: save) {
                            Text("Sichern").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSave)
                        .accessibilityIdentifier(saveID)

                        Button(role: .cancel) { dismiss() } label: {
                            Text("Abbrechen").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier(cancelID)
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color(.systemBackground))
                }
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen") { dismiss() }.accessibilityIdentifier(cancelID)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Sichern", action: save)
                            .disabled(!canSave)
                            .accessibilityIdentifier(saveID)
                    }
                }
        }
    }
}
