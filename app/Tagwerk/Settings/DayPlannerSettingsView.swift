import RemindersKit
import SwiftUI
import TagwerkCore

/// Einstellungen › Planen › Tagesplaner (design §11, mockup e): how strongly the planner varies demanding and light tasks, how long
/// demanding work may run, the pause after it and a default rating per list. The planner does not run from here; it runs only when
/// the person taps "Tag planen".
struct DayPlannerSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var reminderLists: [TaskContainer] = []

    /// The lengths of a stretch of demanding work to choose from: 45 to 180 minutes in steps of 15.
    static let focusChoices = Array(stride(from: 45, through: 180, by: 15))
    /// The pauses after a stretch: off (0) or 10, 15, 20 and 30 minutes.
    static let recoveryChoices = [0, 10, 15, 20, 30]

    /// The choices of a picker plus the stored value when it is none of them (a restored file may hold one), in order.
    static func choices(_ base: [Int], including current: Int) -> [Int] {
        base.contains(current) ? base : (base + [current]).sorted()
    }

    static func varietyName(_ variety: Variety) -> String {
        switch variety {
        case .off: String(localized: "Aus")
        case .light: String(localized: "Leicht")
        case .strong: String(localized: "Stark")
        }
    }

    static func minutesText(_ minutes: Int) -> String { String(localized: "\(minutes) min") }

    static func recoveryText(_ minutes: Int) -> String { minutes == 0 ? String(localized: "Aus") : minutesText(minutes) }

    var body: some View {
        Form {
            Section {
                varietyPicker
                Picker("Fokuslänge", selection: focusMinutes) {
                    ForEach(Self.choices(Self.focusChoices, including: environment.settings.dayPlannerRules.focusMinutes), id: \.self) {
                        Text(Self.minutesText($0)).tag($0)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.TaskLoad.settingsFocus)
            } footer: {
                Text("Der Planer wechselt anspruchsvolle und leichte Aufgaben ab, wenn Zeiten und Fristen es erlauben. Die Fokuslänge sagt, wie lange Anspruchsvolles am Stück sein darf, bevor es Punkte kostet. Zwei anspruchsvolle Aufgaben hintereinander bleiben immer erlaubt.")
                    .foregroundStyle(.secondaryText)
            }
            Section {
                Picker("Pause nach einer Fokusstrecke", selection: recoveryMinutes) {
                    ForEach(Self.choices(Self.recoveryChoices, including: environment.settings.dayPlannerRules.recoveryMinutes), id: \.self) {
                        Text(Self.recoveryText($0)).tag($0)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.TaskLoad.settingsRecovery)
            } header: {
                Text("Erholung").foregroundStyle(.secondaryText)
            } footer: {
                Text("Die Pause bleibt als freie Zeit stehen.").foregroundStyle(.secondaryText)
            }
            movementSection
            if environment.ai.isSignedIn {
                Section {
                    Toggle("Fehlenden Anspruch von der KI schätzen lassen", isOn: aiLoadRating)
                    if environment.settings.aiLoadRatingEnabled { TaskLoadEstimateButton() }
                } footer: {
                    Text("Bei „Anspruch schätzen“ erhält ChatGPT für offene Aufgaben ohne Einstufung Kennung, Titel, Dauer, Priorität und Fälligkeit. Beim ausdrücklichen KI-Planen können Schätzungen für die übermittelten Aufgaben mitkommen.")
                        .foregroundStyle(.secondaryText)
                }
            }
            Section {
                ForEach(lists, id: \.id) { list in
                    Picker(list.name, selection: loadDefault(of: list.id)) {
                        ForEach(TaskLoadText.choices, id: \.self) { Text(TaskLoadText.choiceName($0)).tag($0) }
                    }
                    .accessibilityIdentifier(AccessibilityID.TaskLoad.settingsListDefault(list.id))
                }
            } header: {
                Text("Standard-Anspruch je Liste").foregroundStyle(.secondaryText)
            } footer: {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Gilt für Aufgaben ohne eigene Angabe. Eine Angabe an der Aufgabe geht immer vor.")
                        .foregroundStyle(.secondaryText)
                    Text("Der Tagesplaner rechnet nur, wenn du auf „Tag planen“ tippst. Er braucht weder Netz noch KI.")
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("Tagesplaner")
        .task { loadReminderLists() }
    }

    // MARK: Rows

    @ViewBuilder private var varietyPicker: some View {
        if typeSize.isAccessibilitySize {
            Picker("Abwechslung", selection: variety) { varietyOptions }
                .accessibilityIdentifier(AccessibilityID.TaskLoad.settingsVariety)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Abwechslung")
                Picker("Abwechslung", selection: variety) { varietyOptions }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Abwechslung")
                    .accessibilityIdentifier(AccessibilityID.TaskLoad.settingsVariety)
            }
        }
    }

    @ViewBuilder private var varietyOptions: some View {
        ForEach(Variety.allCases, id: \.self) { Text(Self.varietyName($0)).tag($0) }
    }

    private var movementSection: some View {
        let rule = environment.settings.dayPlannerRules.movement
        let calendar = Calendar.tagwerk
        let names = DateText.fullWeekdaySymbols(calendar: calendar)
        return Section {
            Toggle("Bewegungsblock", isOn: rulesBinding(\.movement.isEnabled))
                .accessibilityIdentifier("dayPlanner.movement")
            if rule.isEnabled {
                Picker("Dauer", selection: rulesBinding(\.movement.durationMinutes)) {
                    ForEach(Self.choices(Array(stride(from: 15, through: 90, by: 5)), including: rule.durationMinutes), id: \.self) {
                        Text(Self.minutesText($0)).tag($0)
                    }
                }
                .accessibilityIdentifier("dayPlanner.movement.duration")
                DatePicker("Frühester Beginn", selection: movementTime(\.movement.windowStartMinutes), displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("dayPlanner.movement.start")
                DatePicker("Spätestes Ende", selection: movementTime(\.movement.windowEndMinutes), displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("dayPlanner.movement.end")
                if rule.windowEndMinutes - rule.windowStartMinutes < rule.durationMinutes {
                    Text("Das Zeitfenster ist zu kurz für die gewählte Dauer.").foregroundStyle(.orangeText)
                }
                ForEach(names.indices, id: \.self) { index in
                    let weekday = (calendar.firstWeekday - 1 + index) % 7 + 1
                    Toggle(names[index], isOn: movementWeekday(weekday))
                        .accessibilityIdentifier("dayPlanner.movement.weekday.\(weekday)")
                }
            }
        } footer: {
            Text("Der Tagesplaner schlägt Bewegung vor, wenn nach den Aufgaben noch Platz ist.").foregroundStyle(.secondaryText)
        }
    }

    private func movementTime(_ path: WritableKeyPath<DayPlannerRules, Int>) -> Binding<Date> {
        let minutes = rulesBinding(path)
        let calendar = Calendar.tagwerk
        let reference = PlanDay(year: 2026, month: 1, day: 15)
        return Binding(get: { reference.date(wallMinutes: minutes.wrappedValue, calendar: calendar) }, set: { date in
            minutes.wrappedValue = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        })
    }

    private func movementWeekday(_ weekday: Int) -> Binding<Bool> {
        let days = rulesBinding(\.movement.weekdays)
        return Binding(get: { days.wrappedValue.contains(weekday) }, set: { enabled in
            if enabled { days.wrappedValue.insert(weekday) } else { days.wrappedValue.remove(weekday) }
        })
    }

    // MARK: Bindings and data

    private var variety: Binding<Variety> { rulesBinding(\.variety) }
    private var focusMinutes: Binding<Int> { rulesBinding(\.focusMinutes) }
    private var recoveryMinutes: Binding<Int> { rulesBinding(\.recoveryMinutes) }
    private var aiLoadRating: Binding<Bool> {
        Binding(get: { environment.settings.aiLoadRatingEnabled },
                set: { environment.settings.aiLoadRatingEnabled = $0 })
    }

    private func rulesBinding<Value>(_ keyPath: WritableKeyPath<DayPlannerRules, Value>) -> Binding<Value> {
        Binding(
            get: { environment.settings.dayPlannerRules[keyPath: keyPath] },
            set: { value in
                var rules = environment.settings.dayPlannerRules
                rules[keyPath: keyPath] = value
                environment.settings.dayPlannerRules = rules
            })
    }

    private func loadDefault(of containerID: String) -> Binding<CognitiveLoad?> {
        Binding(get: { environment.settings.loadDefault(forContainer: containerID) },
                set: { environment.settings.setLoadDefault($0, forContainer: containerID) })
    }

    /// The lists that can carry a default: the Reminders lists, "Lokal" and the lists of the loaded tasks (repositories).
    private var lists: [TaskContainer] {
        TaskLoadLists.containers(reminderLists: reminderLists,
                                 loaded: [LocalTaskProvider.container] + environment.taskList.items.map(\.container),
                                 withDefaults: environment.settings.loadDefaults)
    }

    /// Reads the Reminders lists from the store; nothing is fetched from the network.
    private func loadReminderLists() {
        guard environment.reminderStore.accessState == .fullAccess else { reminderLists = []; return }
        reminderLists = environment.reminderStore.lists().map { TaskContainer(id: $0.id, name: $0.title, colorHex: nil) }
    }
}

/// The explicit action shared by settings and an open day preview.
struct TaskLoadEstimateButton: View {
    @Environment(AppEnvironment.self) private var environment
    var taskKeys: Set<String>? = nil

    var body: some View {
        let planner = environment.planner
        let online = environment.connectivity.isOnline
        let signedIn = environment.ai.isSignedIn
        Button("Anspruch schätzen") {
            Task { await planner.estimateTaskLoads(only: taskKeys, isOnline: environment.connectivity.isOnline) }
        }
        .disabled(!signedIn || !online || planner.isEstimatingTaskLoads)
        if !signedIn {
            Text("Für die KI-Schätzung bei ChatGPT anmelden.").font(.caption).foregroundStyle(.secondaryText)
        } else if !online {
            Text("Ohne Internetverbindung ist keine KI-Schätzung möglich.").font(.caption).foregroundStyle(.secondaryText)
        } else if planner.isEstimatingTaskLoads {
            ProgressView()
        } else if let notice = planner.taskLoadNotice {
            Text(notice).font(.caption).foregroundStyle(.secondaryText)
        }
    }
}
