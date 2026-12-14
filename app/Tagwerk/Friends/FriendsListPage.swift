import SwiftUI
import TagwerkCore

/// "Freunde": everybody who was taken over, in the sections of the lamp ("Jetzt melden" with at most three people, "Bald", "Alles
/// gut", "Noch offen", "Pausiert"). A swipe or the button "Heute gesehen" writes a meeting for today and offers "Rückgängig".
struct FriendsListPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsAllNow = false
    @State private var showsPicker = false
    /// The choice of the picker, held until the picker sheet is gone: a sheet that is presented in the update that dismisses another
    /// one is dropped by SwiftUI.
    @State private var choiceAfterPicker: PickedContacts?
    @State private var importDraft: FriendImportDraft?
    @State private var contactTarget: FriendContactTarget?
    @State private var showsAddSheet = false

    var body: some View {
        let model = environment.friends
        Group {
            if model.hasFriends {
                list(model)
            } else {
                emptyState
            }
        }
        .navigationTitle("Freunde")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Aus Kontakten auswählen …", systemImage: "person.crop.circle.badge.plus", action: chooseFromContacts)
                        .accessibilityIdentifier(AccessibilityID.Friends.addFromContacts)
                    Button("Person ohne Kontakt anlegen", systemImage: "person.badge.plus") { showsAddSheet = true }
                        .accessibilityIdentifier(AccessibilityID.Friends.addWithoutContact)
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
        .sheet(isPresented: $showsAddSheet) {
            FriendAddSheet(onSave: { given, family, circle in
                environment.friends.addPerson(givenName: given, familyName: family, circle: circle)
                showsAddSheet = false
            }, onCancel: { showsAddSheet = false })
        }
        .sheet(item: $contactTarget) { target in
            FriendContactSheet(friendID: target.id, today: environment.friends.today)
        }
        .sheet(item: $importDraft) { draft in
            FriendImportSheet(picked: draft.picked, onConfirm: { circle in confirmImport(draft, circle: circle) },
                              onCancel: { importDraft = nil })
        }
    }

    // MARK: List

    private func list(_ model: FriendsModel) -> some View {
        let sections = model.sections
        return List {
            if !sections.now.isEmpty {
                Section {
                    ForEach(showsAllNow ? sections.now : model.visibleNow) { row($0, model: model) }
                    if !showsAllNow, model.hiddenNowCount > 0 {
                        Button { withAnimation { showsAllNow = true } } label: {
                            Text(model.hiddenNowCount == 1 ? String(localized: "1 weitere zeigen")
                                 : String(localized: "\(model.hiddenNowCount) weitere zeigen"))
                        }
                        .accessibilityIdentifier(AccessibilityID.Friends.showMore)
                    }
                } header: {
                    Text("Jetzt melden").foregroundStyle(.secondaryText)
                }
            }
            section("Bald", sections.soon, model: model)
            section("Alles gut", sections.fine, model: model)
            section("Noch offen", sections.open, model: model)
            section("Pausiert", sections.paused, model: model)
        }
    }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ entries: [FriendLampEntry], model: FriendsModel) -> some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries) { row($0, model: model) }
            } header: {
                Text(title).foregroundStyle(.secondaryText)
            }
        }
    }

    @ViewBuilder private func row(_ entry: FriendLampEntry, model: FriendsModel) -> some View {
        if let data = model.rowData(for: entry) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    environment.tasksPath.append(.friend(data.id))
                } label: {
                    FriendRow(data: data)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(data.accessibilityLabel)
                .accessibilityValue(data.history)
                .accessibilityIdentifier(AccessibilityID.Friends.row(data.firstName))
                if data.level == .open {
                    // Nothing is dated yet: the button says what to do, next to the swipe.
                    Button { model.markSeenToday(data.id) } label: {
                        Label("Heute gesehen", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier(AccessibilityID.Friends.seenToday(data.firstName))
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button { model.markSeenToday(data.id) } label: {
                    Label("Heute gesehen", systemImage: "checkmark.circle")
                }
                .tint(.accentColor)
                Button { contactTarget = FriendContactTarget(id: data.id) } label: {
                    Label("Kontakt festhalten …", systemImage: "square.and.pencil")
                }
                .tint(.indigo)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if data.canSnooze {
                    Button { model.postpone(data.id) } label: { Label("Später", systemImage: "clock.arrow.circlepath") }
                        .tint(.orange)
                }
                Button { model.setPaused(data.id, !data.isPaused) } label: {
                    data.isPaused ? Label("Fortsetzen", systemImage: "play.circle") : Label("Pausieren", systemImage: "pause.circle")
                }
                .tint(.gray)
            }
            .contextMenu {
                Button("Heute gesehen", systemImage: "checkmark.circle") { model.markSeenToday(data.id) }
                Button("Kontakt festhalten …", systemImage: "square.and.pencil") { contactTarget = FriendContactTarget(id: data.id) }
                if data.canSnooze {
                    Button("Später (1 Woche)", systemImage: "clock.arrow.circlepath") { model.postpone(data.id) }
                }
                if data.isPaused {
                    Button("Fortsetzen", systemImage: "play.circle") { model.setPaused(data.id, false) }
                } else {
                    Button("Pausieren", systemImage: "pause.circle") { model.setPaused(data.id, true) }
                }
            }
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "person.2").font(.largeTitle).foregroundStyle(.secondaryText).accessibilityHidden(true)
                Text("Noch keine Freunde").font(.title3.weight(.semibold))
                Text("Wähle Menschen aus deinen Kontakten aus und halte fest, wann du sie zuletzt gesehen hast. Eine Ampel zeigt dir, bei wem es Zeit wäre, dich zu melden.")
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .multilineTextAlignment(.center)
                Button("Aus Kontakten auswählen …", systemImage: "person.crop.circle.badge.plus", action: chooseFromContacts)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier(AccessibilityID.Friends.emptyAddFromContacts)
                Button("Person ohne Kontakt anlegen", systemImage: "person.badge.plus") { showsAddSheet = true }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
    }

    // MARK: Taking people over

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
