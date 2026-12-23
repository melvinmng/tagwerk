import SwiftUI
import TagwerkCore

/// Einstellungen › Freunde: how often each circle wants a message, the three switches for the suggestions that come with the next
/// strands, and the way to delete everybody.
struct FriendsSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var asksToDeleteAll = false

    /// The periods to choose from, in weeks.
    static let weekChoices = [1, 2, 3, 4, 6, 8, 12, 26]

    /// Right side of the row in the settings list: "Keine", "1 Person", "10 Personen".
    static func summary(count: Int) -> String {
        switch count {
        case 0: String(localized: "Keine")
        case 1: String(localized: "1 Person")
        default: String(localized: "\(count) Personen")
        }
    }

    /// "Enge Freunde (3)": the circle and how many people are in it, on one line so the picker value next to it keeps its room.
    static func circleTitle(_ circle: FriendCircle, count: Int) -> String {
        "\(FriendText.circleName(circle)) (\(count))"
    }

    /// The days to offer for a circle: the weeks above, plus the stored value when it is none of them (a restored file may hold one).
    static func choices(including current: Int) -> [Int] {
        var days = weekChoices.map { $0 * 7 }
        if !days.contains(current) { days.append(current); days.sort() }
        return days
    }

    var body: some View {
        @Bindable var settings = environment.settings
        let store = environment.friendsStore
        let friends = store.friends()
        Form {
            Section {
                circleRow(.close, days: $settings.friendCloseDays, count: count(of: .close, in: friends))
                circleRow(.friends, days: $settings.friendFriendsDays, count: count(of: .friends, in: friends))
                circleRow(.acquaintances, days: $settings.friendAcquaintancesDays, count: count(of: .acquaintances, in: friends))
            } header: {
                Text("Kreise").foregroundStyle(.secondaryText)
            } footer: {
                WrappingTextLabel.footnote("Nach einem Treffen oder Telefonat erinnert dich Tagwerk nach dem gewählten Zeitraum erneut. Für Nachrichten gilt ein Viertel dieser Zeit. Du kannst den Abstand für jede Person einzeln ändern.")
            }
            Section {
                WrappingToggle("Vorschlag im Tagesstart", isOn: $settings.friendMorningSuggestionEnabled)
                    .accessibilityIdentifier(AccessibilityID.Friends.settingsMorning)
                WrappingToggle("In der Abendroutine fragen", isOn: $settings.friendEveningQuestionEnabled)
                    .accessibilityIdentifier(AccessibilityID.Friends.settingsEvening)
                WrappingToggle("Vorschläge aus dem Kalender", isOn: $settings.friendCalendarSuggestionsEnabled)
                    .accessibilityIdentifier(AccessibilityID.Friends.settingsCalendar)
            } footer: {
                Text("Freunde, Verlauf und Notizen bleiben auf diesem iPhone und in deiner Sicherung. Die KI-Funktionen sehen sie nicht.")
                    .foregroundStyle(.secondaryText)
            }
            Section {
                Button(role: .destructive) { asksToDeleteAll = true } label: {
                    FormActionLabel("Alle Freunde löschen", systemImage: "trash", destructive: true)
                }
                .disabled(friends.isEmpty)
                .accessibilityIdentifier(AccessibilityID.Friends.settingsDeleteAll)
            }
        }
        .navigationTitle("Freunde")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .confirmationDialog("Alle Freunde löschen?", isPresented: $asksToDeleteAll, titleVisibility: .visible) {
            Button("Alle löschen", role: .destructive) { store.deleteAll(undo: environment.undo) }
                .accessibilityIdentifier(AccessibilityID.Friends.settingsDeleteAllConfirm)
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Verlauf und Notizen aller Personen werden gelöscht. Die Kontakte auf deinem iPhone bleiben unverändert.")
        }
    }

    private func count(of circle: FriendCircle, in friends: [FriendRecord]) -> Int {
        friends.filter { $0.circle == circle }.count
    }

    @ViewBuilder private func circleRow(_ circle: FriendCircle, days: Binding<Int>, count: Int) -> some View {
        FormChoiceRow(verbatim: Self.circleTitle(circle, count: count), selection: days,
                      options: Self.choices(including: days.wrappedValue), name: FriendText.intervalText(days:))
        .accessibilityIdentifier(AccessibilityID.Friends.settingsCircle(circle.rawValue))
        let interval = FriendLamp.restDays(kind: .wrote, rhythmDays: days.wrappedValue)
        AdaptiveValueRow {
            WrappingTextLabel(text: String(localized: "Nachricht"), style: .subheadline, color: UIColor(Color.secondaryText))
        } value: {
            WrappingTextLabel(text: FriendText.intervalText(days: interval), style: .subheadline, color: UIColor(Color.secondaryText),
                              compact: true)
        }
        .accessibilityElement(children: .combine)
    }
}
