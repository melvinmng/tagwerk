import Foundation
import Observation
import RemindersKit

/// Steps of the first-launch setup.
enum SetupStep: CaseIterable, Hashable {
    case reminders, calendar, planCalendar, github, chatGPT, notifications

    var title: String {
        switch self {
        case .reminders: String(localized: "Erinnerungen")
        case .calendar: String(localized: "Kalender")
        case .planCalendar: String(localized: "Plan-Kalender")
        case .github: String(localized: "Remote")
        case .chatGPT: "ChatGPT"
        case .notifications: String(localized: "Benachrichtigungen")
        }
    }

    var symbol: String {
        switch self {
        case .reminders: "checklist"
        case .calendar: "calendar"
        case .planCalendar: "calendar.badge.plus"
        case .github: "rectangle.3.group"
        case .chatGPT: "sparkles"
        case .notifications: "bell.badge"
        }
    }

    var explanation: String {
        switch self {
        case .reminders: String(localized: "Tagwerk zeigt deine Erinnerungen zusammen mit deinen anderen Aufgaben und kann sie bearbeiten.")
        case .calendar: String(localized: "Tagwerk liest deine Termine, um deinen Tag zu planen. Der Kalender wird nicht verändert.")
        case .planCalendar: String(localized: "Tagwerk legt geplante Zeitblöcke als Termine in einem eigenen Kalender „Tagwerk“ an. Du siehst sie auch in der Kalender-App.")
        case .github: String(localized: "Verbinde Aufgaben aus GitHub-Projekten oder Jira Cloud. Bei GitHub siehst du auch unzugewiesene Issues. Den zweiten Dienst kannst du später in den Einstellungen hinzufügen.")
        case .chatGPT: String(localized: "Mit deinem ChatGPT-Konto kann Tagwerk Tag, Woche und Monat für dich planen, und der Assistent kann Aufgaben für dich ändern.")
        case .notifications: String(localized: "Tagwerk erinnert dich vor der Fälligkeit an lokale Aufgaben, GitHub-Issues und Jira-Vorgänge und an Termine aus deinen Deadline-Kalendern. Erinnerungen aus der App „Erinnerungen“ melden sich weiterhin selbst.")
        }
    }

    /// Shown next to a step that was skipped or refused.
    var notDoneLabel: String {
        self == .chatGPT ? String(localized: "nicht angemeldet") : String(localized: "nicht erlaubt")
    }
}

/// High-level phase of the first-launch setup.
enum SetupPhase: Equatable {
    case modules
    case permissions
    case finished
}

/// Guided setup (mockup 4). Every step can be skipped.
@MainActor
@Observable
final class SetupModel {
    private(set) var phase: SetupPhase
    private(set) var draftModules: Set<AppModule>
    private(set) var visibleSteps: [SetupStep]
    private(set) var current: SetupStep?
    private(set) var results: [SetupStep: AccessState] = [:]

    private(set) var skipped: Set<SetupStep> = []
    private(set) var calendarFailed = false
    private(set) var busy = false
    var access: AccessState { results[.calendar] ?? .notDetermined }

    func refreshDeviceAccess() {
        update(.reminders, with: store.accessState)
        update(.calendar, with: store.calendarAccessState)
    }

    private func update(_ step: SetupStep, with state: AccessState) {
        results[step] = state == .notDetermined ? nil : state
        if state == .fullAccess { skipped.remove(step) }
    }

    private let store: any ReminderStore
    private let settings: AppSettings
    private let calendarStore: (any CalendarStore)?
    /// Asks iOS for notification permission; `true` when granted.
    private let requestNotifications: () async -> Bool
    private let onConfirmModules: ((Set<AppModule>) -> Void)?

    init(store: any ReminderStore, settings: AppSettings, calendarStore: (any CalendarStore)? = nil,
         isChatGPTSignedIn: Bool = false, notificationsAllowed: Bool = false,
         showsModuleSelection: Bool = false, initialModules: Set<AppModule> = [],
         includeRemoteStep: Bool = true,
         onConfirmModules: ((Set<AppModule>) -> Void)? = nil,
         requestNotifications: @escaping () async -> Bool = { false }) {
        self.store = store
        self.settings = settings
        self.calendarStore = calendarStore
        self.requestNotifications = requestNotifications
        self.onConfirmModules = onConfirmModules
        self.draftModules = initialModules
        let steps = Self.steps(includingRemote: showsModuleSelection ? initialModules.contains(.remote) : includeRemoteStep)
        self.visibleSteps = steps
        self.phase = showsModuleSelection ? .modules : .permissions
        self.current = showsModuleSelection ? nil : steps.first
        refreshDeviceAccess()
        // After "Einrichtung erneut starten" an existing ChatGPT sign-in or permission counts as done.
        if isChatGPTSignedIn { results[.chatGPT] = .fullAccess }
        if notificationsAllowed { results[.notifications] = .fullAccess }
    }

    static func steps(includingRemote: Bool) -> [SetupStep] {
        includingRemote ? SetupStep.allCases : SetupStep.allCases.filter { $0 != .github }
    }

    var isFinished: Bool { phase == .finished }

    func toggleModule(_ module: AppModule) {
        if draftModules.contains(module) {
            draftModules.remove(module)
        } else {
            draftModules.insert(module)
        }
    }

    func confirmModules() {
        guard phase == .modules else { return }
        onConfirmModules?(draftModules)
        visibleSteps = Self.steps(includingRemote: draftModules.contains(.remote))
        phase = .permissions
        current = visibleSteps.first
        refreshDeviceAccess()
    }

    /// Requests access for the current step, records the answer and moves on.
    func grant() async {
        guard let step = current, !busy else { return }
        busy = true
        defer { busy = false; refreshDeviceAccess() }
        do {
            switch step {
            case .reminders:
                if store.accessState == .notDetermined { _ = try await store.requestAccess() }
            case .calendar:
                if store.calendarAccessState == .notDetermined { _ = try await store.requestCalendarAccess() }
            case .planCalendar:
                calendarFailed = false
                // A tap on the permission button must never double as consent to create a calendar.
                let wasAuthorized = access == .fullAccess
                refreshDeviceAccess()
                if access == .notDetermined {
                    _ = try await store.requestCalendarAccess()
                    skipped.remove(.calendar)
                    return
                }
                guard wasAuthorized, access == .fullAccess else { return }
                guard let calendarStore else { calendarFailed = true; return }
                if calendarStore.planCalendar(id: settings.planCalendarID) == nil {
                    settings.planCalendarID = try calendarStore.createPlanCalendar(named: "Tagwerk").id
                }
                results[step] = .fullAccess
            case .notifications: results[step] = await requestNotifications() ? .fullAccess : .denied
            case .github, .chatGPT: return  // interactive login, completed via markSignedIn()
            }
        } catch {
            if step == .planCalendar { calendarFailed = true; return }
            results[step] = .denied
        }
        advance()
    }

    func skip() {
        guard let current, !busy else { return }
        if results[current] != .fullAccess { skipped.insert(current) }
        advance()
    }

    /// Records an existing ChatGPT sign-in that became known after the setup started.
    func noteChatGPTSignedIn() {
        skipped.remove(.chatGPT)
        results[.chatGPT] = .fullAccess
        if current == .chatGPT { advance() }
    }

    /// Completes a login step (Remote, ChatGPT) after a successful sign-in.
    func markSignedIn() {
        guard let step = current, step == .github || step == .chatGPT else { return }
        results[step] = .fullAccess
        advance()
    }

    private func advance() {
        guard let step = current, let index = visibleSteps.firstIndex(of: step) else { return }
        let next = visibleSteps.index(after: index)
        current = next < visibleSteps.endIndex ? visibleSteps[next] : nil
        refreshDeviceAccess()
        // A ChatGPT step that is already signed in, or a permission already given, needs no action.
        if let next = current, next == .chatGPT || next == .notifications, results[next] == .fullAccess {
            advance()
            return
        }
        if current == nil {
            phase = .finished
            finish()
        }
    }

    private func finish() {
        // Only store a default when calendars are visible; an empty list would hide all calendars later.
        if settings.selectedCalendarIDs == nil, store.calendarAccessState == .fullAccess {
            let calendars = store.calendars()
            if !calendars.isEmpty {
                settings.selectedCalendarIDs = CalendarSelection.defaultSelected(calendars).sorted()
            }
        }
        settings.setupCompleted = true
    }
}
