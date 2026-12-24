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
    @Environment(AppEnvironment.self) private var environment
    let picked: PickedContacts
    let onConfirm: (FriendCircle) -> Void
    let onCancel: () -> Void

    @Environment(\.locale) private var locale
    @State private var circle: FriendCircle = .friends

    var body: some View {
        NavigationStack {
            List {
                Section {
                    FormChoiceRow(title: "Kreis für alle", selection: $circle, options: FriendCircle.allCases) { option in
                        let days = environment.settings.friendRhythm.days(circle: option, custom: nil)
                        return FriendText.circleLine(option, rhythmDays: days)
                    }
                    .buttonStyle(.plain)
                    .accessibilityActivationPoint(.center)
                    .accessibilityIdentifier(AccessibilityID.Friends.importCircle)
                    if picked.withoutName > 0 {
                        Text(FriendText.withoutNameNote(count: picked.withoutName)).foregroundStyle(.secondaryText)
                    }
                }
                Section {
                    ForEach(picked.contacts, id: \.identifier) { contact in
                        HStack(spacing: 12) {
                            FriendAvatar(thumbnail: contact.thumbnail, name: contact.displayName)
                            VStack(alignment: .leading, spacing: 2) {
                                WrappingTextLabel(text: contact.displayName)
                                if let birthday = contact.birthday {
                                    WrappingTextLabel(text: FriendText.birthdayLine(birthday, locale: locale),
                                                      style: .subheadline, color: UIColor(Color.secondaryText))
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .navigationTitle(FriendText.importTitle(count: picked.contacts.count))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel, action: onCancel).accessibilityIdentifier(AccessibilityID.Friends.importCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.apply) { onConfirm(circle) }
                        .disabled(picked.contacts.isEmpty)
                        .accessibilityIdentifier(AccessibilityID.Friends.importConfirm)
                }
            }
        }
        .modifier(UITestAppearance())
    }
}

extension PickedContact {
    /// "Jonas Weber"; one part alone when the other is empty.
    var displayName: String {
        [givenName, familyName].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
