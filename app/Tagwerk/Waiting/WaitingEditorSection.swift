import SwiftUI
import TagwerkCore

/// "Warte auf" in the task editor: a switch and, while it is on, the same questions as the sheet. The values are a draft; the mark is
/// written only when the editor saves (`WaitingModel.applyEditorResult`), so "Abbrechen" leaves everything as it was.
struct WaitingEditorSection: View {
    @Bindable var entry: WaitingSheetModel
    @Binding var isOn: Bool

    var body: some View {
        Section {
            HStack(spacing: 12) {
                WrappingTextLabel(text: String(localized: "Wartet"))
                    .accessibilityHidden(true)
                Toggle("Wartet", isOn: $isOn)
                    .disabled(entry.isGitHubFollowUp)
                    .labelsHidden()
                    .accessibilityLabel("Wartet")
                    .accessibilityIdentifier(AccessibilityID.Waiting.editorToggle)
            }
        } header: {
            Text("Warte auf · nur in Tagwerk").foregroundStyle(.secondaryText)
        }
        if isOn {
            WaitingFormSections(model: entry)
            WaitingPlanningSection(model: entry)
            Section {
                WrappingTextLabel(text: entry.footer, style: .footnote,
                                  color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
            }
        }
    }
}
