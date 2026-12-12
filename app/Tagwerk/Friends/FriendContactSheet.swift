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

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private enum DayChoice: Hashable { case today, yesterday, dayBefore, other }

    @State private var draft: FriendContactDraft
    @State private var dayChoice: DayChoice = .today
    @State private var otherDate = Date()

    init(friendID: UUID, today: PlanDay) {
        self.friendID = friendID
        _draft = State(initialValue: FriendContactDraft(day: today))
    }

    var body: some View {
        let model = environment.friends
        let calendar = environment.friendsStore.calendar
        let today = model.today
        NavigationStack {
            Form {
                Section {
                    Picker("Art", selection: $draft.kind) {
                        ForEach(FriendContactKind.allCases, id: \.self) { Text(FriendText.kindName($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier(AccessibilityID.Friends.contactKind)
                }
                Section {
                    Picker("Wann", selection: $dayChoice) {
                        Text(FriendText.dayChoiceName(daysAgo: 0)).tag(DayChoice.today)
                        Text(FriendText.dayChoiceName(daysAgo: 1)).tag(DayChoice.yesterday)
                        Text(FriendText.dayChoiceName(daysAgo: 2)).tag(DayChoice.dayBefore)
                        Text("Datum …").tag(DayChoice.other)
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
                    TextField("Notiz (optional)", text: $draft.note, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier(AccessibilityID.Friends.contactNote)
                }
            }
            .navigationTitle(model.name(of: friendID))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }.accessibilityIdentifier(AccessibilityID.Friends.contactCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", action: save)
                        .disabled(model.isDuplicate(draft, for: friendID) || draft.isInTheFuture(today: today))
                        .accessibilityIdentifier(AccessibilityID.Friends.contactSave)
                }
            }
            .onChange(of: dayChoice) { updateDay(calendar: calendar, today: today) }
            .onChange(of: otherDate) { updateDay(calendar: calendar, today: today) }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private func footer(model: FriendsModel, calendar: Calendar, today: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.isDuplicate(draft, for: friendID) {
                Text("An diesem Tag gibt es schon einen solchen Eintrag.")
            } else if let due = model.dueDay(of: draft, for: friendID) {
                Text(FriendText.dueAgainText(due, calendar: calendar, locale: locale))
            }
            if let rhythm = model.rhythmDays(of: friendID), let hint = draft.messageHint(rhythmDays: rhythm) {
                Text(hint)
            }
        }
        .foregroundStyle(.secondaryText)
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
        if environment.friends.save(draft, for: friendID) { dismiss() }
    }
}
