import SwiftUI
import TagwerkCore

/// Einstellungen › Routinen (mockup GS·E, design §11): bedtime, evening checklist, morning reminder, "Planen" and the
/// consent for suggestions from a thought note.
struct RoutineSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var editing: ChecklistItem?
    @State private var isAdding = false

    var body: some View {
        @Bindable var settings = environment.settings
        let store = environment.routineStore
        let items = store.checklist()
        let reminding = Set(RoutineSchedule.reminderItems(items).map(\.id))
        let conflict = RoutineSchedule.quietHoursConflict(
            settings.quietHours, items: items, bedtimeMinutes: settings.bedtimeMinutes, eveningEnabled: settings.eveningRemindersEnabled,
            morningEnabled: settings.morningReminderEnabled, morningMinutes: settings.morningReminderMinutes,
            weekEnabled: settings.weekPlanningReminderEnabled, weekMinutes: settings.weekPlanningReminderMinutes)
        Form {
            if environment.modules.isEnabled(.books) {
                Section {
                    Toggle("Im Tagesabschluss zeigen", isOn: $settings.booksInEvening)
                } header: {
                    Text("Bücher").foregroundStyle(.secondaryText)
                }
            }
            Section {
                DatePicker("Zielschlafzeit", selection: $settings.bedtimeMinutes.asTime(), displayedComponents: .hourAndMinute)
                Toggle("Erinnerungen am Abend", isOn: $settings.eveningRemindersEnabled)
                if settings.eveningRemindersEnabled, environment.routineNotifications.authorization != .authorized {
                    RoutineNotificationHint()
                }
            } header: {
                Text("Tagesabschluss").foregroundStyle(.secondaryText)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Abgehakte Punkte erinnern an dem Abend nicht mehr. Tagwerk plant die Erinnerungen für die nächsten 3 Tage und füllt sie nach, sobald du die App öffnest.")
                    if conflict.evening { Text(Self.quietHoursNote) }
                }
                .foregroundStyle(.secondaryText)
            }

            Section {
                ForEach(items) { item in
                    Button { editing = item } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                if let detail = ChecklistText.settingsDetail(item, bedtime: settings.bedtimeMinutes, calendar: .tagwerk) {
                                    Text(detail).font(.caption).foregroundStyle(.secondaryText)
                                }
                            }
                            Spacer()
                            if settings.eveningRemindersEnabled, reminding.contains(item.id) {
                                Image(systemName: "bell").font(.caption).foregroundStyle(Color.secondaryText).accessibilityLabel("erinnert")
                            }
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                }
                .onDelete { offsets in
                    store.deleteItems(offsets.map { items[$0] }, undo: environment.undo)
                }
                .onMove { source, destination in
                    var ids = items.map(\.id)
                    ids.move(fromOffsets: source, toOffset: destination)
                    store.reorderItems(ids)
                }
                if items.isEmpty {
                    Button { store.adoptSuggestion() } label: {
                        FormActionLabel("Standard-Checkliste einfügen", systemImage: "checklist")
                    }
                }
                Button { isAdding = true } label: { FormActionLabel("Punkt hinzufügen", systemImage: "plus.circle") }
            } header: {
                Text("Abend-Checkliste").foregroundStyle(.secondaryText)
            } footer: {
                Text("\(Image(systemName: "bell")) erinnert zur Uhrzeit. Die Zeiten folgen der Schlafzeit. Höchstens vier Punkte erinnern; weitere stehen nur in der Liste.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                Toggle("Erinnerung", isOn: $settings.morningReminderEnabled)
                if settings.morningReminderEnabled {
                    DatePicker("Uhrzeit", selection: $settings.morningReminderMinutes.asTime(), displayedComponents: .hourAndMinute)
                    if Self.showsMorningNotificationHint(enabled: settings.morningReminderEnabled,
                                                         authorization: environment.routineNotifications.authorization) {
                        RoutineNotificationHint()
                    }
                }
                Toggle("Gewicht abfragen", isOn: $settings.morningWeightEnabled)
            } header: {
                Text("Tagesstart").foregroundStyle(.secondaryText)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Die Zeile „Gewicht“ im Tagesstart erinnert ans Wiegen, ohne eine eigene Mitteilung.")
                    if conflict.morning { Text(Self.quietHoursNote) }
                }
                .foregroundStyle(.secondaryText)
            }

            Section {
                Toggle("Erinnerung", isOn: $settings.weekPlanningReminderEnabled)
                if settings.weekPlanningReminderEnabled {
                    Picker("Wochentag", selection: $settings.weekPlanningReminderWeekday) {
                        let names = Calendar.tagwerk.standaloneWeekdaySymbols
                        ForEach(1...7, id: \.self) { weekday in Text(names[weekday - 1]).tag(weekday) }
                    }
                    DatePicker("Uhrzeit", selection: $settings.weekPlanningReminderMinutes.asTime(), displayedComponents: .hourAndMinute)
                    if environment.routineNotifications.authorization != .authorized { RoutineNotificationHint() }
                }
            } header: {
                Text("Wochenplanung").foregroundStyle(.secondaryText)
            } footer: {
                if conflict.week { Text(Self.quietHoursNote).foregroundStyle(.secondaryText) }
            }

            Section {
                Toggle("Rat des Tages", isOn: $settings.adviceEnabled)
                    .accessibilityIdentifier(AccessibilityID.Advice.enabled)
                if settings.adviceEnabled {
                    Toggle("Im Tagesstart anzeigen", isOn: $settings.adviceShowsInMorning)
                        .accessibilityIdentifier(AccessibilityID.Advice.showsInMorning)
                    Toggle("In Planen anzeigen", isOn: $settings.adviceShowsInPlan)
                        .accessibilityIdentifier(AccessibilityID.Advice.showsInPlan)
                    NavigationLink("Alle \(environment.advice.deck.count) Karten") { AdviceListPage(model: environment.advice) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier(AccessibilityID.Advice.allCards)
                }
            } header: {
                Text("Rat des Tages").foregroundStyle(.secondaryText)
            } footer: {
                Text(Self.adviceFooter(number: environment.advice.currentCard?.number, count: environment.advice.deck.count))
                    .foregroundStyle(.secondaryText)
            }

            Section {
                Toggle("Fokus heute", isOn: $settings.showsRoutinesInPlan)
            } header: {
                Text("Planen").foregroundStyle(.secondaryText)
            } footer: {
                Text("Zeigt offene Fokusaufgaben im heutigen Tagesplan.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                NavigationLink("Bible Study") { BibleStudySettingsView() }
                    .frame(minHeight: 44)
            } header: {
                Text("Zeit mit Gott").foregroundStyle(.secondaryText)
            } footer: {
                Text("Wo „Bible Study starten“ steht und wann Tagwerk daran erinnert. Das Tagebuch steht im Tagesabschluss.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                NavigationLink("Gewohnheiten bearbeiten") { HabitListView(model: environment.habits) }
            } header: {
                Text("Gewohnheiten").foregroundStyle(.secondaryText)
            }

            Section {
                Toggle("Notizen an ChatGPT senden", isOn: $settings.noteSuggestionConsent)
                    .disabled(!environment.ai.isSignedIn)
            } header: {
                Text("Brain Dump").foregroundStyle(.secondaryText)
            } footer: {
                if environment.ai.isSignedIn {
                    Text("Für Vorschläge sendet Tagwerk den Text der jeweiligen Brain-Dump-Notiz sowie deine offenen Aufgaben und Termine der nächsten 7 Tage (Titel, Fälligkeit, Zeit) an ChatGPT (OpenAI), und nur, wenn du bei der Notiz auf „Vorschläge holen“ tippst. Dankbarkeit, Dream Log, Gewohnheiten, Wochenreflexion, Daten aus Health und frühere Notizen werden nie gesendet.")
                        .foregroundStyle(.secondaryText)
                } else {
                    Text("Melde dich unter Einstellungen › KI bei ChatGPT an, um Vorschläge aus einer Notiz zu holen.")
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("Routinen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !items.isEmpty { EditButton() } }
        .sheet(item: $editing) { item in
            ChecklistItemSheet(store: store, bedtimeMinutes: settings.bedtimeMinutes, item: item, isNew: false)
        }
        .sheet(isPresented: $isAdding) {
            let offset = reminding.count < RoutineSchedule.maximumReminders ? 30 : nil
            let order = min(items.last?.order ?? -1, Int.max - 1) + 1
            ChecklistItemSheet(store: store, bedtimeMinutes: settings.bedtimeMinutes,
                               item: ChecklistItem(title: "", order: order, offsetMinutes: offset), isNew: true)
        }
        .task {
            await environment.ai.refreshAccount()
            // Reads the permission; the hint above follows it.
            await environment.routineNotifications.reschedule()
        }
    }

    static func showsMorningNotificationHint(enabled: Bool, authorization: NotificationAuthorization) -> Bool {
        enabled && authorization != .authorized
    }

    /// "Jeden Tag eine Karte von Carnegie, Clear oder Greene in fester Reihenfolge. Heute: Karte 7 von 30."; without a card (the deck
    /// could not be loaded) only the first sentence.
    static func adviceFooter(number: Int?, count: Int) -> String {
        let intro = String(localized: "Jeden Tag eine Karte von Carnegie, Clear oder Greene in fester Reihenfolge.")
        guard let number else { return intro }
        return intro + " " + String(localized: "Heute: Karte \(number) von \(count).")
    }

    /// Routine reminders are exempt from the quiet hours; the hint says so where one of them falls into the window.
    private static var quietHoursNote: String {
        String(localized: "Eine dieser Erinnerungen liegt in den Ruhezeiten. Routine-Erinnerungen kommen trotzdem.")
    }
}

extension RoutineStore {
    func deleteItems(_ items: [ChecklistItem], undo: UndoCenter) {
        guard !items.isEmpty else { return }
        for item in items { deleteItem(item.id) }
        undo.showDeletion(items.map(\.title).joined(separator: ", ")) { [self, weak undo] in
            let withoutReminder = restoreItems(items)
            guard !withoutReminder.isEmpty else { return }
            var notice = UndoCenter.Notice(title: withoutReminder.map(\.title).joined(separator: ", "), action: {})
            notice.caption = "Ohne Erinnerung wiederhergestellt – alle vier Plätze sind belegt"
            notice.symbol = "bell.slash.fill"
            notice.titleLineLimit = nil
            notice.showsAction = false
            undo?.show(notice)
        }
    }
}

/// One checklist point: name, and an optional reminder some minutes before bedtime.
struct ChecklistItemSheet: View {
    let store: RoutineStore
    let bedtimeMinutes: Int
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var item: ChecklistItem
    @State private var remindsMe: Bool
    @State private var refused = false

    init(store: RoutineStore, bedtimeMinutes: Int, item: ChecklistItem, isNew: Bool) {
        self.store = store
        self.bedtimeMinutes = bedtimeMinutes
        self.isNew = isNew
        _item = State(initialValue: item)
        _remindsMe = State(initialValue: item.offsetMinutes != nil)
    }

    private var otherReminders: Int {
        store.checklist().filter { $0.id != item.id && $0.offsetMinutes != nil }.count
    }

    private var reminderTime: String {
        let minutes = RoutineSchedule.anchorMinutes(bedtimeMinutes: bedtimeMinutes, offsetMinutes: item.offsetMinutes ?? 30)
        return DateText.time(minutes: minutes, calendar: .tagwerk)
    }

    private var canRemind: Bool { remindsMe || otherReminders < RoutineSchedule.maximumReminders }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        WrappingTextLabel(text: String(localized: "Name"), style: .subheadline, bold: true)
                            .accessibilityHidden(true)
                        WrappingFieldPrompt("Z. B. Tasche packen", isEmpty: item.title.isEmpty) {
                            TextField("", text: $item.title)
                                .onChange(of: item.title) { _, value in
                                    if value.count > RoutineSchedule.titleLimit {
                                        item.title = String(value.prefix(RoutineSchedule.titleLimit))
                                    }
                                }
                        }
                        .accessibilityLabel("Name")
                    }
                }
                Section {
                    Toggle(isOn: $remindsMe) {
                        VStack(alignment: .leading, spacing: 4) {
                            WrappingTextLabel(text: String(localized: "Erinnerung"))
                            if remindsMe {
                                WrappingTextLabel(text: reminderTime, style: .title3, bold: true)
                            }
                        }
                    }
                    .accessibilityLabel("Erinnerung")
                    .accessibilityHint(remindsMe ? reminderTime : "")
                    .disabled(!canRemind)
                    if remindsMe {
                        ValueStepper("Vor der Schlafzeit",
                                     value: Binding(get: { item.offsetMinutes ?? 30 }, set: { item.offsetMinutes = $0 }),
                                     in: RoutineSchedule.offsetRange, step: RoutineSchedule.offsetStep, kind: .durationMinutes,
                                     unit: "min") { String(localized: "\($0) min") }
                    }
                } footer: {
                    if !canRemind {
                        WrappingTextLabel.footnote("Höchstens vier Punkte erinnern. Schalte bei einem anderen Punkt die Erinnerung aus.")
                    } else if refused {
                        WrappingTextLabel.footnote("Der Punkt konnte nicht gespeichert werden.")
                    } else if remindsMe {
                        WrappingTextLabel.footnote("Schlafzeit \(DateText.time(minutes: bedtimeMinutes, calendar: .tagwerk))")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isNew ? "Neuer Punkt" : "Punkt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done, action: save)
                        .disabled(item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: remindsMe) { _, reminds in
                item.offsetMinutes = reminds ? (item.offsetMinutes ?? 30) : nil
            }
        }
        .formSheetPresentation()
    }

    private func save() {
        if store.saveItem(item) { dismiss() } else { refused = true }
    }
}

/// Both routine settings pages request the same permission and reschedule the same reminders.
struct RoutineNotificationHint: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL

    var body: some View {
        let canRequest = environment.routineNotifications.authorization == .notDetermined
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "bell.slash").foregroundStyle(.secondaryText).accessibilityHidden(true)
                WrappingTextLabel.footnote("Mitteilungen sind für Tagwerk nicht erlaubt.")
            }
            WrappingActionButton(title: canRequest ? String(localized: "Mitteilungen erlauben")
                                                  : String(localized: "Mitteilungen in den Einstellungen")) {
                if canRequest {
                    Task {
                        await environment.notifications.requestAuthorization()
                        await environment.routineNotifications.reschedule()
                    }
                } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    openURL(url)
                }
            }
            .frame(minHeight: 44, alignment: .leading)
        }
    }
}
