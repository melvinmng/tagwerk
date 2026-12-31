import Foundation
import SwiftData
import Testing
@testable import Tagwerk

/// Freeze the two modified entities at 2b276eec so the fixture exercises column additions too.
private enum PreSleepSchema: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        let legacy: [any PersistentModel.Type] = [AppSettings.self, FocusSessionRecord.self]
        return legacy + ModelContainerFactory.preSleepModelTypes.filter {
            $0 != Tagwerk.AppSettings.self && $0 != Tagwerk.FocusSessionRecord.self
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
        var remoteManualSelectionsData: Data? = nil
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
        var appleModelFallbackEnabled: Bool = true
        var moduleSetupVersion: Int = 0
        var remoteModuleEnabled: Bool? = nil
        var notesModuleEnabled: Bool? = nil
        var shoppingModuleEnabled: Bool? = nil
        var captureModuleEnabled: Bool? = nil
        var alarmModuleEnabled: Bool? = nil
        var friendsModuleEnabled: Bool? = nil
        var experimentsModuleEnabled: Bool? = nil
        var booksModuleEnabled: Bool = false
        var booksInEvening: Bool = false
        var journalModuleEnabled: Bool? = nil
        var bibleStudyModuleEnabled: Bool? = nil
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

    @Model
    final class FocusSessionRecord {
        @Attribute(.unique) var id: UUID = UUID()
        var taskKey: String? = nil
        var blockEventID: String? = nil
        var title: String = ""
        var start: Date = Date.distantPast
        var pausesJSON: Data? = nil
        var pausedSince: Date? = nil
        var skipsJSON: Data? = nil
        var settingsJSON: Data? = nil
        var endedAt: Date? = nil
        var outcomeRaw: String? = nil
        var focusedSeconds: Int = 0
        var activityID: String? = nil

        init() {}
    }
}

@MainActor
struct SleepPersistenceTests {
    private let suite: String
    private let defaults: UserDefaults
    private let start = Date(timeIntervalSinceReferenceDate: 82_800.125)

    init() throws {
        let suite = UUID().uuidString
        self.suite = suite
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func cleanUp() { defaults.removePersistentDomain(forName: suite) }

    @Test func previousVersionedStoreUpgradesMigratesAndReopensWithoutReplayingDeletedNights() throws {
        let directory = URL.temporaryDirectory.appending(path: suite)
        defer { cleanUp(); try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "old.store")
        let focusID = UUID()
        try autoreleasepool {
            let schema = Schema(versionedSchema: PreSleepSchema.self)
            #expect(!schema.entities.contains { $0.name == "SleepNightRecord" })
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let old = try ModelContainer(for: schema, configurations: config)
            old.mainContext.insert(LocalTask(title: "Migration sample"))
            let settings = PreSleepSchema.AppSettings()
            settings.bufferMinutes = 23
            settings.noteLockEnabled = true
            settings.noteLockPrivateFolders = true
            old.mainContext.insert(settings)
            let focus = PreSleepSchema.FocusSessionRecord()
            focus.id = focusID
            focus.title = "Focus sample"
            focus.start = start
            focus.endedAt = start.addingTimeInterval(900)
            focus.focusedSeconds = 900
            focus.outcomeRaw = "completed"
            old.mainContext.insert(focus)
            try old.mainContext.save()
        }

        let data = Data("""
        [
          {"id":"00000000-0000-0000-0000-000000000001","start":82800.125,"end":115200.5,"snores":7},
          {"id":"00000000-0000-0000-0000-000000000002","start":100,"end":200},
          {"id":"00000000-0000-0000-0000-000000000001","start":82800.125,"end":115200.5,"snores":7}
        ]
        """.utf8)
        let expected = Array(try JSONDecoder().decode([Night].self, from: data).prefix(2))
        defaults.set(data, forKey: "wake.nights")
        try autoreleasepool {
            let upgraded = try ModelContainerFactory.make(url: url)
            let history = SleepHistoryStore(context: upgraded.mainContext)
            let session = SleepSession(history: history, defaults: defaults)
            #expect(!session.historyError)
            #expect(session.nights == expected)
            #expect(session.nights.first?.timeZoneID == nil)
            #expect(defaults.object(forKey: "wake.nights") == nil)
            // Simulate process termination after the save but before clearing defaults.
            defaults.set(data, forKey: "wake.nights")
        }
        try autoreleasepool {
            let reopened = try ModelContainerFactory.make(url: url)
            let history = SleepHistoryStore(context: reopened.mainContext)
            try history.migrate(defaults: defaults)
            #expect(try history.nights() == expected)
            try history.remove([expected[0]])
        }
        try autoreleasepool {
            let reopened = try ModelContainerFactory.make(url: url)
            let context = reopened.mainContext
            let session = SleepSession(history: SleepHistoryStore(context: context), defaults: defaults)
            #expect(session.nights == [expected[1]])
            #expect(try context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Migration sample"])
            let settings = try AppSettings.current(in: context)
            #expect(settings.bufferMinutes == 23)
            #expect(settings.noteLockEnabled && settings.noteLockPrivateFolders)
            #expect(!settings.deadlineForecastEnabled && !settings.recallModuleEnabled)
            #expect(!settings.decisionsModuleEnabled && !settings.decisionReviewNotifications)
            #expect(!settings.decisionLockEnabled && !settings.studyGoalsModuleEnabled)
            let sessions = try context.fetch(FetchDescriptor<FocusSessionRecord>())
            #expect(sessions.count == 1)
            let focus = try #require(sessions.first)
            #expect(focus.id == focusID && focus.title == "Focus sample")
            #expect(focus.start == start && focus.endedAt == start.addingTimeInterval(900))
            #expect(focus.focusedSeconds == 900 && focus.outcomeRaw == "completed")
            #expect(focus.readingID == nil && focus.profileJSON == nil)
        }
    }

    @Test func corruptMalformedOrConflictingLegacyDataIsNeverRewrittenOrPartiallyImported() throws {
        defer { cleanUp() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        let first = Night(start: start, end: start.addingTimeInterval(10), snores: nil)
        let second = Night(start: start, end: first.end, snores: 0)
        let conflict = Night(id: first.id, start: start, end: first.end, snores: 8)
        let invalid = Night(start: first.end, end: start, snores: nil)
        let encoder = JSONEncoder()
        let foreign = Data(#"[{"id":"00000000-0000-0000-0000-000000000003","start":100,"end":200,"source":"healthKit"}]"#.utf8)
        let cases: [Any] = ["wrong type", Data("[{".utf8), foreign, try encoder.encode([second, invalid]),
                            try encoder.encode([second, first, conflict])]
        for value in cases {
            defaults.set(value, forKey: "wake.nights")
            let session = SleepSession(history: history, defaults: defaults)
            #expect(session.historyError)
            #expect(throws: SleepHistoryStore.Failure.pendingMigration) { try session.requireCompleteHistory() }
            #expect(try history.nights().isEmpty)
            if let data = value as? Data { #expect(defaults.data(forKey: "wake.nights") == data) }
            else { #expect(defaults.string(forKey: "wake.nights") == "wrong type") }
        }
        try history.insert([first])
        let data = try encoder.encode([second, conflict])
        defaults.set(data, forKey: "wake.nights")
        #expect(throws: SleepHistoryStore.Failure.conflictingID) { try history.migrate(defaults: defaults) }
        #expect(try history.nights() == [first])
        #expect(defaults.data(forKey: "wake.nights") == data)
    }

    @Test func saveFailureRollsBackOnlySleepAndRetryPreservesBothDistinctRecordings() throws {
        defer { cleanUp() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let first = Night(start: start, end: start.addingTimeInterval(3600), snores: 0)
        let second = Night(start: first.start, end: first.end, snores: nil)
        let data = try JSONEncoder().encode([first, second])
        defaults.set(data, forKey: "wake.nights")
        context.insert(LocalTask(title: "Unrelated pending task"))
        let failing = SleepHistoryStore(context: context, save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        let session = SleepSession(history: failing, defaults: defaults)
        #expect(session.historyError)
        #expect(defaults.data(forKey: "wake.nights") == data)
        #expect(try failing.nights().isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<LocalTask>()) == 1)
        let retry = SleepSession(history: SleepHistoryStore(context: context), defaults: defaults)
        #expect(!retry.historyError)
        #expect(Set(retry.nights.map(\.id)) == Set([first.id, second.id]))
        #expect(retry.nights.contains(first) && retry.nights.contains(second))
        #expect(defaults.object(forKey: "wake.nights") == nil)
    }

    @Test func failedStopRetriesWithExactEndAndIDAndBlocksIncompleteArchives() throws {
        defer { cleanUp() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let end = start.addingTimeInterval(30)
        defaults.set(start, forKey: "wake.sleepStart")
        let failing = SleepHistoryStore(context: context, save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        let session = SleepSession(history: failing, defaults: defaults, now: { end })
        session.stop()
        session.stop()
        #expect(session.start == nil && session.historyError)
        #expect(try failing.nights().isEmpty)
        #expect(throws: SleepHistoryStore.Failure.pendingMigration) { try session.requireCompleteHistory() }
        let pending = try #require(defaults.data(forKey: "wake.pendingNight"))
        let original = try JSONDecoder().decode(Night.self, from: pending)
        #expect(original.end == end)
        let retry = SleepSession(history: SleepHistoryStore(context: context), defaults: defaults)
        try retry.requireCompleteHistory()
        #expect(retry.start == nil && retry.nights == [original])
        #expect(defaults.object(forKey: "wake.pendingNight") == nil)
    }

    @Test func trimDeleteAndUndoUseIdentityAndNeverOverwriteLaterChanges() throws {
        defer { cleanUp() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        let original = Night(start: start, end: start.addingTimeInterval(3600), snores: 8, timeZoneID: "Europe/Berlin")
        let later = Night(start: original.end, end: original.end.addingTimeInterval(3600), snores: nil)
        try history.insert([original])
        let session = SleepSession(history: history, defaults: defaults)
        let first = try #require(session.shorten(original, to: start.addingTimeInterval(1800)))
        try history.insert([later])
        session.reloadHistory()
        session.undoTrim(first)
        #expect(try history.nights() == [later, original])
        let next = try #require(session.shorten(original, to: start.addingTimeInterval(600)))
        let last = try #require(session.shorten(next.shortened, to: start.addingTimeInterval(300)))
        session.undoTrim(next)
        #expect(try history.nights() == [later, last.shortened])
        #expect(last.shortened.snores == 8 && last.shortened.timeZoneID == original.timeZoneID)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        session.delete([last.shortened, later], undo: undo)
        #expect(try history.nights().isEmpty)
        undo.perform()
        #expect(try history.nights() == [later, last.shortened])
        session.delete([later], undo: undo)
        session.reloadHistory(afterReplacement: true)
        undo.perform()
        #expect(try history.nights() == [last.shortened])
        let failing = SleepHistoryStore(context: container.mainContext, save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        let failed = SleepSession(history: failing, defaults: defaults)
        failed.delete([last.shortened], undo: undo)
        #expect(failed.historyError && undo.notice == nil)
        #expect(failed.nights == [last.shortened])
        #expect(try history.nights() == failed.nights)
    }

    @Test func wakeIntervalsUseAbsoluteInstantsAcrossTimeZonesAndBothClockChanges() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
            let midnight = try #require(berlin.date(from: DateComponents(year: 2026, month: month, day: day)))
            let tomorrow = try #require(berlin.date(byAdding: .day, value: 1, to: midnight))
            let morning = try #require(berlin.date(bySettingHour: 7, minute: 0, second: 0, of: midnight))
            let boundary = Night(start: midnight.addingTimeInterval(-3600), end: midnight, snores: 0)
            let night = Night(start: boundary.start, end: morning, snores: nil, timeZoneID: berlin.timeZone.identifier)
            let next = Night(start: morning, end: tomorrow, snores: nil)
            try history.insert([boundary, next, night])
            #expect(tomorrow.timeIntervalSince(midnight) == Double(hours * 3600))
            #expect(night.duration == Double((hours - 16) * 3600))
            #expect(try history.nights(endingIn: midnight..<tomorrow) == [night, boundary])
            var pacific = berlin
            pacific.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
            let localDay = try #require(pacific.dateInterval(of: .day, for: morning))
            #expect(try history.nights(endingIn: localDay.start..<localDay.end) == [night, boundary])
            #expect(try history.nights(endingIn: tomorrow..<tomorrow.addingTimeInterval(1)) == [next])
        }
    }
}
