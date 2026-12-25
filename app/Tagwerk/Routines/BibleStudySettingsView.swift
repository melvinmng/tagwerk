import SwiftUI
import TagwerkCore

/// Einstellungen › Routinen › Bible Study (BS6c, BE2b): where "Bible Study starten" is offered and the reminder times with their
/// weekdays, like the alarms of the clock app.
struct BibleStudySettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @State private var editing: BibleStudyReminderTime?
    @State private var isAdding = false

    var body: some View {
        @Bindable var settings = environment.settings
        let times = settings.bibleStudyReminderTimes
        Form {
            Section {
                FormChoiceRow(title: "Bible Study anbieten", selection: $settings.bibleStudyOffer,
                              options: BibleStudyOffer.allCases) { offer in
                    switch offer {
                    case .evening: String(localized: "Im Tagesabschluss")
                    case .morning: String(localized: "Im Tagesstart")
                    case .both: String(localized: "In beiden")
                    case .never: String(localized: "Nirgends")
                    }
                }
            } footer: {
                Text("Wo die Zeile „Bible Study starten“ in den Routinen steht. Das Tagebuch steht im Tagesabschluss.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                Toggle("Erinnerung", isOn: reminderBinding)
                if settings.bibleStudyReminderEnabled, environment.routineNotifications.authorization != .authorized { RoutineNotificationHint() }
            } footer: {
                Text("Übernommene Zeiten ändern sich nicht von selbst. Entfällt an Tagen mit abgeschlossener Sitzung. Tagwerk plant die Erinnerung für die nächsten 3 Tage und füllt sie nach, sobald du die App öffnest.")
                    .foregroundStyle(.secondaryText)
            }

            suggestionSection

            if settings.bibleStudyReminderEnabled {
                Section {
                    ForEach(times) { time in
                        Button { editing = time } label: {
                            HStack {
                                Text(BibleStudyReminderTimes.summary(time, locale: locale))
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .tint(.primary)
                    }
                    Button { isAdding = true } label: { Label("Zeit hinzufügen", systemImage: "plus.circle") }
                        .frame(minHeight: 44, alignment: .leading)
                        .disabled(times.flatMap(\.weekdays).count >= 7)
                } header: {
                    Text("Zeiten").foregroundStyle(.secondaryText)
                }

                Section {
                    Toggle("Stelle in der Mitteilung zeigen", isOn: $settings.bibleStudyReminderShowsPassage)
                } footer: {
                    Text("Die Mitteilung nennt Buch und nächsten Vers, zum Beispiel „Weiter in Römer ab 3,27“. Mit einem Leseplan nennt sie dessen nächsten Abschnitt. Sie steht auch auf dem Sperrbildschirm. Ausgeschaltet heißt es nur „Zeit für Bible Study.“")
                        .foregroundStyle(.secondaryText)
                }
            }

        }
        .navigationTitle("Bible Study")
        .opaqueNavigationBar()
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { time in
            BibleStudyTimeSheet(time: time, isNew: false)
        }
        .sheet(isPresented: $isAdding) {
            // A new time starts with the weekdays no other time uses; the first is 07:00 on every free day.
            let taken = BibleStudyReminderTimes.takenWeekdays(for: BibleStudyReminderTime(minutes: 0, weekdays: []), in: times)
            BibleStudyTimeSheet(time: BibleStudyReminderTime(minutes: 420, weekdays: Set(1...7).subtracting(taken)), isNew: true)
        }
        .task { await environment.routineNotifications.reschedule() }
    }

    /// "Vorschlag aus deinen Sitzungen" (BE1c): the learned time with its reason, to take over or to push away for four weeks.
    @ViewBuilder
    private var suggestionSection: some View {
        let suggestions = environment.bibleStudySuggestions()
        if !suggestions.isEmpty {
            Section {
                ForEach(suggestions, id: \.key) { suggestion in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(BibleStudySuggestionText.title(suggestion, locale: locale)).font(.body.weight(.semibold))
                        Text(BibleStudySuggestionText.reason(suggestion, locale: locale)).font(.footnote).foregroundStyle(.secondaryText)
                        WrappingRowLayout(spacing: 8) {
                            Button("Nicht jetzt") { environment.snoozeBibleStudySuggestion() }
                                .buttonStyle(.bordered)
                                .frame(minHeight: 44)
                            Button("Übernehmen") { Task { await environment.adoptBibleStudySuggestion(suggestion) } }
                                .buttonStyle(.borderedProminent)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("bibleStudy.suggestion.adopt")
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Vorschlag aus deinen Sitzungen").foregroundStyle(.secondaryText)
            }
        }
    }

    /// Switching on asks for the permission when it was not asked yet; the first time is 06:45 on every day.
    private var reminderBinding: Binding<Bool> {
        Binding(get: { environment.settings.bibleStudyReminderEnabled }, set: { isOn in
            environment.settings.bibleStudyReminderEnabled = isOn
            guard isOn else { return }
            if environment.settings.bibleStudyReminderTimes.isEmpty {
                environment.settings.bibleStudyReminderTimes = [BibleStudyReminderTime(minutes: 405, weekdays: Set(1...7))]
            }
            Task {
                if environment.routineNotifications.authorization == .notDetermined { await environment.notifications.requestAuthorization() }
                await environment.routineNotifications.reschedule()
            }
        })
    }
}

extension AppSettings {
    /// Restore the saved time, not unsaved changes in the picker. Later weekday assignments keep their place.
    @MainActor
    func removeBibleStudyTime(_ id: UUID, undo: UndoCenter, locale: Locale) {
        var times = bibleStudyReminderTimes
        guard let index = times.firstIndex(where: { $0.id == id }) else { return }
        let removed = times.remove(at: index)
        bibleStudyReminderTimes = times
        undo.showDeletion(BibleStudyReminderTimes.summary(removed, locale: locale)) { [weak self] in
            guard let self else { return }
            var current = bibleStudyReminderTimes
            guard !current.contains(where: { $0.id == id }) else { return }
            var restored = removed
            restored.weekdays.subtract(BibleStudyReminderTimes.takenWeekdays(for: removed, in: current))
            guard !restored.weekdays.isEmpty else { return }
            current.insert(restored, at: min(index, current.count))
            bibleStudyReminderTimes = current
        }
    }
}

/// One reminder time: the clock time in steps of five minutes and the weekdays. Days that another time uses are greyed out.
struct BibleStudyTimeSheet: View {
    let isNew: Bool
    /// The days are the user's own choice (the sheet of a learned suggestion): they are taken from the times that hold them now
    /// instead of being greyed out, and confirming switches the reminder on.
    let takesOverDays: Bool
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var time: BibleStudyReminderTime

    init(time: BibleStudyReminderTime, isNew: Bool, takesOverDays: Bool = false) {
        self.isNew = isNew
        self.takesOverDays = takesOverDays
        _time = State(initialValue: time)
    }

    var body: some View {
        let others = environment.settings.bibleStudyReminderTimes
        let taken = takesOverDays ? [] : BibleStudyReminderTimes.takenWeekdays(for: time, in: others)
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 0) {
                        Picker("Stunde", selection: Binding(get: { time.minutes / 60 }, set: { time.minutes = $0 * 60 + time.minutes % 60 })) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                        }
                        .pickerStyle(.wheel)
                        Picker("Minute", selection: Binding(get: { time.minutes % 60 / 5 * 5 }, set: { time.minutes = time.minutes / 60 * 60 + $0 })) {
                            ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                        }
                        .pickerStyle(.wheel)
                    }
                    .frame(height: 120)
                }
                Section {
                    weekdayButtons(taken: taken)
                } header: {
                    Text("An diesen Tagen").foregroundStyle(.secondaryText)
                } footer: {
                    if let note = BibleStudyReminderText.takenNote(taken: taken, others: others, own: time, locale: locale) { Text(note).foregroundStyle(.secondaryText) }
                }
                if !isNew {
                    Section {
                        Button("Zeit löschen", role: .destructive) {
                            environment.settings.removeBibleStudyTime(time.id, undo: environment.undo, locale: locale)
                            dismiss()
                        }
                        .frame(minHeight: 44, alignment: .leading)
                    }
                }
            }
            .navigationTitle("Zeit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done) {
                        environment.settings.bibleStudyReminderTimes = BibleStudyReminderTimes.saving(time, into: others)
                        if takesOverDays {
                            environment.settings.bibleStudyReminderEnabled = true
                            Task {
                                if environment.routineNotifications.authorization == .notDetermined { await environment.notifications.requestAuthorization() }
                                await environment.routineNotifications.reschedule()
                            }
                        }
                        dismiss()
                    }
                    .disabled(time.weekdays.subtracting(taken).isEmpty)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func weekdayButtons(taken: Set<Int>) -> some View {
        WeekdayStrip(calendar: WeekdayStrip.mondayFirst, selected: time.weekdays.subtracting(taken),
                     unavailable: taken, identifierPrefix: "bibleStudy.reminder.weekday") { weekday in
            if time.weekdays.contains(weekday) { time.weekdays.remove(weekday) } else { time.weekdays.insert(weekday) }
        }
    }
}

/// Texts of the settings page as static functions, so they can be tested.
enum BibleStudyReminderText {
    /// "Mo–Fr sind schon bei 06:45 vergeben und hier nicht wählbar."; `nil` while no other time holds a weekday.
    static func takenNote(taken: Set<Int>, others: [BibleStudyReminderTime], own: BibleStudyReminderTime, locale: Locale) -> String? {
        let parts = others.filter { $0.id != own.id && !$0.weekdays.isEmpty }.map { other -> String in
            let days = weekdayList(other.weekdays, locale: locale)
            let clock = BibleStudyReminderTimes.clock(other.minutes, locale: locale)
            return other.weekdays.count == 1
                ? String(localized: "\(days) ist schon bei \(clock) vergeben und hier nicht wählbar.")
                : String(localized: "\(days) sind schon bei \(clock) vergeben und hier nicht wählbar.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// "Mo–Fr", "Sa und So", "Mo, Mi und Fr": runs of three or more days are written as a range.
    static func weekdayList(_ weekdays: Set<Int>, locale: Locale) -> String {
        let names = BibleStudyReminderTimes.weekdayNames(Set(1...7), locale: locale)
        let flags = BibleStudyReminderTimes.weekdaysFromMonday.map { weekdays.contains($0) }
        var items: [String] = []
        var index = 0
        while index < flags.count {
            guard flags[index] else { index += 1; continue }
            var end = index
            while end + 1 < flags.count, flags[end + 1] { end += 1 }
            if end - index >= 2 {
                items.append("\(names[index])–\(names[end])")
            } else {
                items.append(contentsOf: names[index...end])
            }
            index = end + 1
        }
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " " + String(localized: "und") + " " + items[items.count - 1]
    }
}
