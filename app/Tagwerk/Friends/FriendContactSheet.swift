import SwiftUI
import TagwerkCore

/// Which person the sheet "Kontakt festhalten" is open for.
struct FriendContactTarget: Identifiable {
    let id: UUID
}

/// "Kontakt festhalten": kind, day and a note for one entry of the history. The footer tells when the person is due again, so the
/// effect of a message (a quarter of the rhythm) is visible before it is saved.
struct FriendContactSheet: View {
    let friendID: UUID
    /// Set when the sheet answers the question after the task of the person was ticked off: it asks first, starts with "Telefoniert"
    /// and writes the source "task".
    var prompt: FriendContactPrompt?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum DayChoice: Hashable { case today, yesterday, dayBefore, other }

    @State private var draft: FriendContactDraft
    @State private var dayChoice: DayChoice = .today
    @State private var otherDate = Date()

    private var putsPromptActionsInForm: Bool { prompt != nil && typeSize.isAccessibilitySize }

    init(friendID: UUID, today: PlanDay, prompt: FriendContactPrompt? = nil) {
        self.friendID = friendID
        self.prompt = prompt
        _draft = State(initialValue: FriendContactDraft(kind: prompt == nil ? .met : .called, day: today))
    }

    var body: some View {
        let model = environment.friends
        let calendar = environment.friendsStore.calendar
        let today = model.today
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
                        DatePicker("Datum", selection: $otherDate, in: ...today.startDate(in: calendar), displayedComponents: .date)
                            .accessibilityIdentifier(AccessibilityID.Friends.contactDate)
                    }
                } footer: {
                    footer(model: model, calendar: calendar, today: today)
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
                        Button(role: .cancel, action: { dismiss() }) {
                            Text("Abbrechen").frame(minHeight: 44)
                        }
                        .accessibilityIdentifier(AccessibilityID.Friends.contactCancel)
                    }
                }
            }
            .accessibilityIdentifier(AccessibilityID.Friends.contactForm)
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .navigationTitle(putsPromptActionsInForm ? "" : model.name(of: friendID))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !putsPromptActionsInForm {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetToolbarButton(.cancel) { dismiss() }.accessibilityIdentifier(AccessibilityID.Friends.contactCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        SheetToolbarButton(.save, action: save)
                            .disabled(cannotSave)
                            .accessibilityIdentifier(AccessibilityID.Friends.contactSave)
                    }
                }
            }
            .onChange(of: dayChoice) { updateDay(calendar: calendar, today: today) }
            .onChange(of: otherDate) { updateDay(calendar: calendar, today: today) }
        }
    }

    private var cannotSave: Bool {
        let model = environment.friends
        return model.isDuplicate(draft, for: friendID) || draft.isInTheFuture(today: model.today)
    }

    @ViewBuilder private func footer(model: FriendsModel, calendar: Calendar, today: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.isDuplicate(draft, for: friendID) {
                WrappingTextLabel.footnote("An diesem Tag gibt es schon einen solchen Eintrag.")
            } else if let due = model.dueDay(of: draft, for: friendID) {
                WrappingTextLabel(text: FriendText.dueAgainText(due, calendar: calendar, locale: locale), style: .footnote,
                                  color: UIColor(Color.secondaryText))
            }
            if let rhythm = model.rhythmDays(of: friendID), let hint = draft.messageHint(rhythmDays: rhythm) {
                WrappingTextLabel(text: hint, style: .footnote, color: UIColor(Color.secondaryText))
            }
        }
    }

    /// Moves the draft to the day the choice names; a day after today is cut back to today.
    private func updateDay(calendar: Calendar, today: PlanDay) {
        switch dayChoice {
        case .today: draft.day = today
        case .yesterday: draft.day = today.adding(days: -1, calendar: calendar)
        case .dayBefore: draft.day = today.adding(days: -2, calendar: calendar)
        case .other: draft.day = FriendContactDraft.limited(PlanDay(date: otherDate, calendar: calendar), today: today)
        }
    }

    private func save() {
        let saved = prompt == nil ? environment.friends.save(draft, for: friendID) : environment.friends.saveContactPrompt(draft)
        if saved { dismiss() }
    }
}
