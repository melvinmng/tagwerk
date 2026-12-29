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
    var cancel: (() -> Void)?

    private func cancelSheet() {
        if let cancel {
            cancel()
        } else {
            dismiss()
        }
    }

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
        ActionGridLayout {
            Button(action: save) {
                Text("Sichern")
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                    .foregroundStyle(canSave ? Color(.systemBackground) : Color.primary)
                    .background(canSave ? Color.primary : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .accessibilityIdentifier(saveID)

            Button(role: .cancel, action: cancelSheet) {
                Text("Abbrechen").frame(maxWidth: .infinity, minHeight: 44)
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
                    SheetToolbarButton(.cancel, action: cancelSheet).accessibilityIdentifier(cancelID)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save, action: save)
                        .disabled(!canSave)
                        .accessibilityIdentifier(saveID)
                }
            }
    }
}
