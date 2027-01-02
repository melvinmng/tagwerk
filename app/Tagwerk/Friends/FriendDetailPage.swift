import SwiftUI
import TagwerkCore

/// The page of one friend: who they are and where the lamp stands, the two ways to write an entry, the history, the note, the circle
/// and rhythm, and the ways to update or delete the person.
struct FriendDetailPage: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let friendID: UUID
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var contactTarget: FriendContactTarget?
    @State private var showsRhythm = false
    @State private var showsAllEntries = false
    @State private var historyQuery = ""
    @FocusState private var historySearchIsFocused: Bool
    @FocusState private var noteIsFocused: Bool
    @State private var asksToDelete = false
    @State private var isDeleting = false
    @State private var showsPicker = false
    @State private var choiceAfterPicker: PickedContacts?
    @State private var nameDraft: FriendNameDraft?

    /// The history shows this many entries before "Alle n Einträge".
    private static let shortHistoryCount = 3

    var body: some View {
        Group {
            if let data = environment.friends.detail(for: friendID) {
                page(data)
            } else {
                // The person was deleted behind this page (a restore): leave it.
                Color.clear.onChange(of: contactTarget?.entry?.id, initial: true) {
                    if !isDeleting, contactTarget?.entry == nil { dismiss() }
                }
            }
        }
        .navigationTitle(environment.friends.name(of: friendID))
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .sheet(item: $nameDraft) { draft in
            FriendNameSheet(draft: draft)
                .modifier(UITestAppearance())
        }
        .sheet(item: $contactTarget) { target in
            Group {
                if let entry = target.entry {
                    FriendContactSheet(friendID: target.id, entry: entry, calendar: environment.friendsStore.calendar)
                } else {
                    FriendContactSheet(friendID: target.id, today: environment.friends.today)
                }
            }
            .modifier(UITestAppearance())
        }
        .sheet(isPresented: $showsPicker, onDismiss: refreshAfterPicker) {
            ContactSearchSheet(onFinish: finishPicking) {
                ContactPickerView(onFinish: finishPicking)
            }
            .modifier(UITestAppearance())
        }
    }

    private func finishPicking(_ picked: PickedContacts?) {
        choiceAfterPicker = picked
        showsPicker = false
    }

    private func page(_ data: FriendDetailData) -> some View {
        List {
            header(data)
            if showsRhythm { rhythmSection(data) }
            noteSection(saved: data.note)
            Section {
                Button { environment.friends.markSeenToday(friendID) } label: {
                    FormActionLabel("Heute gesehen", systemImage: "checkmark.circle")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailSeenToday)
                Button { contactTarget = FriendContactTarget(id: friendID) } label: {
                    FormActionLabel("Kontakt festhalten …", systemImage: "square.and.pencil")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailLogContact)
            }
            reminderSection(data)
            historySection
            birthdaySection(data)
            Section {
                if data.isFromContacts {
                    Button { showsPicker = true } label: {
                        FormActionLabel("Aus Kontakten aktualisieren", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityIdentifier(AccessibilityID.Friends.detailRefresh)
                }
                Button(role: .destructive) { asksToDelete = true } label: {
                    FormActionLabel("Person löschen", systemImage: "trash", destructive: true)
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailDelete)
            } footer: {
                if data.isFromContacts {
                    Text("Wähle die Person in der Liste aus: Name, Bild und Geburtstag werden neu gelesen. Verlauf und Kreis bleiben.")
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        .onChange(of: noteIsFocused) { if !noteIsFocused { environment.friendsStore.finishNote(friendID) } }
        .onDisappear { environment.friendsStore.finishNote(friendID) }
        .confirmationDialog(FriendText.deleteTitle(name: data.name), isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { deletePerson() }
                .accessibilityIdentifier(AccessibilityID.Friends.detailDeleteConfirm)
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Der Verlauf und die Notiz dieser Person werden ebenfalls gelöscht.")
        }
    }

    // MARK: Header

    private func header(_ data: FriendDetailData) -> some View {
        Section {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 16))
            layout {
                FriendAvatar(thumbnail: data.thumbnail, name: data.name, size: 64)
                VStack(alignment: .leading, spacing: 6) {
                    Text(data.name).font(.title3.weight(.semibold))
                    FriendLampBadge(level: data.level)
                }
            }
            .accessibilityElement(children: .combine)
            if !data.isFromContacts {
                Button {
                    noteIsFocused = false
                    nameDraft = FriendNameDraft(id: friendID, store: environment.friendsStore)
                } label: {
                    FormActionLabel("Name ändern", systemImage: "pencil")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailRename)
            }
            Button { showsRhythm.toggle() } label: {
                HStack {
                    WrappingTextLabel(text: data.circleLine)
                    Image(systemName: showsRhythm ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.medium))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("friends.editRhythm")
            .accessibilityValue(showsRhythm ? Text("Geöffnet") : Text("Geschlossen"))
            WrappingTextLabel(text: data.statusLine, style: .subheadline, color: UIColor(Color.secondaryText),
                              identifier: AccessibilityID.Friends.detailStatus)
        }
    }

    // MARK: Task, later, pause

    /// Reminder actions that do not write a contact entry.
    @ViewBuilder private func reminderSection(_ data: FriendDetailData) -> some View {
        let model = environment.friends
        Section {
            if data.hasOpenTask {
                Label("Aufgabe liegt in deiner Liste", systemImage: "checklist")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier(AccessibilityID.Friends.detailTaskOpen)
            } else {
                Button { Task { await model.adoptTask(for: friendID) } } label: {
                    FormActionLabel("Als Aufgabe übernehmen", systemImage: "checklist")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailAdopt)
            }
            if data.isSnoozed {
                Button { model.cancelPostponement(friendID) } label: {
                    FormActionLabel("Verschiebung aufheben", systemImage: "arrow.uturn.backward")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailCancelPostponement)
            } else if data.canSnooze {
                Button { model.postpone(friendID) } label: { FormActionLabel("Später (1 Woche)", systemImage: "clock.arrow.circlepath") }
                    .accessibilityIdentifier(AccessibilityID.Friends.detailLater)
            }
            Button { model.setPaused(friendID, !data.isPaused) } label: {
                data.isPaused ? FormActionLabel("Fortsetzen", systemImage: "play.circle") : FormActionLabel("Pausieren", systemImage: "pause.circle")
            }
            .accessibilityIdentifier(AccessibilityID.Friends.detailPause)
        } footer: {
            Text("Eine Person, die pausiert ist, erscheint nicht in der Liste „Jetzt melden“ und nicht im Tagesstart.")
                .foregroundStyle(.secondaryText)
        }
    }

    // MARK: Birthday

    private static let daysInMonth = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]

    /// The birthday by hand: month and day, no year. It is also the way when the contact delivered none.
    @ViewBuilder private func birthdaySection(_ data: FriendDetailData) -> some View {
        let store = environment.friendsStore
        let today = environment.friends.today
        Section {
            Toggle("Geburtstag eintragen", isOn: Binding(
                get: { data.birthday != nil },
                set: { isOn in
                    store.setBirthday(friendID, isOn ? FriendBirthday(month: today.month, day: today.day) : nil)
                }))
                .accessibilityIdentifier(AccessibilityID.Friends.detailBirthdayToggle)
            if let birthday = data.birthday {
                Picker("Monat", selection: Binding(
                    get: { birthday.month },
                    set: { month in
                        store.setBirthday(friendID, FriendBirthday(month: month, day: min(birthday.day, Self.daysInMonth[month - 1])))
                    })) {
                    ForEach(1...12, id: \.self) { Text(FriendText.monthName($0, locale: locale)).tag($0) }
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailBirthdayMonth)
                Picker("Tag", selection: Binding(
                    get: { birthday.day },
                    set: { store.setBirthday(friendID, FriendBirthday(month: birthday.month, day: $0)) })) {
                    ForEach(1...Self.daysInMonth[birthday.month - 1], id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailBirthdayDay)
            }
        } header: {
            Text("Geburtstag").foregroundStyle(.secondaryText)
        } footer: {
            Text("In der Woche vor dem Geburtstag steht die Person oben in ihrem Abschnitt. Gespeichert werden nur Monat und Tag.")
                .foregroundStyle(.secondaryText)
        }
    }

    // MARK: History

    @ViewBuilder private var historySection: some View {
        let rows = environment.friends.history(of: friendID)
        let terms = historyQuery.split(whereSeparator: \.isWhitespace)
        let isSearching = !terms.isEmpty
        let shortOrExpandedHistory = showsAllEntries ? rows : Array(rows.prefix(Self.shortHistoryCount))
        let visibleRows = isSearching ? rows.filter { row in
            let kindName = FriendText.kindName(row.kind)
            return terms.allSatisfy {
                row.note.localizedStandardContains(String($0)) || kindName.localizedStandardContains(String($0))
            }
        } : shortOrExpandedHistory
        Section {
            if !rows.isEmpty || !historyQuery.isEmpty {
                historySearchField
            }
            if isSearching, visibleRows.isEmpty {
                Text("Keine Kontakteinträge gefunden").foregroundStyle(.secondaryText)
            } else if rows.isEmpty {
                Text("Noch keine Einträge").foregroundStyle(.secondaryText)
            }
            ForEach(visibleRows) { row in
                Button {
                    historySearchIsFocused = false
                    contactTarget = FriendContactTarget(id: friendID, entry: row)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: Self.symbol(of: row.kind)).foregroundStyle(.secondaryText).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(FriendText.kindName(row.kind)) · \(row.dayText)")
                            if !row.note.isEmpty { Text(row.note).font(.subheadline).foregroundStyle(.secondaryText) }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "pencil").foregroundStyle(.secondaryText).accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Kontakteintrag bearbeiten"))
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { environment.friendsStore.deleteContact(row.id, undo: environment.undo) } label: {
                        Label("Löschen", systemImage: "trash")
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Friends.historyRow)
            }
            if !isSearching, !showsAllEntries, rows.count > Self.shortHistoryCount {
                Button(FriendText.showAllEntries(count: rows.count)) { withAnimation { showsAllEntries = true } }
                    .accessibilityIdentifier(AccessibilityID.Friends.detailShowAll)
            }
        } header: {
            Text("Verlauf").foregroundStyle(.secondaryText)
        }
    }

    private var historySearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.secondaryText)
                .accessibilityHidden(true)
            TextField("Verlauf durchsuchen", text: $historyQuery,
                      prompt: (typeSize.isAccessibilitySize ? Text("Suchen") : Text("Verlauf durchsuchen")).foregroundStyle(.secondaryText))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($historySearchIsFocused)
                .submitLabel(.search)
                .onSubmit { historySearchIsFocused = false }
                .frame(minHeight: 44)
                .accessibilityAddTraits(.isSearchField)
                .accessibilityIdentifier(AccessibilityID.Friends.historySearch)
            if !historyQuery.isEmpty {
                Button {
                    historyQuery = ""
                    historySearchIsFocused = false
                } label: {
                    Label("Suche leeren", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.secondaryText)
                        .minimumTapTarget()
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier(AccessibilityID.Friends.historyClearSearch)
            }
        }
    }

    private static func symbol(of kind: FriendContactKind) -> String {
        switch kind {
        case .met: "person.2"
        case .called: "phone"
        case .wrote: "message"
        }
    }

    // MARK: Circle and rhythm

    @ViewBuilder private func rhythmSection(_ data: FriendDetailData) -> some View {
        let store = environment.friendsStore
        Section {
            Picker("Kreis", selection: Binding(get: { data.circle }, set: { store.setCircle(friendID, $0) })) {
                ForEach(FriendCircle.allCases, id: \.self) { Text(FriendText.circleName($0)).tag($0) }
            }
            .accessibilityIdentifier(AccessibilityID.Friends.detailCircle)
            Toggle("Eigener Rhythmus", isOn: Binding(
                get: { data.customDays != nil },
                set: { store.setCustomInterval(friendID, days: $0 ? data.rhythmDays : nil) }))
                .accessibilityIdentifier(AccessibilityID.Friends.detailCustomToggle)
            if let custom = data.customDays {
                ValueStepper("Rhythmus", value: Binding(get: { custom }, set: { store.setCustomInterval(friendID, days: $0) }),
                        in: FriendRhythm.allowedDays, unit: "Tage") {
                    FriendText.intervalText(days: $0)
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailCustomStepper)
            }
        } footer: {
            Text("Der Kreis legt fest, wie oft Tagwerk ans Melden erinnert. Ein eigener Rhythmus gilt nur für diese Person.")
                .foregroundStyle(.secondaryText)
        }
    }

    // MARK: Note

    @ViewBuilder private func noteSection(saved: String) -> some View {
        let store = environment.friendsStore
        Section {
            if let conflict = store.noteDrafts.conflict(for: friendID, saved: saved) {
                Text("Die Notiz wurde auch an anderer Stelle geändert. Welche Fassung möchtest du behalten?")
                noteVersion(Text("Dein Entwurf"), text: conflict.mine)
                Button("Entwurf übernehmen") {
                    store.resolveNote(friendID, shown: conflict, choice: .mine)
                }
                noteVersion(Text("Gespeicherte Notiz"), text: conflict.saved)
                Button("Gespeicherte Notiz behalten") {
                    store.resolveNote(friendID, shown: conflict, choice: .saved)
                }
            } else {
                let note = Binding(
                    get: { store.noteDrafts.text(for: friendID, saved: saved) },
                    set: { store.noteDrafts.edit(friendID, displayed: saved, text: $0) }
                )
                WrappingFieldPrompt("Zum Beispiel: Fragt nach dem Umzug", isEmpty: note.wrappedValue.isEmpty) {
                    TextField("", text: note, axis: .vertical)
                        .lineLimit(1...(noteIsFocused ? 8 : 2))
                        .focused($noteIsFocused)
                        .accessibilityIdentifier(AccessibilityID.Friends.detailNote)
                }
            }
        } header: {
            Text("Notiz").foregroundStyle(.secondaryText)
        }
    }

    private func noteVersion(_ title: Text, text: String) -> some View {
        VStack(alignment: .leading) {
            title.font(.headline)
            if text.isEmpty {
                Text("Leere Notiz").foregroundStyle(.secondaryText)
            } else {
                Text(verbatim: text).textSelection(.enabled)
            }
        }
    }

    // MARK: Actions

    private func deletePerson() {
        isDeleting = true
        environment.friendsStore.deleteFriend(friendID, undo: environment.undo)
        if case .friend(friendID)? = environment.pluginPath.last { environment.pluginPath.removeLast() }
    }

    private func refreshAfterPicker() {
        guard let choice = choiceAfterPicker else { return }
        choiceAfterPicker = nil
        environment.friends.refreshFromContacts(friendID, picked: choice.contacts)
    }
}
