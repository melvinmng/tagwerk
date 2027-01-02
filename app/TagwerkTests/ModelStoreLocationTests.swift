import Foundation
import GitHubKit
import SQLite3
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

/// Unversioned legacy `3a02f96a` schema fixture: all 62 unchanged model types plus all 179 stored `AppSettings`
/// properties verbatim from `3a02f96a` (without the 11 newly added fallback and module-selection columns).
/// The following unversioned release adds personal plans, with no change to the persisted settings.
private enum Legacy3a02f96aStore {
    static func modelTypes(includingPersonalPlans: Bool) -> [any PersistentModel.Type] {
        [AppSettings.self] + ModelContainerFactory.preSleepModelTypes.filter {
            $0 != Tagwerk.AppSettings.self && (includingPersonalPlans || $0 != PersonalIssuePlanRecord.self)
        }
    }

    @Model
    final class AppSettings {
        var workdayStartMinutes: Int = 540
        var workdayEndMinutes: Int = 1080
        var lunchStartMinutes: Int = 720
        var lunchDurationMinutes: Int = 60
        var bufferMinutes: Int = 10
        var leadTimeMinutes: Int = 120
        var deadlineCalendarNotifications: Bool = true
        var githubTaskNotifications: Bool = true
        var jiraTaskNotifications: Bool = true
        var jiraSelectionsData: Data? = nil
        var reminderTaskNotifications: Bool = true
        var localTaskNotifications: Bool = true
        var selectedCalendarIDs: [String]? = nil
        var selectedReminderListIDs: [String]? = nil
        var setupCompleted: Bool = false
        var selectedProjectIDs: [String]? = nil
        var gitHubContactLinksData: Data? = nil
        var weekScheduleData: Data? = nil
        var planCalendarID: String? = nil
        var deadlineCalendarIDs: [String]? = nil
        var defaultTaskMinutes: Int = 30
        var defaultEventMinutes: Int = 60
        var mergeDuplicateEvents: Bool = true
        var dayTimelineStyle: String = "list"
        var prefersTimelineList: Bool = false
        var aiModelSlug: String? = nil
        var aiModelsData: Data? = nil
        var aiModelsFetchedAt: Date? = nil
        var aiReasoningEffort: String? = nil
        var aiWorkAhead: Bool = true
        var aiLongerDays: String = "forDeadlines"
        var aiPlanningRulesData: Data?
        var dayPlannerSettingsData: Data?
        var goalKilocalories: Int = 2300
        var goalWaterMilliliters: Int = 2000
        var goalWorkoutsPerWeek: Int = 3
        var goalWorkoutMinutesPerWeek: Int = 150
        var goalStepsPerDay: Int = 8000
        var workoutGoalMigrated: Bool = false
        var proteinGoalEnabled: Bool = false
        var goalProteinGrams: Int = 120
        var goalPlansMigrated: Bool = false
        var activityCreditPercent: Int = 50
        var countsForeignNutrition: Bool = false
        var foodLookupConsent: Bool = false
        var foodLookupContact: String? = nil
        var saturatedFatEnabled: Bool = false
        var saltEnabled: Bool = false
        var bodyFatEnabled: Bool = false
        var morningWeightEnabled: Bool = true
        var drinkPreset1Milliliters: Int = 250
        var drinkPreset2Milliliters: Int = 330
        var drinkPreset3Milliliters: Int = 500
        var mealEstimationConsent: Bool = false
        var shoppingListID: String? = nil
        var shoppingSuggestionDismissed: Bool = false
        var shoppingCategoriesSeeded: Bool = false
        var shoppingSortConsent: Bool = false
        var shoppingSortConsentVersion: Int = 0
        var shoppingRecipeConsent: Bool = false
        var mailSummaryConsent: Bool = false
        var noteAssistantConsent: Bool = false
        var healthCardDismissed: Bool = false
        var showsIntakeInPlan: Bool = true
        var widgetShowsNutrition: Bool = true
        var bedtimeMinutes: Int = 1380
        var eveningRemindersEnabled: Bool = true
        var morningReminderEnabled: Bool = false
        var morningReminderMinutes: Int = 450
        var weekPlanningReminderEnabled: Bool = false
        var weekPlanningReminderWeekday: Int = 1
        var weekPlanningReminderMinutes: Int = 1080
        var recentRepositories: [String]? = nil
        var weekPlanningCardDismissedDayKey: String? = nil
        var bibleStudyOfferRaw: String = "evening"
        var bibleStudyReminderEnabled: Bool = false
        var bibleStudyReminderTimesData: Data? = nil
        var bibleStudyReminderShowsPassage: Bool = true
        var bibleStudySkippedDayKey: String? = nil
        var bibleStudySuggestionSnoozedUntil: Date? = nil
        var bibleStudySuggestionShownKeys: String? = nil
        var lightsOffsetUpgradeDone: Bool = false
        var showsRoutinesInPlan: Bool = true
        var noteSuggestionConsent: Bool = false
        var noteSortOrderRaw: String = "modified"
        var noteSortAscending: Bool = false
        var noteGroupsByDate: Bool = true
        var noteLockEnabled: Bool = false
        var noteLockPrivateFolders: Bool = false
        var noteLockExplained: Bool = false
        var movementSourceMigrated: Bool = false
        var backupIncludesPrivateNotes: Bool = true
        var autoBackupEnabled: Bool = false
        var backupFolderBookmark: Data? = nil
        var lastAutoBackupAt: Date? = nil
        var lastBackupError: String? = nil
        var backupEncryptionEnabled: Bool = false
        var backupPlainHintShown: Bool = false
        var quietHoursEnabled: Bool = false
        var quietHoursStartsAtBedtime: Bool = true
        var quietStartMinutes: Int = 1380
        var quietEndMinutes: Int = 420
        var reminderDefaultsData: Data? = nil
        var focusQuietSince: Date? = nil
        var focusQuietCatchUpFrom: Date? = nil
        var focusQuietCatchUpAt: Date? = nil
        var focusQuietCatchUpUntil: Date? = nil
        var focusWorkMinutes: Int = 25
        var focusShortBreakMinutes: Int = 5
        var focusLongBreakMinutes: Int = 15
        var focusRounds: Int = 4
        var focusUsesPomodoro: Bool = true
        var focusAsksDurationAtStart: Bool = true
        var focusLastStartMinutes: Int? = nil
        var effortHistoryInPlanning: Bool = true
        var travelTimeEnabled: Bool = true
        var homeAddress: String? = nil
        var homeLatitude: Double? = nil
        var homeLongitude: Double? = nil
        var travelTransportRaw: String = "automobile"
        var travelShowsReturn: Bool = false
        var voiceInputEnabled: Bool = true
        var voiceExplained: Bool = false
        var voiceRecognitionLanguage: String = "auto"
        var recipeLanguage: String = "auto"
        var voiceAnswerLanguage: String? = nil
        var shoppingLanguage: String = "recipes"
        var dictationPlaceLanguagesData: Data? = nil
        var shoppingItemsLanguage: String? = nil
        var voiceReadAloud: String = "never"
        var voiceGermanVoiceID: String? = nil
        var voiceEnglishVoiceID: String? = nil
        var voiceRate: Double = 0.5
        var voiceAnnounceActions: Bool = true
        var voiceModeSendDelay: Double = 2
        var voiceModeSilenceLimit: Double = 30
        var voiceModeExplained: Bool = false
        var siriTipShoppingDone: Bool = false
        var siriTipWaterDone: Bool = false
        var adviceEnabled: Bool = true
        var adviceShowsInMorning: Bool = true
        var adviceShowsInPlan: Bool = true
        var adviceRowDismissedDayKey: String? = nil
        var adviceSeenDayKey: String? = nil
        var friendCloseDays: Int = 14
        var friendFriendsDays: Int = 28
        var friendAcquaintancesDays: Int = 84
        var friendMorningSuggestionEnabled: Bool = true
        var friendEveningQuestionEnabled: Bool = true
        var friendCalendarSuggestionsEnabled: Bool = true
        var friendSuggestionDoneDayKey: String? = nil
        var financeEnabled: Bool = false
        var financeIntroShown: Bool = false
        var financeEncryptionPromptShown: Bool = false
        var financeLockEnabled: Bool = true
        var financeInBackup: Bool = true
        var financeVariableSpendingCents: Int = 0
        var financeVariableMarginPercent: Int = 15
        var financeBufferCents: Int = 0
        var financeCancelTaskOffered: Bool = true
        var financeBalanceTaskOffered: Bool = true
        var financeBalanceTaskKey: String = ""
        var financeTaxRateMilliPercent: Int = 26_375
        var financeTaxAllowanceCents: Int = 100_000
        var financeTaxPartialExemptionPercent: Int = 30
        var financeTaxValuesDayKey: String = ""
        var waitingSectionExpanded: Bool = false
        var waitingFollowUpNotifications: Bool = true
        var waitingDefaultFollowUpDays: Int = 3
        var bodyHeightCm: Int? = nil
        var birthYear: Int? = nil
        var formulaSexRaw: String? = nil
        var bodyOverridesRaw: String? = nil
        var healthBodyHeightCm: Int? = nil
        var healthBirthYear: Int? = nil
        var healthFormulaSexRaw: String? = nil
        var healthBodyProfileReadAt: Date? = nil
        var goalPlanningConsent: Bool = false
        var goalDataOffGroupsRaw: String? = nil

        init() {}
    }
}

/// Phase 4 adds an App Group; the SwiftData store must stay at its old place (no move, no apparent data loss).
struct ModelStoreLocationTests {
    @Test func persistentStore_staysOutOfTheAppGroupContainer() throws {
        let url = ModelContainerFactory.persistentConfiguration().url
        #expect(!url.path.contains("/Shared/AppGroup/"))
        #expect(!url.path.contains("/Group Containers/"))
        let applicationSupport = try #require(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        #expect(url.path.hasPrefix(applicationSupport.path))
    }

    @Test @MainActor func legacy3a02f96aFullSchemaStoreMigratesAndPreservesDataAndNoteProtection() throws {
        try checkLegacyStore(includingPersonalPlans: false)
    }

    @Test @MainActor func unversionedStorePreservesPersonalPlansAndAccountIsolation() throws {
        try checkLegacyStore(includingPersonalPlans: true)
    }

    @MainActor private func checkLegacyStore(includingPersonalPlans: Bool) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("legacy.store")
        let plan = try #require(PersonalIssuePlan(start: PlanDay(year: 2027, month: 1, day: 2),
                                                  due: PlanDay(year: 2027, month: 1, day: 4)))

        // Inspect the committed schema before SwiftData starts closing its last WAL connection.
        let (legacyTables, legacyColumns) = try autoreleasepool {
            let legacySchema = Schema(Legacy3a02f96aStore.modelTypes(includingPersonalPlans: includingPersonalPlans))
            let legacyConfig = ModelConfiguration(schema: legacySchema, url: storeURL, cloudKitDatabase: .none)
            let legacyContainer = try ModelContainer(for: legacySchema, configurations: legacyConfig)
            let legacyContext = legacyContainer.mainContext

            let legacySettings = Legacy3a02f96aStore.AppSettings()
            legacySettings.setupCompleted = true
            legacySettings.noteLockEnabled = true
            legacySettings.noteLockPrivateFolders = true
            legacySettings.financeEnabled = true
            legacySettings.adviceEnabled = true
            legacySettings.bibleStudyOfferRaw = "routineEvening"
            legacySettings.bufferMinutes = 25
            legacySettings.selectedProjectIDs = includingPersonalPlans ? [] : ["shared"]
            legacySettings.jiraSelectionsData = try JSONEncoder().encode(["site": includingPersonalPlans ? ["site:board:7"] : []])
            legacyContext.insert(legacySettings)

            let legacyTask = LocalTask(title: "Alt-Aufgabe 3a02f96a")
            legacyContext.insert(legacyTask)
            let plannedDay = PlanDay(year: 2026, month: 12, day: 29)
            legacyContext.insert(DayAssignment(taskKey: "local:\(legacyTask.id.uuidString)", day: plannedDay))
            let lockedNote = NoteRecord(text: "Geschützte Alt-Notiz")
            lockedNote.isLocked = true
            legacyContext.insert(lockedNote)
            legacyContext.insert(FriendRecord(givenName: "Lea", familyName: "Test", circle: .close, createdAt: .now))
            let habit = Habit(
                id: UUID(),
                name: "Lesen",
                symbol: "book",
                order: 0,
                source: .manual,
                daysPerWeek: 7,
                daylightMinutes: 20,
                start: plannedDay,
                pausedSince: nil,
                pauses: []
            )
            legacyContext.insert(HabitRecord(habit, createdAt: .now))
            legacyContext.insert(FinanceAccountRecord(name: "Giro", kind: .checking, createdAt: .now))
            try legacyContext.save()
            if includingPersonalPlans {
                try SwiftDataPersonalIssuePlans(container: legacyContainer).set(plan, viewerID: "viewer", issueID: "issue")
            }
            return try withExtendedLifetime(legacyContainer) {
                try Self.inspectSchema(at: storeURL)
            }
        }

        #expect(legacyTables.count == (includingPersonalPlans ? 64 : 63))
        #expect(!legacyTables.contains("ZDECISIONRECORD"))
        #expect(legacyTables.contains("ZPERSONALISSUEPLANRECORD") == includingPersonalPlans)
        #expect(legacyColumns.count >= 179)
        let newColumns = [
            "ZAPPLEMODELFALLBACKENABLED", "ZMODULESETUPVERSION", "ZREMOTEMODULEENABLED",
            "ZNOTESMODULEENABLED", "ZSHOPPINGMODULEENABLED", "ZCAPTUREMODULEENABLED",
            "ZALARMMODULEENABLED", "ZFRIENDSMODULEENABLED", "ZEXPERIMENTSMODULEENABLED",
            "ZJOURNALMODULEENABLED", "ZBIBLESTUDYMODULEENABLED", "ZSTUDYGOALSMODULEENABLED",
            "ZDECISIONSMODULEENABLED", "ZDECISIONLOCKENABLED",
            "ZRECALLMODULEENABLED", "ZDECISIONREVIEWNOTIFICATIONS",
        ]
        for column in newColumns {
            #expect(!legacyColumns.contains(column))
        }

        // Release the upgraded contexts before removing the temporary directory.
        try autoreleasepool {
            try verifyUpgrade(at: storeURL, plan: plan, includingPersonalPlans: includingPersonalPlans)
        }
        let counter = CounterRow(.counter, label: "Example", amount: "3")
        let goal = try StudyGoalBackup(StudyGoalBackupTests.sample())
        try autoreleasepool {
            let upgraded = try ModelContainerFactory.make(url: storeURL)
            upgraded.mainContext.insert(counter.makeRecord())
            upgraded.mainContext.insert(goal.makeRecord())
            try upgraded.mainContext.save()
        }
        try autoreleasepool {
            let reopened = try ModelContainerFactory.make(url: storeURL)
            let context = reopened.mainContext
            let settings = try AppSettings.current(in: context)
            #expect(!settings.decisionsModuleEnabled)
            #expect(!settings.decisionReviewNotifications)
            #expect(!settings.decisionLockEnabled)
            #expect(try context.fetchCount(FetchDescriptor<DecisionRecord>()) == 0)
            #expect(try context.fetchCount(FetchDescriptor<LocalTask>()) == 1)
            #expect(try StudyGoalBackup.collect(in: context) == [goal])
            #expect(!settings.counterModuleEnabled)
            #expect(try context.fetch(FetchDescriptor<CounterRecord>()).map(CounterRow.init) == [counter])
            #expect(!settings.studyGoalsModuleEnabled && !settings.recallModuleEnabled)
        }
    }

    @MainActor private func verifyUpgrade(at storeURL: URL, plan: PersonalIssuePlan, includingPersonalPlans: Bool) throws {
        // Reopen the exact on-disk file with the current TagwerkSchemaV1 container (no reset, no recovery).
        let upgraded = try ModelContainerFactory.make(url: storeURL)
        let context = upgraded.mainContext
        let plans = SwiftDataPersonalIssuePlans(container: upgraded)
        #expect(try plans.plans(viewerID: "other").isEmpty)
        let expected = includingPersonalPlans ? ["issue": plan] : [:]
        #expect(try plans.plans(viewerID: "viewer") == expected)
        if !includingPersonalPlans {
            try plans.set(plan, viewerID: "viewer", issueID: "issue")
            #expect(try plans.plans(viewerID: "viewer") == ["issue": plan])
        }

        let tasks = try context.fetch(FetchDescriptor<LocalTask>())
        #expect(tasks.map(\.title) == ["Alt-Aufgabe 3a02f96a"])

        let notes = try context.fetch(FetchDescriptor<NoteRecord>())
        #expect(notes.count == 1)
        #expect(notes.first?.text == "Geschützte Alt-Notiz")
        #expect(notes.first?.isLocked == true)

        #expect(try context.fetchCount(FetchDescriptor<DayAssignment>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<FriendRecord>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<HabitRecord>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<FinanceAccountRecord>()) == 1)

        let settings = try AppSettings.current(in: context)
        #expect(settings.setupCompleted)
        #expect(!settings.decisionsModuleEnabled && !settings.decisionLockEnabled)
        #expect(try context.fetchCount(FetchDescriptor<DecisionRecord>()) == 0)
        #expect(settings.noteLockEnabled)
        #expect(settings.noteLockPrivateFolders)
        #expect(settings.financeEnabled)
        #expect(settings.adviceEnabled)
        #expect(settings.bufferMinutes == 25)
        #expect(settings.selectedProjectIDs == (includingPersonalPlans ? [] : ["shared"]))
        #expect(settings.jiraSelections["site"] == (includingPersonalPlans ? ["site:board:7"] : []))
        #expect(settings.remoteManualSelectionsData == nil)
        #expect(RemoteSelection(active: settings.selectedProjectIDs.map(Set.init), remembered: nil).mode == .manual)
        #expect(RemoteSelection(active: settings.jiraSelections["site"].map(Set.init), remembered: nil).mode == .manual)
        #expect(settings.appleModelFallbackEnabled)
        #expect(settings.moduleSetupVersion == 0)
        #expect(!settings.decisionReviewNotifications)

        // Existing-install classification upgrades cleanly without forcing fresh onboarding.
        let modules = ModuleController(settings: settings, context: context)
        modules.classifyInitialInstall(freshInstall: false)
        #expect(!modules.needsInitialSelection)
        #expect(settings.moduleSetupVersion == 2)
        #expect(modules.isEnabled(.remote))
        #expect(modules.isEnabled(.notes))
        #expect(modules.isEnabled(.finance))
        #expect(modules.isEnabled(.advice))
        #expect(modules.isEnabled(.bibleStudy))
        #expect(!modules.isEnabled(.studyGoals))
        #expect(try context.fetchCount(FetchDescriptor<StudyGoalRecord>()) == 0)
    }

    @Test @MainActor func storeRecovery_archivesSidecarsAndAllowsFreshStore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("broken.store")
        let walURL = URL(fileURLWithPath: storeURL.path + "-wal")
        try Data("corrupted".utf8).write(to: storeURL)
        try Data("wal".utf8).write(to: walURL)

        let export = try StoreRecovery.prepareExportFolder(storeURL: storeURL, into: directory)
        #expect(FileManager.default.fileExists(atPath: export.appendingPathComponent("broken.store").path))
        #expect(FileManager.default.fileExists(atPath: export.appendingPathComponent("broken.store-wal").path))

        let archive = try #require(try StoreRecovery.archiveAndReset(storeURL: storeURL, recoveryRoot: directory.appendingPathComponent("recovery")))
        #expect(!FileManager.default.fileExists(atPath: storeURL.path))
        #expect(!FileManager.default.fileExists(atPath: walURL.path))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("broken.store").path))

        try autoreleasepool {
            let fresh = try ModelContainerFactory.make(url: storeURL)
            #expect(try fresh.mainContext.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        }
    }

    private static func inspectSchema(at storeURL: URL) throws -> (tables: Set<String>, columns: Set<String>) {
        var handle: OpaquePointer?
        let opened = sqlite3_open_v2(storeURL.path, &handle, SQLITE_OPEN_READONLY, nil)
        defer { if let handle { sqlite3_close(handle) } }

        func failure(_ operation: String, _ code: Int32) -> NSError {
            let message = String(cString: sqlite3_errstr(code))
            return NSError(domain: "SQLite", code: Int(code),
                           userInfo: [NSLocalizedDescriptionKey: "\(operation) failed (\(code)): \(message)"])
        }

        guard opened == SQLITE_OK, let db = handle else { throw failure("Open legacy store", opened) }
        let timeout = sqlite3_busy_timeout(db, 2_000)
        guard timeout == SQLITE_OK else { throw failure("Set busy timeout", timeout) }

        func names(_ query: String) throws -> Set<String> {
            var statement: OpaquePointer?
            let prepared = sqlite3_prepare_v2(db, query, -1, &statement, nil)
            guard prepared == SQLITE_OK, let statement else { throw failure("Prepare \(query)", prepared) }
            defer { sqlite3_finalize(statement) }
            var result: Set<String> = []
            while true {
                let step = sqlite3_step(statement)
                switch step {
                case SQLITE_ROW:
                    if let name = sqlite3_column_text(statement, 0) {
                        result.insert(String(cString: name).uppercased())
                    }
                case SQLITE_DONE:
                    return result
                default:
                    throw failure("Read \(query)", step)
                }
            }
        }

        let tables = try names("SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'Z%' AND substr(name, 1, 2) != 'Z_'")
        let columns = try names("SELECT name FROM pragma_table_info('ZAPPSETTINGS')")
        return (tables, columns)
    }
}
