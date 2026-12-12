import SwiftUI
import TagwerkCore

/// What the person chose in the contact picker, waiting for the confirmation in `FriendImportSheet`.
struct FriendImportDraft: Identifiable {
    let id = UUID()
    let picked: PickedContacts
}

/// "3 Personen übernehmen": shows what was chosen in the contact picker and the circle for all of them. Nothing is stored before
/// "Übernehmen"; "Abbrechen" drops the choice.
struct FriendImportSheet: View {
    let picked: PickedContacts
    let onConfirm: (FriendCircle) -> Void
    let onCancel: () -> Void

    @Environment(\.locale) private var locale
    @State private var circle: FriendCircle = .friends

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(picked.contacts, id: \.identifier) { contact in
                        HStack(spacing: 12) {
                            FriendAvatar(thumbnail: contact.thumbnail, name: contact.displayName)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(contact.displayName).font(.body)
                                if let birthday = contact.birthday {
                                    Text(FriendText.birthdayLine(birthday, locale: locale))
                                        .font(.subheadline).foregroundStyle(.secondaryText)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    if picked.withoutName > 0 {
                        Text(FriendText.withoutNameNote(count: picked.withoutName)).foregroundStyle(.secondaryText)
                    }
                }
                Section {
                    Picker("Kreis für alle", selection: $circle) {
                        ForEach(FriendCircle.allCases, id: \.self) { Text(FriendText.circleName($0)).tag($0) }
                    }
                    .accessibilityIdentifier(AccessibilityID.Friends.importCircle)
                } footer: {
                    Text("Der Kreis legt fest, wie oft Tagwerk ans Melden erinnert. Du kannst ihn für jede Person später ändern.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .navigationTitle(FriendText.importTitle(count: picked.contacts.count))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", action: onCancel).accessibilityIdentifier(AccessibilityID.Friends.importCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen") { onConfirm(circle) }
                        .disabled(picked.contacts.isEmpty)
                        .accessibilityIdentifier(AccessibilityID.Friends.importConfirm)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension PickedContact {
    /// "Jonas Weber"; one part alone when the other is empty.
    var displayName: String {
        [givenName, familyName].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
