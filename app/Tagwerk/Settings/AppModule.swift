import Foundation
import Observation
import SwiftData

/// Optional feature modules that users can enable during onboarding or at any time in Settings.
enum AppModule: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    enum Group: String, CaseIterable, Identifiable, Hashable, Sendable {
        case organization
        case dailyLife
        case learning
        case reflection

        var id: String { rawValue }

        var title: LocalizedStringResource {
            switch self {
            case .organization: "Organisation"
            case .dailyLife: "Alltag und Gesundheit"
            case .learning: "Lernen"
            case .reflection: "Reflexion und Glaube"
            }
        }
    }

    // Organization
    case remote
    case notes
    case shopping
    case counter
    case finance
    // Daily life & health
    case capture
    case alarm
    case friends
    case experiments
    case books
    case studyGoals
    case recall
    // Reflection & faith
    case decisions
    case journal
    case bibleStudy
    case advice

    var id: String { rawValue }

    var group: Group {
        switch self {
        case .remote, .notes, .shopping, .counter, .finance: .organization
        case .capture, .alarm, .friends, .experiments, .books: .dailyLife
        case .studyGoals, .recall: .learning
        case .decisions, .journal, .bibleStudy, .advice: .reflection
        }
    }

    static func modules(in group: Group) -> [AppModule] {
        allCases.filter { $0.group == group }
    }

    /// Learning has one entry and two independently persisted capabilities.
    var entryID: String { group == .learning ? Group.learning.rawValue : rawValue }
    static var entryCount: Int { Set(allCases.map(\.entryID)).count }

    var symbol: String {
        switch self {
        case .remote: "rectangle.3.group"
        case .notes: "note.text"
        case .shopping: "cart"
        case .finance: "eurosign.circle"
        case .capture: "plus.circle"
        case .alarm: "alarm"
        case .friends: "person.2"
        case .experiments: "flask"
        case .counter: "number.circle"
        case .studyGoals: "graduationcap"
        case .recall: "rectangle.stack"
        case .books: "books.vertical"
        case .decisions: "arrow.triangle.branch"
        case .journal: "book.closed"
        case .bibleStudy: "book.pages"
        case .advice: "lightbulb"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .remote: "GitHub und Jira"
        case .notes: "Notizen"
        case .shopping: "Rezepte und Einkauf"
        case .finance: "Finanzen"
        case .capture: "Erfassen und Gesundheit"
        case .alarm: "Wecker"
        case .friends: "Freunde"
        case .experiments: "Persönliche Experimente"
        case .counter: "Zähler"
        case .studyGoals: "Lernziele"
        case .recall: "Lernkarten"
        case .books: "Bücher"
        case .decisions: "Entscheidungen"
        case .journal: "Journal"
        case .bibleStudy: "Bible Study"
        case .advice: "Rat des Tages"
        }
    }

    var subtitle: LocalizedStringResource {
        switch self {
        case .remote: "Aufgaben aus deinen Projekten einbinden."
        case .notes: "Gedanken festhalten, diktieren und ordnen."
        case .shopping: "Rezepte sammeln und Einkaufslisten führen."
        case .finance: "Kontostände, Ausgaben und Sparziele überblicken."
        case .capture: "Ernährung, Bewegung und Gewicht protokollieren."
        case .alarm: "Weckzeiten und Schlafgeräusche einrichten."
        case .friends: "Kontakte pflegen und an gemeinsame Zeit denken."
        case .experiments: "Zwei Varianten im Alltag vergleichen."
        case .counter: "Mit einem Tipp zählen und Jahreswerte ansehen."
        case .studyGoals: "Plane Lernzeit bis zur Prüfung und finde heraus, wann du wiederholen solltest."
        case .recall: "Karten aus Notizen erstellen und nach Ordner, Dokument oder Stapel üben."
        case .books: "PDF-Bücher in tägliche Leseabschnitte einteilen."
        case .decisions: "Entscheidungen festhalten und Prognosen später prüfen."
        case .journal: "Dein persönliches Tagebuch mit Gott führen."
        case .bibleStudy: "Bibel lesen, Lesepläne und Studiennotizen verwalten."
        case .advice: "Jeden Tag einen Denkanstoß erhalten."
        }
    }

    /// Detail settings page associated with this module, if any.
    var settingsDestination: SettingsDestination? {
        switch self {
        case .notes: .notes
        case .shopping: .shopping
        case .finance: .finance
        case .capture: .capture
        case .friends: .friends
        case .bibleStudy: .bibleStudy
        case .books, .advice: .routines
        case .remote, .alarm, .experiments, .decisions, .studyGoals, .counter, .recall, .journal: nil
        }
    }

    var searchKeywords: LocalizedStringResource {
        switch self {
        case .remote: "Modul, Plugin, GitHub, Jira, Issues, Projekte, aktivieren, deaktivieren"
        case .notes: "Modul, Plugin, Notizen, Gedanken, Ordner, aktivieren, deaktivieren"
        case .shopping: "Modul, Plugin, Einkauf, Einkaufsliste, Rezepte, aktivieren, deaktivieren"
        case .finance: "Modul, Plugin, Finanzen, Geld, Konten, aktivieren, deaktivieren"
        case .capture: "Modul, Plugin, Erfassen, Gesundheit, Ernährung, Training, Gewicht, aktivieren, deaktivieren"
        case .alarm: "Modul, Plugin, Wecker, Schlaf, Alarm, aktivieren, deaktivieren"
        case .friends: "Modul, Plugin, Freunde, Kontakte, Ampel, aktivieren, deaktivieren"
        case .experiments: "Modul, Plugin, Experimente, Vergleich, aktivieren, deaktivieren"
        case .counter: "Zähler, Zählen, Schrittweite, Jahresübersicht"
        case .studyGoals, .recall: "Modul, Lernziele, Prüfung, Lernstoff, Abruf, Wiederholung, Lernkarten, Stapel, Wiederholen, Import, Export"
        case .books: "Bücher, PDF, Kapitel, Leseplan"
        case .decisions: "Modul, Entscheidungen, Prognose, Wiedervorlage, Kalibrierung"
        case .journal: "Modul, Plugin, Journal, Tagebuch, Glaube, aktivieren, deaktivieren"
        case .bibleStudy: "Modul, Plugin, Bible Study, Bibel, Leseplan, aktivieren, deaktivieren"
        case .advice: "Modul, Plugin, Rat des Tages, Carnegie, Impuls, aktivieren, deaktivieren"
        }
    }
}

/// Result of attempting to toggle a module.
enum ModuleToggleOutcome: Equatable {
    case applied
    /// Active alarms exist; user must disable or manage them before hiding the alarm module.
    case blockedByActiveAlarm
    /// Finance activation requires the existing intro / security flow.
    case requiresFinanceIntro
}

/// Central controller for optional module visibility, upgrade migration and safe data presence checks.
@MainActor
@Observable
final class ModuleController {
    var hasBooks: () -> Bool = { false }
    private let settings: AppSettings
    private let context: ModelContext
    private let hasActiveAlarms: @MainActor @Sendable () -> Bool
    private let hasAnyAlarms: @MainActor @Sendable () -> Bool
    private let hasFinanceData: @MainActor @Sendable () -> Bool
    private let onChanged: @MainActor (AppModule, Bool) -> Void

    /// Non-nil when a deep link or shortcut pointed at a disabled module.
    var focusedModule: AppModule?
    var disabledRouteNotice: AppModule?

    init(settings: AppSettings, context: ModelContext,
         hasActiveAlarms: @escaping @MainActor @Sendable () -> Bool = { false },
         hasAnyAlarms: @escaping @MainActor @Sendable () -> Bool = { false },
         hasFinanceData: @escaping @MainActor @Sendable () -> Bool = { false },
         onChanged: @escaping @MainActor (AppModule, Bool) -> Void = { _, _ in }) {
        self.settings = settings
        self.context = context
        self.hasActiveAlarms = hasActiveAlarms
        self.hasAnyAlarms = hasAnyAlarms
        self.hasFinanceData = hasFinanceData
        self.onChanged = onChanged
    }

    var needsInitialSelection: Bool {
        settings.moduleSetupVersion == 1
    }

    func isEnabled(_ module: AppModule) -> Bool {
        switch module {
        case .remote: settings.remoteModuleEnabled ?? true
        case .notes: settings.notesModuleEnabled ?? true
        case .shopping: settings.shoppingModuleEnabled ?? true
        case .finance: settings.financeEnabled
        case .capture: settings.captureModuleEnabled ?? true
        case .alarm: settings.alarmModuleEnabled ?? true
        case .friends: settings.friendsModuleEnabled ?? true
        case .experiments: settings.experimentsModuleEnabled ?? true
        case .counter: settings.counterModuleEnabled
        case .studyGoals: settings.studyGoalsModuleEnabled
        case .recall: settings.recallModuleEnabled
        case .books: settings.booksModuleEnabled
        case .decisions: settings.decisionsModuleEnabled
        case .journal: settings.journalModuleEnabled ?? true
        case .bibleStudy: settings.bibleStudyModuleEnabled ?? (settings.bibleStudyOffer != .never)
        case .advice: settings.adviceEnabled
        }
    }

    var learningEnabled: Bool { isEnabled(.studyGoals) || isEnabled(.recall) }

    var enabledCount: Int {
        Set(AppModule.allCases.filter(isEnabled).map(\.entryID)).count
    }

    /// Applies an explicit toggle from Settings or Onboarding. Never deletes user data or credentials.
    @discardableResult
    func setEnabled(_ enabled: Bool, for module: AppModule, allowFinanceBypass: Bool = false) -> ModuleToggleOutcome {
        if module == .alarm, !enabled, hasActiveAlarms() {
            return .blockedByActiveAlarm
        }
        if module == .finance, enabled, !settings.financeIntroShown, !allowFinanceBypass {
            return .requiresFinanceIntro
        }
        writeValue(enabled, for: module)
        if settings.moduleSetupVersion < 2 {
            settings.moduleSetupVersion = 2
        }
        try? context.save()
        if disabledRouteNotice == module, enabled {
            disabledRouteNotice = nil
        }
        onChanged(module, enabled)
        return .applied
    }

    /// Commits the selection made in the onboarding pre-step atomically.
    func confirmOnboardingSelection(_ selected: Set<AppModule>) {
        for module in AppModule.allCases {
            let enabled = selected.contains(module)
            if module == .finance {
                if enabled {
                    settings.financeIntroShown = true
                    settings.financeEnabled = true
                } else {
                    settings.financeEnabled = false
                }
            } else {
                writeValue(enabled, for: module)
            }
        }
        settings.moduleSetupVersion = 2
        try? context.save()
        for module in AppModule.allCases {
            onChanged(module, isEnabled(module))
        }
    }

    /// Classifies an installation once on first launch after this version ships.
    /// Existing users keep all previously available modules; genuinely fresh installs get the module picker.
    func classifyInitialInstall(freshInstall: Bool, isUITest: Bool = false, uiTestArguments: [String] = []) {
        guard settings.moduleSetupVersion == 0 else { return }

        if isUITest {
            applyUITestConfiguration(arguments: uiTestArguments)
            return
        }

        let existingData = hasExistingUserData()
        let existingAlarms = hasAnyAlarms()
        if freshInstall && !settings.setupCompleted && !existingData && !existingAlarms {
            settings.moduleSetupVersion = 1
            try? context.save()
            return
        }

        // Existing installation upgrade: preserve all familiar modules and existing finance/advice switches.
        settings.remoteModuleEnabled = settings.remoteModuleEnabled ?? true
        settings.notesModuleEnabled = settings.notesModuleEnabled ?? true
        settings.shoppingModuleEnabled = settings.shoppingModuleEnabled ?? true
        settings.captureModuleEnabled = settings.captureModuleEnabled ?? true
        settings.alarmModuleEnabled = settings.alarmModuleEnabled ?? true
        settings.friendsModuleEnabled = settings.friendsModuleEnabled ?? true
        settings.experimentsModuleEnabled = settings.experimentsModuleEnabled ?? true
        settings.journalModuleEnabled = settings.journalModuleEnabled ?? true
        let hasBibleUsage = settings.bibleStudyOffer != .never || settings.bibleStudyReminderEnabled || hasData(for: .bibleStudy)
        settings.bibleStudyModuleEnabled = settings.bibleStudyModuleEnabled ?? hasBibleUsage
        settings.moduleSetupVersion = 2
        try? context.save()
    }

    /// Neutral indicator whether user data exists for a module. Never exposes sensitive content or amounts.
    func hasData(for module: AppModule) -> Bool {
        switch module {
        case .remote:
            let cachedGitHub = ((try? context.fetchCount(FetchDescriptor<CachedGitHubIssue>())) ?? 0) > 0
            return cachedGitHub || !(settings.selectedProjectIDs ?? []).isEmpty || settings.jiraSelectionsData != nil
        case .notes:
            let folders = (try? context.fetch(FetchDescriptor<NoteFolderRecord>())) ?? []
            let excludedFolderIDs = Set(folders.filter {
                $0.role == .journal || $0.role == .bibleStudy || $0.role == .recipes
            }.map(\.id))
            let notes = (try? context.fetch(FetchDescriptor<NoteRecord>())) ?? []
            return notes.contains { note in
                guard note.deletedAt == nil else { return false }
                guard note.kind == .free || note.kind == .dream || note.kind == .morning || note.kind == .evening else { return false }
                return note.folderID.map { !excludedFolderIDs.contains($0) } ?? true
            }
        case .shopping:
            let folders = (try? context.fetch(FetchDescriptor<NoteFolderRecord>())) ?? []
            let recipeFolderIDs = Set(folders.filter { $0.role == .recipes }.map(\.id))
            let hasRecipes = ((try? context.fetch(FetchDescriptor<NoteRecord>())) ?? []).contains {
                $0.deletedAt == nil && ($0.folderID.map(recipeFolderIDs.contains) ?? false)
            }
            return hasRecipes || settings.shoppingListID != nil
        case .finance:
            return hasFinanceData()
        case .capture:
            let meals = (try? context.fetchCount(FetchDescriptor<MealRecord>())) ?? 0
            let drinks = (try? context.fetchCount(FetchDescriptor<DrinkRecord>())) ?? 0
            let workouts = (try? context.fetchCount(FetchDescriptor<WorkoutRecord>())) ?? 0
            let weights = (try? context.fetchCount(FetchDescriptor<WeightRecord>())) ?? 0
            let foods = (try? context.fetchCount(FetchDescriptor<FoodRecord>())) ?? 0
            return meals + drinks + workouts + weights + foods > 0
        case .alarm:
            return hasAnyAlarms()
        case .friends:
            return ((try? context.fetchCount(FetchDescriptor<FriendRecord>())) ?? 0) > 0
        case .experiments:
            return ((try? context.fetchCount(FetchDescriptor<ExperimentRecord>())) ?? 0) > 0
        case .counter: return ((try? context.fetchCount(FetchDescriptor<CounterRecord>())) ?? 0) > 0
        case .studyGoals:
            return ((try? context.fetchCount(FetchDescriptor<StudyGoalRecord>())) ?? 0) > 0
        case .recall:
            return ((try? context.fetchCount(FetchDescriptor<RecallDeckRecord>())) ?? 0) > 0
        case .books: return hasBooks()
        case .decisions:
            guard !settings.decisionLockEnabled else { return false }
            return ((try? context.fetchCount(FetchDescriptor<DecisionRecord>())) ?? 0) > 0
        case .journal:
            let folders = (try? context.fetch(FetchDescriptor<NoteFolderRecord>())) ?? []
            let journalIDs = Set(folders.filter { $0.role == .journal }.map(\.id))
            let notes = (try? context.fetch(FetchDescriptor<NoteRecord>())) ?? []
            return notes.contains { $0.deletedAt == nil && ($0.kind == .journal || ($0.folderID.map(journalIDs.contains) ?? false)) }
        case .bibleStudy:
            let sessions = (try? context.fetchCount(FetchDescriptor<BibleStudySessionRecord>())) ?? 0
            let plans = (try? context.fetchCount(FetchDescriptor<BibleReadingPlanRecord>())) ?? 0
            if sessions + plans > 0 { return true }
            let folders = (try? context.fetch(FetchDescriptor<NoteFolderRecord>())) ?? []
            let bibleIDs = Set(folders.filter { $0.role == .bibleStudy }.map(\.id))
            let notes = (try? context.fetch(FetchDescriptor<NoteRecord>())) ?? []
            return notes.contains { $0.deletedAt == nil && ($0.kind == .bibleStudy || ($0.folderID.map(bibleIDs.contains) ?? false)) }
        case .advice:
            return settings.adviceSeenDayKey != nil
        }
    }

    private func hasExistingUserData() -> Bool {
        let localTasks = (try? context.fetchCount(FetchDescriptor<LocalTask>())) ?? 0
        let habits = (try? context.fetchCount(FetchDescriptor<HabitRecord>())) ?? 0
        let notes = (try? context.fetchCount(FetchDescriptor<NoteRecord>())) ?? 0
        let meals = (try? context.fetchCount(FetchDescriptor<MealRecord>())) ?? 0
        let friends = (try? context.fetchCount(FetchDescriptor<FriendRecord>())) ?? 0
        let experiments = (try? context.fetchCount(FetchDescriptor<ExperimentRecord>())) ?? 0
        let bibleSessions = (try? context.fetchCount(FetchDescriptor<BibleStudySessionRecord>())) ?? 0
        return localTasks + habits + notes + meals + friends + experiments + bibleSessions > 0 || hasFinanceData()
            || ((try? context.fetchCount(FetchDescriptor<DecisionRecord>())) ?? 0) > 0
    }

    private func writeValue(_ enabled: Bool, for module: AppModule) {
        switch module {
        case .remote: settings.remoteModuleEnabled = enabled
        case .notes: settings.notesModuleEnabled = enabled
        case .shopping: settings.shoppingModuleEnabled = enabled
        case .finance: settings.financeEnabled = enabled
        case .capture: settings.captureModuleEnabled = enabled
        case .alarm: settings.alarmModuleEnabled = enabled
        case .friends: settings.friendsModuleEnabled = enabled
        case .experiments: settings.experimentsModuleEnabled = enabled
        case .counter: settings.counterModuleEnabled = enabled
        case .studyGoals: settings.studyGoalsModuleEnabled = enabled
        case .recall: settings.recallModuleEnabled = enabled
        case .books:
            settings.booksModuleEnabled = enabled
            if !enabled { settings.booksInEvening = false }
        case .decisions:
            settings.decisionsModuleEnabled = enabled
            if !enabled { settings.decisionReviewNotifications = false }
        case .journal: settings.journalModuleEnabled = enabled
        case .bibleStudy: settings.bibleStudyModuleEnabled = enabled
        case .advice: settings.adviceEnabled = enabled
        }
    }

    private func applyUITestConfiguration(arguments: [String]) {
        if arguments.contains("-TagwerkUITestFreshModules") {
            settings.moduleSetupVersion = 1
            try? context.save()
            return
        }
        if let index = arguments.firstIndex(of: "-TagwerkUITestModules"), index + 1 < arguments.count {
            let raw = arguments[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            let chosen: Set<AppModule>
            if raw.lowercased() == "none" {
                chosen = []
            } else {
                chosen = Set(raw.split(separator: ",").compactMap { AppModule(rawValue: String($0).trimmingCharacters(in: .whitespaces)) })
            }
            confirmOnboardingSelection(chosen)
            return
        }
        // Standard UI tests reproduce the pre-existing demo setup.
        settings.remoteModuleEnabled = true
        settings.notesModuleEnabled = true
        settings.shoppingModuleEnabled = true
        settings.captureModuleEnabled = true
        settings.alarmModuleEnabled = true
        settings.friendsModuleEnabled = true
        settings.experimentsModuleEnabled = true
        settings.journalModuleEnabled = true
        settings.bibleStudyModuleEnabled = true
        settings.moduleSetupVersion = 2
        try? context.save()
    }
}
