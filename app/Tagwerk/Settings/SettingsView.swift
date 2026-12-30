import HealthBridge
import RemindersKit
import SwiftUI
import TagwerkCore

/// The "Einstellungen" tab (mockup 5).
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var calendars: [ListInfo] = []
    @State private var reminderLists: [ListInfo] = []
    @State private var accessRevision = 0
    @State private var healthAccess: HealthAccess = .notDetermined
    @State private var stepsAccess: StepsAccess = .asked
    @State private var searchText = ""

    var body: some View {
        let settings = environment.settings
        NavigationStack(path: Bindable(environment).settingsPath) {
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    if isShowingSearchResults {
                        // The list is not part of the screen while hits are shown: only the hits are read, audited and focused.
                        SettingsSearchResults(query: searchText) { hit in
                            AppTelemetry.client.record(.searchSettings)
                            searchText = ""
                            environment.openSettings(hit.target)
                        }
                    } else {
                        settingsForm
                    }
                }
                .adaptiveListSearch(text: $searchText, prompt: Text("Einstellungen durchsuchen"))
                .opaqueNavigationBar()
                .scrollEdgeEffectStyle(.hard, for: .top)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: environment.settingsScrollTarget, initial: true) { _, anchor in
                    guard let anchor else { return }
                    switch anchor {
                    case .planning, .lunch, .buffer: expanded = .planning
                    case .github, .jira, .access: expanded = .sources
                    case .notifications, .waitingFollowUp: expanded = .notifications
                    case .setup: expanded = nil
                    }
                    // The list is laid out again after the search closes; scrolling right away misses the row.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation { proxy.scrollTo(anchor, anchor: .top) }
                        environment.settingsScrollTarget = nil
                    }
                }
                .navigationTitle("Einstellungen")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: SettingsDestination.self) { destination in
                    destinationView(destination)
                        .onAppear { recordEntry(destination) }
                        .navigationBarTitleDisplayMode(.inline)
                        .opaqueNavigationBar()
                        .onChange(of: scenePhase, initial: true) { _, phase in
                            // Also reload after granting access in the system settings.
                            guard phase == .active else { return }
                            switch destination {
                            case .deadlineCalendars, .calendars, .reminderLists: loadSources()
                            default: break
                            }
                        }
                }
                .assistantToolbarButton { .settings }
                .task {
                    loadSources()
                    await environment.ai.refreshAccount()
                    await environment.notifications.refreshAuthorization()
                    healthAccess = await environment.health.access()
                    stepsAccess = await environment.health.stepsAccess()
                }
                .onChange(of: settings.selectedReminderListIDs) { _, _ in
                    Task { await environment.taskList.reload() }
                }
            }
        }
        // Keep the original notice and its timer when switching tabs, but reserve space above the tab bar.
        .undoCapsuleHost(.sheet)
    }

    private var settingsForm: some View {
        let settings = environment.settings
        return Form {
            area(.planning, "Planung und Zeiten", icon: "calendar", detail: "Arbeitszeit, Tagesplaner und Pausen")
            if expanded == .planning { planningRows }
            area(.sources, "Quellen und Zugriff", icon: "rectangle.connected.to.line.below", detail: "Kalender, Listen, Remote und Berechtigungen")
            if expanded == .sources { sourcesRows }
            area(.modules, "Routinen und Module", icon: "square.grid.2x2", detail: "KI, Erfassen, Routinen und Plugins")
            if expanded == .modules { modulesRows }
            area(.notifications, "Benachrichtigungen", icon: "bell", detail: "Erinnerungen und Ruhezeiten")
            if expanded == .notifications { notificationsRows }
            Section {
                NavigationLink(value: SettingsDestination.backup) {
                    LabeledContent("Datensicherung") {
                        Text(verbatim: BackupSettingsView.lastBackupText(settings.lastAutoBackupAt))
                            .foregroundStyle(.secondaryText)
                    }
                }
                NavigationLink(value: SettingsDestination.languages) {
                    LabeledContent("Sprachen") {
                        Text(verbatim: LanguageSettingsText.summary(settings.contentLanguages))
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
            Section {
                NavigationLink(value: SettingsDestination.privacy) {
                    Label("Datenschutz", systemImage: "hand.raised")
                }
                PrivacyPolicyLink()
                Button("Einrichtung erneut starten") { environment.restartSetup() }
                    .id(SettingsAnchor.setup)
            }
        }
    }

    private enum Area { case planning, sources, modules, notifications }
    @State private var expanded: Area?

    private func area(_ key: Area, _ title: LocalizedStringKey, icon: String, detail: LocalizedStringKey) -> some View {
        Button {
            withAnimation { expanded = expanded == key ? nil : key }
        } label: {
            HStack {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon)
                        .frame(minWidth: 36, minHeight: 36)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        Image(systemName: expanded == key ? "chevron.up" : "chevron.down")
                            .font(.footnote.bold())
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .accessibilityHidden(true)
                    }
                    Text(detail).font(.caption).foregroundStyle(.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityValue(expanded == key ? Text("Aufgeklappt") : Text("Eingeklappt"))
    }

    @ViewBuilder private var planningRows: some View {
        @Bindable var settings = environment.settings
        PlanningSettingsSection(calendars: $calendars)
            .id(SettingsAnchor.planning)

        Section {
            DatePicker("Beginn", selection: time($settings.lunchStartMinutes), displayedComponents: .hourAndMinute)
                .id(SettingsAnchor.lunch)
            ValueStepper("Dauer", value: $settings.lunchDurationMinutes, in: 0...180, step: 15, kind: .durationMinutes,
                         unit: "min", display: ValueStepper.minutesText)
        } header: {
            Text("Mittagspause")
                .foregroundStyle(.secondaryText)
        }

        Section {
            ValueStepper("Puffer", value: $settings.bufferMinutes, in: 0...60, step: 5, kind: .durationMinutes,
                         unit: "min", display: ValueStepper.minutesText)
                .id(SettingsAnchor.buffer)
        } footer: {
            Text("Abstand zwischen Terminen und eingeplanten Aufgaben.")
                .foregroundStyle(.secondaryText)
        }
    }

    @ViewBuilder private var sourcesRows: some View {
        @Bindable var settings = environment.settings
        Section {
            NavigationLink(value: SettingsDestination.calendars) {
                LabeledContent("Kalender") {
                    Text(verbatim: summary(settings.selectedCalendarIDs, all: calendars,
                        fallback: CalendarSelection.defaultSelected(calendars)))
                        .foregroundStyle(.secondaryText)
                }
            }
            NavigationLink(value: SettingsDestination.reminderLists) {
                LabeledContent("Erinnerungslisten") {
                    Text(verbatim: ReminderListSummary.text(selected: settings.selectedReminderListIDs, lists: reminderLists,
                        shopping: settings.shoppingListID))
                        .foregroundStyle(.secondaryText)
                }
            }
            NavigationLink(value: SettingsDestination.shopping) {
                LabeledContent("Einkaufsliste") {
                    Text(verbatim: shoppingListSummary).foregroundStyle(.secondaryText)
                }
            }
        } header: {
            Text("Quellen")
                .foregroundStyle(.secondaryText)
        }

        GitHubSettingsSection()
            .id(SettingsAnchor.github)
        JiraSettingsSection()
            .id(SettingsAnchor.jira)
        if environment.isGitHubActive, environment.jira.provider != nil {
            Section {
                NavigationLink("Remote-Kontakte") { RemoteContactLinksPage() }
            }
        }

        Section {
            accessRow("Erinnerungen", state: environment.gateway.accessState) {
                _ = try? await environment.gateway.requestAccess()
            }
            .id(SettingsAnchor.access)
            accessRow("Kalender", state: environment.gateway.calendarAccessState) {
                _ = try? await environment.gateway.requestCalendarAccess()
            }
            accessRow("Benachrichtigungen", state: notificationAccess,
                      settingsURL: UIApplication.openNotificationSettingsURLString) {
                await environment.notifications.requestAuthorization()
            }
            healthRow
            stepsRow
        } header: {
            Text("Zugriff")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text(healthFooter)
                .foregroundStyle(.secondaryText)
        }
        .id(accessRevision)
    }

    @ViewBuilder private var modulesRows: some View {
        @Bindable var settings = environment.settings
        Section {
            NavigationLink(value: SettingsDestination.modules) {
                LabeledContent("Module verwalten") {
                    Text(verbatim: String(localized: "\(environment.modules.enabledCount) von \(AppModule.allCases.count)"))
                        .foregroundStyle(.secondaryText)
                }
            }
        }

        Section {
            NavigationLink(value: SettingsDestination.ai) {
                LabeledContent("KI") { Text(verbatim: aiSummary).foregroundStyle(.secondaryText) }
            }
        }

        if environment.modules.isEnabled(.capture) {
            Section {
                NavigationLink(value: SettingsDestination.capture) {
                    LabeledContent("Erfassen") {
                        Text(verbatim: IntakeFormat.goalSummary(
                            kcal: settings.goalKilocalories, waterMilliliters: settings.goalWaterMilliliters,
                            workoutMinutesPerWeek: settings.goalWorkoutMinutesPerWeek))
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
        }

        Section {
            NavigationLink(value: SettingsDestination.routines) {
                LabeledContent("Routinen") {
                    Text(verbatim: DateText.time(minutes: settings.bedtimeMinutes, calendar: .tagwerk))
                        .foregroundStyle(.secondaryText)
                }
            }
            if environment.modules.isEnabled(.friends) {
                NavigationLink(value: SettingsDestination.friends) {
                    LabeledContent("Freunde") {
                        Text(verbatim: FriendsSettingsView.summary(count: environment.friendsStore.friends().count))
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
            if environment.modules.isEnabled(.notes) {
                NavigationLink(value: SettingsDestination.notes) {
                    LabeledContent("Notizen") {
                        Text(verbatim: NotesSettingsView.sortName(settings.noteSortOrder)).foregroundStyle(.secondaryText)
                    }
                }
            }
            NavigationLink(value: SettingsDestination.finance) {
                LabeledContent("Finanzen") {
                    Text(verbatim: FinanceSettingsView.summary(enabled: settings.financeEnabled))
                        .foregroundStyle(.secondaryText)
                }
            }
            NavigationLink(value: SettingsDestination.focus) {
                LabeledContent("Fokus-Timer") {
                    Text(verbatim: FocusTimerText.settingsSummary(settings.focusTimerSettings))
                        .foregroundStyle(.secondaryText)
                }
            }
            NavigationLink(value: SettingsDestination.siri) {
                LabeledContent("Siri & Kurzbefehle") {
                    Text(verbatim: String(localized: "\(SiriPhraseCatalog.shortcutCount) Kurzbefehle"))
                        .foregroundStyle(.secondaryText)
                }
            }
        }
    }

    @ViewBuilder private var notificationsRows: some View {
        @Bindable var settings = environment.settings
        Section {
            NavigationLink(value: SettingsDestination.reminderDefaults) {
                LabeledContent("Standard-Erinnerungen") {
                    Text(verbatim: ReminderText.summary(settings.reminderDefaults.offsets(for: .localTask, isAllDay: false),
                        subject: .task, locale: .current, calendar: .tagwerk))
                        .foregroundStyle(.secondaryText)
                }
            }
            Toggle("GitHub-Issues", isOn: $settings.githubTaskNotifications)
                .id(SettingsAnchor.notifications)
            Toggle("Jira-Vorgänge", isOn: $settings.jiraTaskNotifications)
            Toggle("Erinnerungen", isOn: $settings.reminderTaskNotifications)
            Toggle("Lokale Aufgaben", isOn: $settings.localTaskNotifications)
            Toggle("Deadline-Termine", isOn: $settings.deadlineCalendarNotifications)
            Toggle("Wiedervorlagen", isOn: $settings.waitingFollowUpNotifications)
                .accessibilityIdentifier(AccessibilityID.SettingsWaiting.followUpSwitch)
            Picker("Nachfassen vorausgewählt", selection: $settings.waitingDefaultChoice) {
                ForEach(WaitingDefaultFollowUp.options, id: \.self) { days in
                    Text(WaitingDefaultFollowUp.title(days: days)).tag(days)
                }
            }
            .id(SettingsAnchor.waitingFollowUp)
            .accessibilityIdentifier(AccessibilityID.SettingsWaiting.defaultFollowUp)
            NavigationLink(value: SettingsDestination.quietHours) {
                LabeledContent("Ruhezeiten") {
                    Text(verbatim: QuietHoursSettingsView.summary(settings)).foregroundStyle(.secondaryText)
                }
            }
        } header: {
            Text("Benachrichtigungen")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text(notificationFooter)
                .foregroundStyle(.secondaryText)
        }
    }

    private var isShowingSearchResults: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func recordEntry(_ destination: SettingsDestination) {
        switch destination {
        case .modules: AppTelemetry.client.record(.settingsModules)
        case .languages: AppTelemetry.client.record(.settingsLanguage)
        case .workSchedule: AppTelemetry.client.record(.settingsSchedule)
        case .reminderDefaults: AppTelemetry.client.record(.settingsReminders)
        case .quietHours: AppTelemetry.client.record(.settingsQuiet)
        case .dayPlanner: AppTelemetry.client.record(.settingsPlanner)
        case .siri: AppTelemetry.client.record(.settingsShortcuts)
        case .backup: AppTelemetry.client.record(.settingsBackup)
        default: break
        }
    }

    @ViewBuilder
    private func destinationView(_ destination: SettingsDestination) -> some View {
        switch destination {
        case .privacy: PrivacySettingsView()
        case .telemetry: TelemetrySettingsView()
        case .modules: ModulesSettingsView()
        case .languages: LanguageSettingsView()
        case .ai: AISettingsView()
        case .aiVoice: VoiceSettingsView()
        case .aiPrivacy: AIPrivacyView()
        case .capture: CaptureSettingsView()
        case .shopping: ShoppingSettingsView()
        case .siri: SiriShortcutsSettingsView()
        case .workSchedule: WorkScheduleSettingsView()
        case .deadlineCalendars: DeviceSourcesView(kind: .deadlineCalendars, items: $calendars)
        case .travel: TravelSettingsView()
        case .mergeRules: MergeRulesView(model: environment.planning)
        case .calendarDiagnostics: CalendarDiagnosticsView(model: environment.planning)
        case .calendars: DeviceSourcesView(kind: .calendars, items: $calendars)
        case .reminderLists: DeviceSourcesView(kind: .reminders, items: $reminderLists)
        case .githubProjects: GitHubProjectsPage()
        case .routines: RoutineSettingsView()
        case .bibleStudy: BibleStudySettingsView()
        case .habits: HabitListView(model: environment.habits)
        case .notes: NotesSettingsView()
        case .backup: BackupSettingsView()
        case .focus: FocusSettingsView()
        case .reminderDefaults: ReminderDefaultsView()
        case .quietHours: QuietHoursSettingsView()
        case .friends: FriendsSettingsView()
        case .dayPlanner: DayPlannerSettingsView()
        case .finance: FinanceSettingsView()
        }
    }

    /// Right side of the "KI" row, from stored state only; opening the settings loads nothing (§8.4).
    private var aiSummary: String {
        let ai = environment.ai
        guard ai.isSignedIn else { return String(localized: "nicht angemeldet") }
        guard let slug = ai.selectedModelSlug else { return String(localized: "Automatisch") }
        return ai.models.first { $0.slug == slug }?.displayName ?? slug
    }

    /// Notification permission in the terms of the other access rows.
    private var notificationAccess: AccessState {
        switch environment.notifications.authorization {
        case .authorized: .fullAccess
        case .notDetermined: .notDetermined
        case .denied: .denied
        }
    }

    private var notificationFooter: String {
        switch environment.notifications.authorization {
        case .authorized:
            String(localized: "Die Standard-Erinnerungen legen fest, wann Tagwerk an Aufgaben und Deadline-Termine der eingeschalteten Quellen erinnert. Einzelne Aufgaben und Deadlines lassen sich abweichend einstellen. Deadline-Termine sind Termine aus Deadline-Kalendern und als Deadline markierte Termine.")
        case .notDetermined:
            String(localized: "Benachrichtigungen sind noch nicht erlaubt. Erlaube sie unten unter „Zugriff“.")
        case .denied:
            String(localized: "Benachrichtigungen sind in iOS ausgeschaltet. Schalte sie unten unter „Zugriff“ wieder ein.")
        }
    }

    /// The "Health" access row; only write access is visible (iOS hides denied reading).
    @ViewBuilder
    private var healthRow: some View {
        AdaptiveValueRow {
            Text("Health").accessibilityIdentifier(AccessibilityID.SettingsAccess.health)
        } value: {
            switch healthAccess {
            case .unavailable:
                Text("nicht verfügbar").foregroundStyle(.secondaryText)
            case .notDetermined:
                Button("Verbinden") {
                    Task {
                        await environment.capture.connectHealth()
                        healthAccess = await environment.health.access()
                        stepsAccess = await environment.health.stepsAccess()
                    }
                }
            case .authorized:
                Text("verbunden").foregroundStyle(.secondaryText)
            case .partial:
                Button("teilweise · Health öffnen") { openHealth() }
            case .denied:
                Button("Health öffnen") { openHealth() }
            }
        }
    }

    /// "Schritte" while the step sheet was never shown; it asks for steps only and leaves the other Health access alone.
    /// Before Health is connected at all, the "Verbinden" button above asks for everything in one sheet.
    @ViewBuilder
    private var stepsRow: some View {
        if stepsAccess == .notAsked, healthAccess.wasAsked {
            AdaptiveValueRow {
                Text("Schritte")
            } value: {
                Button("Schritte erlauben") {
                    Task {
                        await environment.capture.connectSteps()
                        stepsAccess = await environment.health.stepsAccess()
                    }
                }
            }
        }
    }

    private var healthFooter: String {
        switch healthAccess {
        case .partial(let kinds):
            String(localized: "Nicht nach Health geschrieben werden: \(kinds.map(\.displayName).joined(separator: ", ")). Deine Einträge bleiben in Tagwerk.")
        case .denied:
            String(localized: "Tagwerk darf nicht nach Health schreiben. Deine Einträge bleiben in Tagwerk. Ändern kannst du das in der App „Health“ unter Profil › Apps › Tagwerk.")
        default:
            String(localized: "Tagwerk schreibt Mahlzeiten, Wasser und Trainings nach Health und liest Trainings und Schritte. Ob das Lesen erlaubt ist, zeigt iOS nicht an: Fehlen Trainings der Apple Watch oder steht bei den Schritten nur „–“, prüfe den Zugriff in der App „Health“ unter Profil › Apps › Tagwerk.")
        }
    }

    private func openHealth() {
        if let url = URL(string: "x-apple-health://") { openURL(url) }
    }

    private func loadSources() {
        calendars = environment.gateway.calendarAccessState == .fullAccess ? environment.gateway.calendars() : []
        reminderLists = environment.reminderStore.accessState == .fullAccess ? environment.reminderStore.lists() : []
    }

    /// Title of the reminder list that serves as the shopping list, or "Keine".
    private var shoppingListSummary: String {
        guard let id = environment.settings.shoppingListID,
              let list = reminderLists.first(where: { $0.id == id }) else { return String(localized: "Keine") }
        return list.title
    }

    @ViewBuilder
    private func accessRow(_ title: LocalizedStringKey, state: AccessState, settingsURL: String = UIApplication.openSettingsURLString,
                           request: @escaping () async -> Void) -> some View {
        AdaptiveValueRow {
            Text(title)
        } value: {
            switch state {
            case .fullAccess:
                Text("erlaubt").foregroundStyle(.secondaryText)
            case .notDetermined:
                Button("Erlauben") {
                    Task {
                        await request()
                        accessRevision += 1
                        loadSources()
                        await environment.taskList.reload()
                    }
                }
            default:
                Button("Einstellungen öffnen") {
                    if let url = URL(string: settingsURL) { openURL(url) }
                }
            }
        }
    }

    private func summary(_ selection: [String]?, all: [ListInfo], fallback: Set<String>) -> String {
        guard !all.isEmpty else { return "–" }
        let count = selection.map { Set($0).intersection(all.map(\.id)).count } ?? fallback.count
        return count == all.count ? String(localized: "Alle") : String(localized: "\(count) von \(all.count)")
    }

    /// Bridges "minutes since midnight" to a `Date` for time pickers.
    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        let calendar = Calendar.tagwerk
        return Binding(
            get: {
                calendar.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now
            },
            set: { date in
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
