import SwiftUI
import TagwerkCore

/// "Warte auf" in the task editor: a switch and, while it is on, the same questions as the sheet. The values are a draft; the mark is
/// written only when the editor saves (`WaitingModel.applyEditorResult`), so "Abbrechen" leaves everything as it was.
struct WaitingEditorSection: View {
    @Bindable var entry: WaitingSheetModel
    @Binding var isOn: Bool

    var body: some View {
        Section("Warte auf · nur in Tagwerk") {
            Toggle("Wartet", isOn: $isOn)
                .accessibilityIdentifier(AccessibilityID.Waiting.editorToggle)
        }
        if isOn {
            WaitingFormSections(model: entry)
            WaitingPlanningSection(model: entry)
            Section {
                Text(entry.footer).font(.footnote).foregroundStyle(.secondaryText)
            }
        }
    }
}
