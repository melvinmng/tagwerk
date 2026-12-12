import SwiftUI
import TagwerkCore

/// "Person ohne Kontakt anlegen": a name and a circle for somebody who is not in the contacts. Nothing is stored before "Anlegen".
struct FriendAddSheet: View {
    let onSave: (_ givenName: String, _ familyName: String, _ circle: FriendCircle) -> Void
    let onCancel: () -> Void

    @State private var givenName = ""
    @State private var familyName = ""
    @State private var circle: FriendCircle = .friends
    @FocusState private var givenNameIsFocused: Bool

    private var hasName: Bool {
        !(givenName + familyName).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Vorname", text: $givenName)
                        .textContentType(.givenName)
                        .focused($givenNameIsFocused)
                        .accessibilityIdentifier(AccessibilityID.Friends.addGivenName)
                    TextField("Nachname (optional)", text: $familyName)
                        .textContentType(.familyName)
                        .accessibilityIdentifier(AccessibilityID.Friends.addFamilyName)
                }
                Section {
                    Picker("Kreis", selection: $circle) {
                        ForEach(FriendCircle.allCases, id: \.self) { Text(FriendText.circleName($0)).tag($0) }
                    }
                    .accessibilityIdentifier(AccessibilityID.Friends.addCircle)
                } footer: {
                    Text("Der Kreis legt fest, wie oft Tagwerk ans Melden erinnert. Du kannst ihn später ändern.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .navigationTitle("Neue Person")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", action: onCancel).accessibilityIdentifier(AccessibilityID.Friends.addCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anlegen") { onSave(givenName, familyName, circle) }
                        .disabled(!hasName)
                        .accessibilityIdentifier(AccessibilityID.Friends.addSave)
                }
            }
            .onAppear { givenNameIsFocused = true }
        }
        .presentationDetents([.medium])
    }
}
