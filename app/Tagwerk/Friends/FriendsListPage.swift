import SwiftUI
import TagwerkCore

/// "Freunde". Task 2.2 turns this into the list with the lamp; for now it shows the people that were taken over and the way to
/// take more over from the contact picker.
struct FriendsListPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsPicker = false
    /// The choice of the picker, held until the picker sheet is gone: a sheet that is presented in the update that dismisses another
    /// one is dropped by SwiftUI.
    @State private var choiceAfterPicker: PickedContacts?
    @State private var importDraft: FriendImportDraft?

    var body: some View {
        let store = environment.friendsStore
        List {
            ForEach(store.friends(), id: \.id) { friend in
                Text(friend.displayName)
                    .accessibilityIdentifier(AccessibilityID.Friends.row(friend.givenName))
            }
        }
        .navigationTitle("Freunde")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Aus Kontakten auswählen …", systemImage: "person.crop.circle.badge.plus", action: chooseFromContacts)
                        .accessibilityIdentifier(AccessibilityID.Friends.addFromContacts)
                } label: {
                    Label("Hinzufügen", systemImage: "plus")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.addMenu)
            }
        }
        .sheet(isPresented: $showsPicker, onDismiss: presentChoice) {
            ContactPickerView { picked in
                choiceAfterPicker = picked
                showsPicker = false
            }
            .ignoresSafeArea()
        }
        .sheet(item: $importDraft) { draft in
            FriendImportSheet(picked: draft.picked, onConfirm: { circle in confirmImport(draft, circle: circle) },
                              onCancel: { importDraft = nil })
        }
    }

    private func chooseFromContacts() {
        #if DEBUG && targetEnvironment(simulator)
        // UI tests cannot drive the picker of the system: they get three fixed people.
        if UITestMode.isFriendsRequested {
            importDraft = FriendImportDraft(picked: DemoData.fixedPickedContacts())
            return
        }
        #endif
        showsPicker = true
    }

    private func presentChoice() {
        guard let choice = choiceAfterPicker else { return }
        choiceAfterPicker = nil
        if choice.contacts.isEmpty {
            // Everything chosen had no name: nothing to confirm, but the person should hear why nothing happened.
            showImportNotice(FriendImportReport(added: 0, updated: 0, skipped: choice.withoutName))
        } else {
            importDraft = FriendImportDraft(picked: choice)
        }
    }

    private func confirmImport(_ draft: FriendImportDraft, circle: FriendCircle) {
        var report = environment.friendsStore.importContacts(draft.picked.contacts, circle: circle)
        report.skipped += draft.picked.withoutName
        importDraft = nil
        showImportNotice(report)
    }

    private func showImportNotice(_ report: FriendImportReport) {
        let title = FriendText.importSummary(report)
        var notice = UndoCenter.Notice(title: title, action: {})
        notice.caption = "Freunde"
        notice.symbol = "person.2.fill"
        notice.showsAction = false
        notice.announcement = title
        environment.undo.show(notice)
    }
}
