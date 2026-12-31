import SwiftUI
import TagwerkCore

/// The person and, when editing, the existing history entry.
struct FriendContactTarget: Identifiable {
    let id: UUID
    var entry: FriendHistoryRow? = nil
}

/// Kind, day and a note for one entry of the history. The footer tells when the person is due again, so the
/// effect of a message (a quarter of the rhythm) is visible before it is saved.
struct FriendContactSheet: View {
    let friendID: UUID
    private let original: FriendContactVersion?
    /// Set when the sheet answers the question after the task of the person was ticked off: it asks first, starts with "Telefoniert"
    /// and writes the source "task".
    let prompt: FriendContactPrompt?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum DayChoice: Hashable { case today, yesterday, dayBefore, other }

    @State private var draft: FriendContactDraft
    @State private var saveError: FriendContactEditError?
    @State private var confirmsDiscard = false
    @State private var dayChoice: DayChoice = .today
    @State private var otherDate = Date()

    private var putsPromptActionsInForm: Bool { prompt != nil && typeSize.isAccessibilitySize }

    init(friendID: UUID, today: PlanDay, prompt: FriendContactPrompt? = nil) {
        self.friendID = friendID
        self.prompt = prompt
        original = nil
        _draft = State(initialValue: FriendContactDraft(kind: prompt == nil ? .met : .called, day: today))
    }

    init(friendID: UUID, entry: FriendHistoryRow, calendar: Calendar) {
        self.friendID = friendID
        prompt = nil
        original = entry.version
        _draft = State(initialValue: FriendContactDraft(kind: entry.kind, day: entry.day, note: entry.note))
        _dayChoice = State(initialValue: .other)
        _otherDate = State(initialValue: entry.day.startDate(in: calendar))
    }

    var body: some View {
        let model = environment.friends
        let calendar = environment.friendsStore.calendar
        let today = model.today
        let isFuture = draft.isInTheFuture(today: today)
        let preview = model.contactPreview(of: draft, for: friendID, replacing: original)
        let error = preview?.error ?? saveError
        let cannotSave = isFuture || preview?.isDuplicate != false || error == .deleted || error == .changed
        NavigationStack {
            Form {
                if let prompt {
                    // A line of its own and not the title of the bar: at the largest text size a bar title would be cut off.
                    Section {
                        WrappingTextLabel(text: prompt.title, style: .headline, identifier: AccessibilityID.Friends.contactPromptTitle)
                            .accessibilityAddTraits(.isHeader)
                        if putsPromptActionsInForm, model.name(of: friendID) != prompt.firstName {
                            WrappingTextLabel(text: model.name(of: friendID), style: .subheadline, color: UIColor(Color.secondaryText))
                        }
                    }
                }
                Section {
                    if typeSize.isAccessibilitySize {
                        FormChoiceRow(title: "Art", selection: $draft.kind, options: FriendContactKind.allCases, name: FriendText.kindName)
                            .accessibilityIdentifier(AccessibilityID.Friends.contactKind)
                    } else {
                        Picker("Art", selection: $draft.kind) {
                            ForEach(FriendContactKind.allCases, id: \.self) { Text(FriendText.kindName($0)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier(AccessibilityID.Friends.contactKind)
                    }
                }
                Section {
                    FormChoiceRow(title: "Wann", selection: $dayChoice, options: [.today, .yesterday, .dayBefore, .other]) { choice in
                        switch choice {
                        case .today: FriendText.dayChoiceName(daysAgo: 0)
                        case .yesterday: FriendText.dayChoiceName(daysAgo: 1)
                        case .dayBefore: FriendText.dayChoiceName(daysAgo: 2)
                        case .other: String(localized: "Datum …")
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Friends.contactWhen)
                    if dayChoice == .other {
                        DatePicker("Datum", selection: $otherDate, in: ...latestPickerDate(today: today, calendar: calendar),
                                   displayedComponents: .date)
                            .accessibilityIdentifier(AccessibilityID.Friends.contactDate)
                    }
                } footer: {
                    if let error {
                        editMessage(error)
                    } else if let preview {
                        footer(calendar: calendar, isDuplicate: preview.isDuplicate, isFuture: isFuture,
                               dueDay: preview.dueDay, rhythmDays: preview.rhythmDays)
                    }
                }
                Section {
                    WrappingFieldPrompt("Notiz (optional)", isEmpty: draft.note.isEmpty) {
                        TextField("", text: $draft.note, axis: .vertical)
                            .lineLimit(1...4)
                            .accessibilityIdentifier(AccessibilityID.Friends.contactNote)
                    }
                }
                if putsPromptActionsInForm {
                    Section {
                        Button(action: save) {
                            Text("Sichern").frame(minHeight: 44)
                        }
                        .disabled(cannotSave)
                        .accessibilityIdentifier(AccessibilityID.Friends.contactSave)
                        Button(role: .cancel, action: cancel) {
                            Text("Abbrechen").frame(minHeight: 44)
                        }
                        .accessibilityIdentifier(AccessibilityID.Friends.contactCancel)
                    }
                }
            }
            .accessibilityIdentifier(AccessibilityID.Friends.contactForm)
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .navigationTitle(title(model: model))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !putsPromptActionsInForm {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetToolbarButton(.cancel, action: cancel).accessibilityIdentifier(AccessibilityID.Friends.contactCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        SheetToolbarButton(.save, action: save)
                            .disabled(cannotSave)
                            .accessibilityIdentifier(AccessibilityID.Friends.contactSave)
                    }
                }
            }
            .onChange(of: draft) { saveError = nil }
            .onChange(of: dayChoice) { updateDay(calendar: calendar, today: today) }
            .onChange(of: otherDate) { updateDay(calendar: calendar, today: today) }
        }
        .interactiveDismissDisabled(draft.hasNoteChanges)
        .alert("Änderungen am Kontakteintrag verwerfen?", isPresented: $confirmsDiscard) {
            Button("Verwerfen", role: .destructive) { dismiss() }
            Button("Weiter bearbeiten", role: .cancel) {}
        }
    }

    private func cancel() {
        if draft.hasNoteChanges {
            confirmsDiscard = true
        } else {
            dismiss()
        }
    }

    private func title(model: FriendsModel) -> String {
        if original != nil { return String(localized: "Kontakteintrag bearbeiten") }
        return putsPromptActionsInForm ? "" : model.name(of: friendID)
    }

    private func latestPickerDate(today: PlanDay, calendar: Calendar) -> Date {
        let latest = today.startDate(in: calendar)
        // A clock change can put a saved entry in the future. Display its date so it can be corrected.
        return original == nil ? latest : max(latest, otherDate)
    }

    @ViewBuilder private func editMessage(_ error: FriendContactEditError) -> some View {
        switch error {
        case .deleted:
            WrappingTextLabel.footnote("Dieser Kontakteintrag wurde gelöscht. Du kannst deine Notiz vor dem Schließen kopieren.")
        case .changed:
            WrappingTextLabel.footnote("Dieser Kontakteintrag wurde inzwischen geändert. Kopiere bei Bedarf deine Notiz und öffne den Eintrag erneut.")
        case .unavailable:
            WrappingTextLabel.footnote("Der Kontakteintrag konnte nicht gespeichert werden. Versuche es erneut.")
        case .duplicate:
            WrappingTextLabel.footnote("An diesem Tag gibt es schon einen solchen Eintrag.")
        case .future:
            WrappingTextLabel.footnote("Wähle heute oder ein früheres Datum.")
        }
    }

    private func footer(calendar: Calendar, isDuplicate: Bool, isFuture: Bool, dueDay: PlanDay?, rhythmDays: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if isFuture {
                WrappingTextLabel.footnote("Wähle heute oder ein früheres Datum.")
            } else if isDuplicate {
                WrappingTextLabel.footnote("An diesem Tag gibt es schon einen solchen Eintrag.")
            } else if let due = dueDay {
                WrappingTextLabel(text: FriendText.dueAgainText(due, calendar: calendar, locale: locale), style: .footnote,
                                  color: UIColor(Color.secondaryText))
            }
            if let hint = draft.messageHint(rhythmDays: rhythmDays) {
                WrappingTextLabel(text: hint, style: .footnote, color: UIColor(Color.secondaryText))
            }
        }
    }

    private func updateDay(calendar: Calendar, today: PlanDay) {
        switch dayChoice {
        case .today: draft.day = today
        case .yesterday: draft.day = today.adding(days: -1, calendar: calendar)
        case .dayBefore: draft.day = today.adding(days: -2, calendar: calendar)
        case .other:
            let selectedDay = PlanDay(date: otherDate, calendar: calendar)
            draft.day = original == nil ? FriendContactDraft.limited(selectedDay, today: today) : selectedDay
        }
    }

    private func save() {
        let saved: Bool
        if let original {
            let error = environment.friendsStore.updateContact(original, day: draft.day, kind: draft.kind, note: draft.note)
            saveError = error
            saved = error == nil
        } else if prompt != nil {
            saved = environment.friends.saveContactPrompt(draft)
        } else {
            saved = environment.friends.save(draft, for: friendID)
        }
        if saved { dismiss() }
    }
}
