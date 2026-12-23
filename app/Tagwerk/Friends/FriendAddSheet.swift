import SwiftUI
import TagwerkCore

/// "Person ohne Kontakt anlegen": a name and a circle for somebody who is not in the contacts. Nothing is stored before "Anlegen".
struct FriendAddSheet: View {
    let onSave: (_ givenName: String, _ familyName: String, _ circle: FriendCircle) -> Void
    let onCancel: () -> Void

    @Environment(AppEnvironment.self) private var environment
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
                    WrappingFieldPrompt("Vorname", isEmpty: givenName.isEmpty) {
                        TextField("", text: $givenName)
                            .textContentType(.givenName)
                            .focused($givenNameIsFocused)
                            .accessibilityIdentifier(AccessibilityID.Friends.addGivenName)
                    }
                    WrappingFieldPrompt("Nachname (optional)", isEmpty: familyName.isEmpty) {
                        TextField("", text: $familyName)
                            .textContentType(.familyName)
                            .accessibilityIdentifier(AccessibilityID.Friends.addFamilyName)
                    }
                }
                Section {
                    ForEach(FriendCircle.allCases, id: \.self) { option in
                        let days = environment.settings.friendRhythm.days(circle: option, custom: nil)
                        Button { circle = option } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    WrappingTextLabel(text: FriendText.circleName(option), bold: circle == option)
                                    WrappingTextLabel(text: FriendText.intervalText(days: days), style: .subheadline,
                                                      color: UIColor(Color.secondaryText))
                                }
                                if circle == option {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(FriendText.circleName(option))
                        .accessibilityValue(FriendText.intervalText(days: days))
                        .accessibilityAddTraits(circle == option ? .isSelected : [])
                        .accessibilityIdentifier(AccessibilityID.Friends.addCircle + "." + option.rawValue)
                    }
                } header: {
                    WrappingTextLabel(text: String(localized: "Kreis"), style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Neue Person")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel, action: onCancel).accessibilityIdentifier(AccessibilityID.Friends.addCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.create) { onSave(givenName, familyName, circle) }
                        .disabled(!hasName)
                        .accessibilityIdentifier(AccessibilityID.Friends.addSave)
                }
            }
            .onAppear { givenNameIsFocused = true }
        }
        .modifier(UITestAppearance())
    }
}
