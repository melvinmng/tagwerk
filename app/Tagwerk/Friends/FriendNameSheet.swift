import SwiftUI

struct FriendNameSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FriendNameDraft
    @State private var showsConflict = false
    @FocusState private var field: Field?

    private enum Field { case givenName, familyName }

    init(draft: FriendNameDraft) {
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("", text: $draft.givenName)
                        .textContentType(.givenName)
                        .autocorrectionDisabled()
                        .focused($field, equals: .givenName)
                        .submitLabel(.next)
                        .onSubmit { field = .familyName }
                        .frame(minHeight: 44)
                        .accessibilityLabel(Text("Vorname"))
                        .accessibilityIdentifier(AccessibilityID.Friends.renameGivenName)
                } header: {
                    Text("Vorname").foregroundStyle(.secondaryText)
                }
                Section {
                    TextField("", text: $draft.familyName)
                        .textContentType(.familyName)
                        .autocorrectionDisabled()
                        .focused($field, equals: .familyName)
                        .submitLabel(.done)
                        .onSubmit { field = nil }
                        .frame(minHeight: 44)
                        .accessibilityLabel(Text("Nachname"))
                        .accessibilityIdentifier(AccessibilityID.Friends.renameFamilyName)
                } header: {
                    Text("Nachname").foregroundStyle(.secondaryText)
                } footer: {
                    Text("Ein Vorname oder ein Nachname genügt.").foregroundStyle(.secondaryText)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Name ändern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                        .accessibilityIdentifier(AccessibilityID.Friends.renameCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        if draft.save(in: environment.friendsStore) {
                            dismiss()
                        } else {
                            showsConflict = true
                        }
                    }
                    .disabled(!draft.canSave)
                    .accessibilityIdentifier(AccessibilityID.Friends.renameSave)
                }
            }
            .onAppear { field = draft.givenName.isEmpty ? .familyName : .givenName }
            .alert("Der Name konnte nicht geändert werden.", isPresented: $showsConflict) {
                Button("OK") { dismiss() }
            } message: {
                Text("Die Person wurde inzwischen geändert oder gelöscht.")
            }
        }
    }
}
