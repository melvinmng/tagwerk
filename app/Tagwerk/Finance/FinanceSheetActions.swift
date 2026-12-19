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
            VStack(spacing: 0) {
                title.font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                content.clipped()
                actions
            }
            .toolbar(.hidden, for: .navigationBar)
        } else {
            standard(content)
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            Button(action: save) {
                Text("Sichern").frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 8)
            .foregroundStyle(canSave ? Color(.systemBackground) : Color.primary)
            .background(canSave ? Color.primary : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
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

    private func standard(_ content: Content) -> some View {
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
