import Foundation
import SwiftData
import TagwerkCore

struct AppSettingsBackup: Codable, Equatable {
    var workdayStartMinutes: Int
    var workdayEndMinutes: Int
    var lunchStartMinutes: Int
    var lunchDurationMinutes: Int
    var bufferMinutes: Int
    var leadTimeMinutes: Int
    var deadlineCalendarNotifications: Bool
    var jiraTaskNotifications: Bool?
    var jiraSelectionsData: Data?
    var githubTaskNotifications: Bool
    var reminderTaskNotifications: Bool
    var localTaskNotifications: Bool
    var selectedCalendarIDs: [String]?
    var selectedReminderListIDs: [String]?
    var setupCompleted: Bool
    var selectedProjectIDs: [String]?
    var remoteManualSelectionsData: Data?
    var weekScheduleData: Data?
    var planCalendarID: String?
    var deadlineCalendarIDs: [String]?
    var defaultTaskMinutes: Int
    var defaultEventMinutes: Int?
    var mergeDuplicateEvents: Bool
    var dayTimelineStyle: String
    var prefersTimelineList: Bool
    var aiModelSlug: String?
    var appleModelFallbackEnabled: Bool?
    var remoteModuleEnabled: Bool?
    var notesModuleEnabled: Bool?
    var shoppingModuleEnabled: Bool?
    var captureModuleEnabled: Bool?
    var alarmModuleEnabled: Bool?
    var friendsModuleEnabled: Bool?
    var experimentsModuleEnabled: Bool?
    var journalModuleEnabled: Bool?
    var bibleStudyModuleEnabled: Bool?
    var aiReasoningEffort: String?
    var aiWorkAhead: Bool
    var aiLongerDays: String
    var aiPlanningRulesData: Data?
    var goalKilocalories: Int
    var goalWaterMilliliters: Int
    var goalWorkoutsPerWeek: Int
    var goalWorkoutMinutesPerWeek: Int
    var goalStepsPerDay: Int
    var workoutGoalMigrated: Bool
    var proteinGoalEnabled: Bool
    var goalProteinGrams: Int
    /// Optional, so a backup written before the goal plans still decodes; a missing value keeps the device's value.
    var goalPlansMigrated: Bool?
    var activityCreditPercent: Int?
    var countsForeignNutrition: Bool?
    /// Optional, so a file written before the online search still opens; a missing value keeps the device's value.
    var foodLookupConsent: Bool?
    var foodLookupContact: String?
    var saturatedFatEnabled: Bool?
    var saltEnabled: Bool?
    var bodyFatEnabled: Bool?
    var morningWeightEnabled: Bool?
    var adviceEnabled: Bool?
    var adviceShowsInMorning: Bool?
    var adviceShowsInPlan: Bool?
    /// Optional, so a file written before the friends still opens; a missing value keeps the device's value. The day of the
    /// morning suggestion is not part of the backup (like `adviceSeenDayKey`).
    var friendCloseDays: Int?
    var friendFriendsDays: Int?
    var friendAcquaintancesDays: Int?
    var friendMorningSuggestionEnabled: Bool?
    var friendEveningQuestionEnabled: Bool?
    var friendCalendarSuggestionsEnabled: Bool?
    /// Optional, so a file written before "Warte auf" still opens; a missing value keeps the device's value.
    var waitingSectionExpanded: Bool?
    var waitingFollowUpNotifications: Bool?
    var waitingDefaultFollowUpDays: Int?
    var mealEstimationConsent: Bool
    var shoppingListID: String?
    var shoppingSuggestionDismissed: Bool
    var shoppingCategoriesSeeded: Bool
    var shoppingSortConsent: Bool
    /// Optional, so a backup written before the consent was versioned still decodes; it then counts as the old text (0) and the
    /// user is asked once more.
    var shoppingSortConsentVersion: Int?
    /// Added with "Rezept hinzufügen"; files without it read as `nil`, which leaves the setting as it is.
    var shoppingRecipeConsent: Bool?
    /// Added with the mail summary (#166); files without it read as `nil`, which leaves the setting as it is.
    var mailSummaryConsent: Bool?
    /// Added with the assistant's access to notes (#173); files without it read as `nil`, which leaves the setting as it is.
    var noteAssistantConsent: Bool?
    var healthCardDismissed: Bool
    var showsIntakeInPlan: Bool
    var widgetShowsNutrition: Bool
    var bedtimeMinutes: Int
    var eveningRemindersEnabled: Bool
    var morningReminderEnabled: Bool
    var morningReminderMinutes: Int
    /// Optional, so a backup written before the weekly planning reminder still decodes; a missing value keeps the default.
    var weekPlanningReminderEnabled: Bool?
    var weekPlanningReminderWeekday: Int?
    var weekPlanningReminderMinutes: Int?
    /// Optional, so a backup written before the repository picker remembered its last choices still decodes.
    var recentRepositories: [String]?
    /// Optional, so a backup written before the choice of the place of Bible Study still decodes; a missing value keeps the default.
    var bibleStudyOfferRaw: String?
    /// Optional, so a backup written before the reminder of Bible Study still decodes; a missing value keeps the default. The day
    /// of "Heute nicht" and the snooze of the suggestion are left out on purpose.
    var bibleStudyReminderEnabled: Bool?
    var bibleStudyReminderTimesData: Data?
    var bibleStudyReminderShowsPassage: Bool?
    /// Optional, so a backup written before the focus timer settings were part of it still decodes; a missing value keeps the default.
    var focusWorkMinutes: Int?
    var focusShortBreakMinutes: Int?
    var focusLongBreakMinutes: Int?
    var focusRounds: Int?
    var focusUsesPomodoro: Bool?
    /// Optional, so a backup written before the start sheet still decodes; a missing value keeps the default.
    var focusAsksDurationAtStart: Bool?
    var focusLastStartMinutes: Int?
    var effortHistoryInPlanning: Bool?
    /// Optional, so a backup written before the recipe language existed still decodes; a missing value keeps "auto".
    var recipeLanguage: String?
    /// Optional, so a backup written before the separate answer and shopping languages still decodes. A missing answer language
    /// is derived again from the restored dictation language; a missing shopping language keeps the device's value.
    var voiceAnswerLanguage: String?
    var shoppingLanguage: String?
    /// Optional, so a backup written before the adjustable drink portions still decodes; a missing value keeps the device's portions.
    var drinkPresets: [Int]?
    /// Optional, so a backup written before the goal planning still decodes. The body values the user typed (height, birth year,
    /// sex of the formula) are part of it; what Health delivered is not, it is read again.
    var bodyHeightCm: Int?
    var birthYear: Int?
    var formulaSexRaw: String?
    /// Optional, so a backup written before the editable body values still decodes; the fields whose typed value wins over Health.
    var bodyOverridesRaw: String?
    /// Optional, so a backup written before the goal planning still decodes; a missing value restores the consent as off.
    var goalPlanningConsent: Bool?
    var showsRoutinesInPlan: Bool
    var noteSuggestionConsent: Bool
    var noteSortOrderRaw: String
    /// Optional, so a backup written before the sort direction and the date groups existed still decodes; a missing value keeps
    /// the device's value.
    var noteSortAscending: Bool?
    var noteGroupsByDate: Bool?
    var backupIncludesPrivateNotes: Bool
    var voiceInputEnabled: Bool
    var voiceExplained: Bool
    var voiceRecognitionLanguage: String
    var voiceReadAloud: String
    var voiceGermanVoiceID: String?
    var voiceEnglishVoiceID: String?
    var voiceRate: Double
    var voiceAnnounceActions: Bool
    var voiceModeSendDelay: Double
    var voiceModeSilenceLimit: Double
    var voiceModeExplained: Bool
    /// Optional, so a file from before flexible reminders still opens (it restores the defaults derived from the lead time).
    var reminderDefaultsData: Data?
    var quietHoursEnabled: Bool?
    var quietHoursStartsAtBedtime: Bool?
    var quietStartMinutes: Int?
    var quietEndMinutes: Int?
    var travelTimeEnabled: Bool?
    var homeAddress: String?
    var homeLatitude: Double?
    var homeLongitude: Double?
    var travelTransportRaw: String?
    var travelShowsReturn: Bool?
    /// Optional, so a file written before the day planner still opens; a missing value keeps the settings of the device. A file
    /// written now always carries the field, with the standard settings written out, so a restore puts the defaults back.
    var dayPlannerSettingsData: Data?

    init(_ record: AppSettings) {
        reminderDefaultsData = record.reminderDefaultsData
        workdayStartMinutes = record.workdayStartMinutes
        workdayEndMinutes = record.workdayEndMinutes
        lunchStartMinutes = record.lunchStartMinutes
        lunchDurationMinutes = record.lunchDurationMinutes
        bufferMinutes = record.bufferMinutes
        leadTimeMinutes = record.leadTimeMinutes
        deadlineCalendarNotifications = record.deadlineCalendarNotifications
        jiraTaskNotifications = record.jiraTaskNotifications
        jiraSelectionsData = record.jiraSelectionsData ?? Data("{}".utf8)
        githubTaskNotifications = record.githubTaskNotifications
        reminderTaskNotifications = record.reminderTaskNotifications
        localTaskNotifications = record.localTaskNotifications
        selectedCalendarIDs = record.selectedCalendarIDs
        selectedReminderListIDs = record.selectedReminderListIDs
        setupCompleted = record.setupCompleted
        selectedProjectIDs = record.selectedProjectIDs
        remoteManualSelectionsData = record.remoteManualSelectionsData
        weekScheduleData = record.weekScheduleData
        planCalendarID = record.planCalendarID
        deadlineCalendarIDs = record.deadlineCalendarIDs
        defaultTaskMinutes = record.defaultTaskMinutes
        defaultEventMinutes = record.defaultEventMinutes
        mergeDuplicateEvents = record.mergeDuplicateEvents
        dayTimelineStyle = record.dayTimelineStyle
        prefersTimelineList = record.prefersTimelineList
        aiModelSlug = record.aiModelSlug
        appleModelFallbackEnabled = record.appleModelFallbackEnabled
        remoteModuleEnabled = record.remoteModuleEnabled
        notesModuleEnabled = record.notesModuleEnabled
        shoppingModuleEnabled = record.shoppingModuleEnabled
        captureModuleEnabled = record.captureModuleEnabled
        alarmModuleEnabled = record.alarmModuleEnabled
        friendsModuleEnabled = record.friendsModuleEnabled
        experimentsModuleEnabled = record.experimentsModuleEnabled
        journalModuleEnabled = record.journalModuleEnabled
        bibleStudyModuleEnabled = record.bibleStudyModuleEnabled
        aiReasoningEffort = record.aiReasoningEffort
        aiWorkAhead = record.aiWorkAhead
        aiLongerDays = record.aiLongerDays
        aiPlanningRulesData = record.aiPlanningRulesData
        goalKilocalories = record.goalKilocalories
        goalWaterMilliliters = record.goalWaterMilliliters
        goalWorkoutsPerWeek = record.goalWorkoutsPerWeek
        goalWorkoutMinutesPerWeek = record.goalWorkoutMinutesPerWeek
        goalStepsPerDay = record.goalStepsPerDay
        workoutGoalMigrated = record.workoutGoalMigrated
        proteinGoalEnabled = record.proteinGoalEnabled
        goalProteinGrams = record.goalProteinGrams
        goalPlansMigrated = record.goalPlansMigrated
        activityCreditPercent = record.activityCreditPercent
        countsForeignNutrition = record.countsForeignNutrition
        foodLookupConsent = record.foodLookupConsent
        foodLookupContact = record.foodLookupContact
        saturatedFatEnabled = record.saturatedFatEnabled
        saltEnabled = record.saltEnabled
        bodyFatEnabled = record.bodyFatEnabled
        morningWeightEnabled = record.morningWeightEnabled
        adviceEnabled = record.adviceEnabled
        adviceShowsInMorning = record.adviceShowsInMorning
        adviceShowsInPlan = record.adviceShowsInPlan
        friendCloseDays = record.friendCloseDays
        friendFriendsDays = record.friendFriendsDays
        friendAcquaintancesDays = record.friendAcquaintancesDays
        friendMorningSuggestionEnabled = record.friendMorningSuggestionEnabled
        friendEveningQuestionEnabled = record.friendEveningQuestionEnabled
        friendCalendarSuggestionsEnabled = record.friendCalendarSuggestionsEnabled
        waitingSectionExpanded = record.waitingSectionExpanded
        waitingFollowUpNotifications = record.waitingFollowUpNotifications
        waitingDefaultFollowUpDays = record.waitingDefaultFollowUpDays
        mealEstimationConsent = record.mealEstimationConsent
        shoppingListID = record.shoppingListID
        shoppingSuggestionDismissed = record.shoppingSuggestionDismissed
        shoppingCategoriesSeeded = record.shoppingCategoriesSeeded
        shoppingSortConsent = record.shoppingSortConsent
        shoppingSortConsentVersion = record.shoppingSortConsentVersion
        shoppingRecipeConsent = record.shoppingRecipeConsent
        mailSummaryConsent = record.mailSummaryConsent
        noteAssistantConsent = record.noteAssistantConsent
        healthCardDismissed = record.healthCardDismissed
        showsIntakeInPlan = record.showsIntakeInPlan
        widgetShowsNutrition = record.widgetShowsNutrition
        bedtimeMinutes = record.bedtimeMinutes
        eveningRemindersEnabled = record.eveningRemindersEnabled
        morningReminderEnabled = record.morningReminderEnabled
        morningReminderMinutes = record.morningReminderMinutes
        weekPlanningReminderEnabled = record.weekPlanningReminderEnabled
        weekPlanningReminderWeekday = record.weekPlanningReminderWeekday
        weekPlanningReminderMinutes = record.weekPlanningReminderMinutes
        recentRepositories = record.recentRepositories
        bibleStudyOfferRaw = record.bibleStudyOfferRaw
        bibleStudyReminderEnabled = record.bibleStudyReminderEnabled
        bibleStudyReminderTimesData = record.bibleStudyReminderTimesData
        bibleStudyReminderShowsPassage = record.bibleStudyReminderShowsPassage
        focusWorkMinutes = record.focusWorkMinutes
        focusShortBreakMinutes = record.focusShortBreakMinutes
        focusLongBreakMinutes = record.focusLongBreakMinutes
        focusRounds = record.focusRounds
        focusUsesPomodoro = record.focusUsesPomodoro
        focusAsksDurationAtStart = record.focusAsksDurationAtStart
        focusLastStartMinutes = record.focusLastStartMinutes
        effortHistoryInPlanning = record.effortHistoryInPlanning
        recipeLanguage = record.recipeLanguage
        voiceAnswerLanguage = record.voiceAnswerLanguage
        shoppingLanguage = record.shoppingLanguage
        drinkPresets = record.drinkPresets
        bodyHeightCm = record.bodyHeightCm
        birthYear = record.birthYear
        formulaSexRaw = record.formulaSexRaw
        bodyOverridesRaw = record.bodyOverridesRaw
        goalPlanningConsent = record.goalPlanningConsent
        showsRoutinesInPlan = record.showsRoutinesInPlan
        noteSuggestionConsent = record.noteSuggestionConsent
        noteSortOrderRaw = record.noteSortOrderRaw
        noteSortAscending = record.noteSortAscending
        noteGroupsByDate = record.noteGroupsByDate
        backupIncludesPrivateNotes = record.backupIncludesPrivateNotes
        voiceInputEnabled = record.voiceInputEnabled
        voiceExplained = record.voiceExplained
        voiceRecognitionLanguage = record.voiceRecognitionLanguage
        voiceReadAloud = record.voiceReadAloud
        voiceGermanVoiceID = record.voiceGermanVoiceID
        voiceEnglishVoiceID = record.voiceEnglishVoiceID
        voiceRate = record.voiceRate
        voiceAnnounceActions = record.voiceAnnounceActions
        voiceModeSendDelay = record.voiceModeSendDelay
        voiceModeSilenceLimit = record.voiceModeSilenceLimit
        voiceModeExplained = record.voiceModeExplained
        quietHoursEnabled = record.quietHoursEnabled
        quietHoursStartsAtBedtime = record.quietHoursStartsAtBedtime
        quietStartMinutes = record.quietStartMinutes
        quietEndMinutes = record.quietEndMinutes
        travelTimeEnabled = record.travelTimeEnabled
        homeAddress = record.homeAddress
        homeLatitude = record.homeLatitude
        homeLongitude = record.homeLongitude
        travelTransportRaw = record.travelTransportRaw
        travelShowsReturn = record.travelShowsReturn
        dayPlannerSettingsData = record.dayPlannerSettingsData ?? DayPlannerSettings.standardData
    }

    /// Writes the values into the one settings record the app already holds; it is never replaced.
    func apply(to record: AppSettings) {
        record.reminderDefaultsData = reminderDefaultsData
        record.workdayStartMinutes = workdayStartMinutes
        record.workdayEndMinutes = workdayEndMinutes
        record.lunchStartMinutes = lunchStartMinutes
        record.lunchDurationMinutes = lunchDurationMinutes
        record.bufferMinutes = bufferMinutes
        record.leadTimeMinutes = leadTimeMinutes
        record.deadlineCalendarNotifications = deadlineCalendarNotifications
        if let jiraTaskNotifications { record.jiraTaskNotifications = jiraTaskNotifications }
        if let jiraSelectionsData, (try? JSONDecoder().decode([String: [String]].self, from: jiraSelectionsData)) != nil {
            record.jiraSelectionsData = jiraSelectionsData
        }
        record.githubTaskNotifications = githubTaskNotifications
        record.reminderTaskNotifications = reminderTaskNotifications
        record.localTaskNotifications = localTaskNotifications
        record.selectedCalendarIDs = selectedCalendarIDs
        record.selectedReminderListIDs = selectedReminderListIDs
        record.setupCompleted = setupCompleted
        record.selectedProjectIDs = selectedProjectIDs
        if let remoteManualSelectionsData {
            record.remoteManualSelectionsData = remoteManualSelectionsData
        }
        record.weekScheduleData = weekScheduleData
        record.planCalendarID = planCalendarID
        record.deadlineCalendarIDs = deadlineCalendarIDs
        record.defaultTaskMinutes = defaultTaskMinutes
        record.defaultEventMinutes = min(240, max(15, defaultEventMinutes ?? 60))
        record.mergeDuplicateEvents = mergeDuplicateEvents
        record.dayTimelineStyle = dayTimelineStyle
        record.prefersTimelineList = prefersTimelineList
        record.aiModelSlug = aiModelSlug
        if let appleModelFallbackEnabled { record.appleModelFallbackEnabled = appleModelFallbackEnabled }
        if let remoteModuleEnabled { record.remoteModuleEnabled = remoteModuleEnabled }
        if let notesModuleEnabled { record.notesModuleEnabled = notesModuleEnabled }
        if let shoppingModuleEnabled { record.shoppingModuleEnabled = shoppingModuleEnabled }
        if let captureModuleEnabled { record.captureModuleEnabled = captureModuleEnabled }
        if let alarmModuleEnabled { record.alarmModuleEnabled = alarmModuleEnabled }
        if let friendsModuleEnabled { record.friendsModuleEnabled = friendsModuleEnabled }
        if let experimentsModuleEnabled { record.experimentsModuleEnabled = experimentsModuleEnabled }
        if let journalModuleEnabled { record.journalModuleEnabled = journalModuleEnabled }
        if let bibleStudyModuleEnabled { record.bibleStudyModuleEnabled = bibleStudyModuleEnabled }
        record.aiReasoningEffort = aiReasoningEffort
        record.aiWorkAhead = aiWorkAhead
        record.aiLongerDays = aiLongerDays
        record.aiPlanningRulesData = aiPlanningRulesData
        record.goalKilocalories = goalKilocalories
        record.goalWaterMilliliters = goalWaterMilliliters
        record.goalWorkoutsPerWeek = goalWorkoutsPerWeek
        record.goalWorkoutMinutesPerWeek = goalWorkoutMinutesPerWeek
        record.goalStepsPerDay = goalStepsPerDay
        record.workoutGoalMigrated = workoutGoalMigrated
        record.proteinGoalEnabled = proteinGoalEnabled
        record.goalProteinGrams = goalProteinGrams
        if let goalPlansMigrated { record.goalPlansMigrated = goalPlansMigrated }
        if let activityCreditPercent { record.activityCreditPercent = activityCreditPercent }
        if let countsForeignNutrition { record.countsForeignNutrition = countsForeignNutrition }
        if let foodLookupConsent { record.foodLookupConsent = foodLookupConsent }
        if let foodLookupContact { record.foodLookupContact = foodLookupContact }
        if let saturatedFatEnabled { record.saturatedFatEnabled = saturatedFatEnabled }
        if let saltEnabled { record.saltEnabled = saltEnabled }
        if let bodyFatEnabled { record.bodyFatEnabled = bodyFatEnabled }
        if let morningWeightEnabled { record.morningWeightEnabled = morningWeightEnabled }
        if let adviceEnabled { record.adviceEnabled = adviceEnabled }
        if let adviceShowsInMorning { record.adviceShowsInMorning = adviceShowsInMorning }
        if let adviceShowsInPlan { record.adviceShowsInPlan = adviceShowsInPlan }
        if let friendCloseDays { record.friendCloseDays = FriendRhythm.clamped(friendCloseDays) }
        if let friendFriendsDays { record.friendFriendsDays = FriendRhythm.clamped(friendFriendsDays) }
        if let friendAcquaintancesDays { record.friendAcquaintancesDays = FriendRhythm.clamped(friendAcquaintancesDays) }
        if let friendMorningSuggestionEnabled { record.friendMorningSuggestionEnabled = friendMorningSuggestionEnabled }
        if let friendEveningQuestionEnabled { record.friendEveningQuestionEnabled = friendEveningQuestionEnabled }
        if let friendCalendarSuggestionsEnabled { record.friendCalendarSuggestionsEnabled = friendCalendarSuggestionsEnabled }
        if let waitingSectionExpanded { record.waitingSectionExpanded = waitingSectionExpanded }
        if let waitingFollowUpNotifications { record.waitingFollowUpNotifications = waitingFollowUpNotifications }
        if let waitingDefaultFollowUpDays {
            record.waitingDefaultFollowUpDays = min(max(waitingDefaultFollowUpDays, WaitingRule.allowedDefaultDays.lowerBound),
                                                    WaitingRule.allowedDefaultDays.upperBound)
        }
        record.mealEstimationConsent = mealEstimationConsent
        record.shoppingListID = shoppingListID
        record.shoppingSuggestionDismissed = shoppingSuggestionDismissed
        record.shoppingCategoriesSeeded = shoppingCategoriesSeeded
        record.shoppingSortConsent = shoppingSortConsent
        record.shoppingSortConsentVersion = shoppingSortConsentVersion ?? 0
        if let shoppingRecipeConsent { record.shoppingRecipeConsent = shoppingRecipeConsent }
        if let mailSummaryConsent { record.mailSummaryConsent = mailSummaryConsent }
        if let noteAssistantConsent { record.noteAssistantConsent = noteAssistantConsent }
        record.healthCardDismissed = healthCardDismissed
        record.showsIntakeInPlan = showsIntakeInPlan
        record.widgetShowsNutrition = widgetShowsNutrition
        record.bedtimeMinutes = bedtimeMinutes
        record.eveningRemindersEnabled = eveningRemindersEnabled
        record.morningReminderEnabled = morningReminderEnabled
        record.morningReminderMinutes = morningReminderMinutes
        if let weekPlanningReminderEnabled { record.weekPlanningReminderEnabled = weekPlanningReminderEnabled }
        if let weekPlanningReminderWeekday { record.weekPlanningReminderWeekday = weekPlanningReminderWeekday }
        if let weekPlanningReminderMinutes { record.weekPlanningReminderMinutes = weekPlanningReminderMinutes }
        if let recentRepositories { record.recentRepositories = recentRepositories }
        if let bibleStudyOfferRaw { record.bibleStudyOfferRaw = bibleStudyOfferRaw }
        if let bibleStudyReminderEnabled { record.bibleStudyReminderEnabled = bibleStudyReminderEnabled }
        if let bibleStudyReminderTimesData { record.bibleStudyReminderTimesData = bibleStudyReminderTimesData }
        if let bibleStudyReminderShowsPassage { record.bibleStudyReminderShowsPassage = bibleStudyReminderShowsPassage }
        if let focusWorkMinutes { record.focusWorkMinutes = focusWorkMinutes }
        if let focusShortBreakMinutes { record.focusShortBreakMinutes = focusShortBreakMinutes }
        if let focusLongBreakMinutes { record.focusLongBreakMinutes = focusLongBreakMinutes }
        if let focusRounds { record.focusRounds = focusRounds }
        if let focusUsesPomodoro { record.focusUsesPomodoro = focusUsesPomodoro }
        if let focusAsksDurationAtStart { record.focusAsksDurationAtStart = focusAsksDurationAtStart }
        if let focusLastStartMinutes { record.focusLastStartMinutes = focusLastStartMinutes }
        if let effortHistoryInPlanning { record.effortHistoryInPlanning = effortHistoryInPlanning }
        if let recipeLanguage { record.recipeLanguage = recipeLanguage }
        if let shoppingLanguage { record.shoppingLanguage = shoppingLanguage }
        if let drinkPresets { record.drinkPresets = drinkPresets }
        // An older file has no typed body values; the device keeps its own. Health values are device state and read again.
        if let bodyHeightCm { record.bodyHeightCm = bodyHeightCm }
        if let birthYear { record.birthYear = birthYear }
        if let formulaSexRaw { record.formulaSexRaw = formulaSexRaw }
        if let bodyOverridesRaw { record.bodyOverridesRaw = bodyOverridesRaw }
        // A file from before the goal planning never held this consent: it must not stay on from the device that is restored over.
        record.goalPlanningConsent = goalPlanningConsent ?? false
        record.showsRoutinesInPlan = showsRoutinesInPlan
        record.noteSuggestionConsent = noteSuggestionConsent
        record.noteSortOrderRaw = noteSortOrderRaw
        if let noteSortAscending { record.noteSortAscending = noteSortAscending }
        if let noteGroupsByDate { record.noteGroupsByDate = noteGroupsByDate }
        record.backupIncludesPrivateNotes = backupIncludesPrivateNotes
        record.voiceInputEnabled = voiceInputEnabled
        record.voiceExplained = voiceExplained
        record.voiceRecognitionLanguage = voiceRecognitionLanguage
        // Device state, not part of the backup: the restored list adopts its language again instead of offering a translation.
        record.shoppingItemsLanguage = nil
        // The answer language of an older backup is derived from the restored dictation language, once.
        record.voiceAnswerLanguage = voiceAnswerLanguage
        record.migrateVoiceAnswerLanguageIfNeeded()
        record.voiceReadAloud = voiceReadAloud
        record.voiceGermanVoiceID = voiceGermanVoiceID
        record.voiceEnglishVoiceID = voiceEnglishVoiceID
        record.voiceRate = voiceRate
        record.voiceAnnounceActions = voiceAnnounceActions
        record.voiceModeSendDelay = voiceModeSendDelay
        record.voiceModeSilenceLimit = voiceModeSilenceLimit
        record.voiceModeExplained = voiceModeExplained
        if let quietHoursEnabled { record.quietHoursEnabled = quietHoursEnabled }
        if let quietHoursStartsAtBedtime { record.quietHoursStartsAtBedtime = quietHoursStartsAtBedtime }
        if let quietStartMinutes { record.quietStartMinutes = quietStartMinutes }
        if let quietEndMinutes { record.quietEndMinutes = quietEndMinutes }
        if let travelTimeEnabled { record.travelTimeEnabled = travelTimeEnabled }
        if travelTimeEnabled != nil || homeAddress != nil || homeLatitude != nil || homeLongitude != nil {
            record.homeAddress = homeAddress
            record.homeLatitude = homeLatitude
            record.homeLongitude = homeLongitude
        }
        if let travelTransportRaw { record.travelTransportRaw = travelTransportRaw }
        if let travelShowsReturn { record.travelShowsReturn = travelShowsReturn }
        if let dayPlannerSettingsData { record.dayPlannerSettingsData = dayPlannerSettingsData }
    }
}

/// Everything in a backup file. Missing lists read as empty, so a file written by an older version still opens.
struct BackupEntities: Codable, Equatable {
    var settings: AppSettingsBackup?
    var localTasks: [LocalTaskBackup] = []
    var localOccurrenceCompletions: [LocalOccurrenceCompletionBackup] = []
    var dayAssignments: [DayAssignmentBackup] = []
    var dayOverrides: [DayOverrideBackup] = []
    var reminderEstimates: [ReminderEstimateBackup] = []
    var eventTaskLinks: [EventTaskLinkBackup] = []
    var recurringEffortValues: [RecurringEffortValueBackup] = []
    var recurringEffortOverrides: [RecurringEffortOverrideBackup] = []
    var recurringOccurrencesDone: [RecurringOccurrenceDoneBackup] = []
    var dayLunches: [DayLunchBackup] = []
    var eventAvailabilityMarks: [EventAvailabilityMarkBackup] = []
    var eventMergeDecisions: [EventMergeDecisionBackup] = []
    /// Manual travel times (F2). A file from before that read as an empty list: a restore then leaves no overrides, like the
    /// state the file was written in.
    var eventTravelOverrides: [EventTravelOverrideBackup] = []
    var reminderOverrides: [ReminderOverrideBackup] = []
    var eventDeadlineMarks: [EventDeadlineMarkBackup] = []
    var deadlineEventLinks: [DeadlineEventLinkBackup] = []
    var deadlineSuggestionDismissals: [DeadlineSuggestionDismissalBackup] = []
    var meals: [MealBackup] = []
    var drinks: [DrinkBackup] = []
    var workouts: [WorkoutBackup] = []
    /// Optional on purpose: a file written before the body weights has no list. `nil` means "the file says nothing about it", and a
    /// restore then leaves the weights of this device alone.
    var weights: [WeightBackup]?
    var shoppingCategories: [ShoppingCategoryBackup] = []
    var shoppingAssignments: [ShoppingAssignmentBackup] = []
    var notes: [NoteBackup] = []
    var noteFolders: [NoteFolderBackup] = []
    var noteAttachments: [NoteAttachmentBackup] = []
    var bibleStudySessions: [BibleStudySessionBackup] = []
    /// Reading plans (#239) are private like the sessions: with the switch off they are neither written nor replaced.
    var bibleReadingPlans: [BibleReadingPlanBackup] = []
    /// Friends and their contact history. Not private content in the sense of the switch: they are always written and always
    /// replaced, like the habits. A file written before the friends has no such lists and reads as "no friends".
    var friends: [FriendBackup] = []
    var friendContacts: [FriendContactBackup] = []
    /// The finance area: records and settings. Only an encrypted file holds them (`BackupService.makeBackupFile`); a plain file and a
    /// file from before the finance area read as empty lists and no settings, and the header (`includesFinance`) says whether a
    /// restore replaces the finance data of the device.
    var financeAccounts: [FinanceAccountBackup] = []
    var financeBalances: [FinanceBalanceBackup] = []
    var financeRecurring: [FinanceRecurringBackup] = []
    var financePlannedItems: [FinancePlannedItemBackup] = []
    var financeGoals: [FinanceGoalBackup] = []
    var financeCalculations: [FinanceCalculationBackup] = []
    var financeSettings: FinanceSettingsBackup?
    var habits: [HabitBackup] = []
    var habitChecks: [HabitCheckBackup] = []
    var routineDays: [RoutineDayBackup] = []
    var eveningChecklistItems: [EveningChecklistItemBackup] = []
    var focusMarks: [FocusMarkBackup] = []
    /// Optional on purpose: a file written before the focus data was part of the backup has no such lists. `nil` means "the file says
    /// nothing about it", and a restore then leaves the focus data of this device alone instead of wiping it.
    var focusSessions: [FocusSessionBackup]?
    var effortSamples: [EffortSampleBackup]?
    var weekReflections: [WeekReflectionBackup] = []
    /// Optional on purpose, like the focus data: a file written before the goal plans has no list. A restore then rebuilds the
    /// first plan from the restored single goals of the settings instead of keeping plans that do not match them.
    var goalPlans: [GoalPlanBackup]?
    /// Optional like the focus data: a file without the list leaves the stored Health values of this device alone.
    var dayHealth: [DayHealthBackup]?
    /// Optional like the focus data: a file written before "Meine Lebensmittel" has no list, and a restore then leaves the foods of this
    /// device alone instead of wiping them.
    var foods: [FoodBackup]?
    /// Optional like the focus data: a file written before the project progress has no activity log, and a restore then leaves the log
    /// of this device alone instead of wiping it.
    var taskActivities: [TaskActivityBackup]?
    /// Optional like the focus data: a file written before "Warte auf" has no list, and a restore then leaves the marks of this device
    /// alone instead of wiping them. An empty list is a statement: the marks of this device are replaced by none.
    var waitingMarks: [WaitingMarkBackup]?
    /// Optional like the focus data: a file written before the task load ratings has no list, and a restore then leaves the ratings of
    /// this device alone instead of wiping them.
    var taskLoads: [TaskLoadBackup]?
    /// Optional: alarm configurations stored outside SwiftData. Older files omit this list and leave existing alarms untouched.
    var wakePlans: [WakePlan]?
    /// Only encrypted archives carry this list. Missing preserves the local history.
    var sleepNights: [SleepNightBackup]?
    /// Only the encrypted writer supplies this group. Missing preserves the entire local collection.
    var recall: RecallArchive?
    /// Missing leaves both experiment tables intact. An encrypted empty list explicitly clears both.
    var experiments: [ExperimentBackup]?
    /// Older archives omit this key. An encrypted, explicitly empty list clears the library.
    var playbooks: [PlaybookBackup]?
    /// Encrypted archives only. Absence preserves all existing goals, an empty array clears them.
    var studyGoals: [StudyGoalBackup]?

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        settings = try container.decodeIfPresent(AppSettingsBackup.self, forKey: .settings)
        localTasks = try container.decodeIfPresent([LocalTaskBackup].self, forKey: .localTasks) ?? []
        localOccurrenceCompletions = try container.decodeIfPresent([LocalOccurrenceCompletionBackup].self, forKey: .localOccurrenceCompletions) ?? []
        dayAssignments = try container.decodeIfPresent([DayAssignmentBackup].self, forKey: .dayAssignments) ?? []
        dayOverrides = try container.decodeIfPresent([DayOverrideBackup].self, forKey: .dayOverrides) ?? []
        reminderEstimates = try container.decodeIfPresent([ReminderEstimateBackup].self, forKey: .reminderEstimates) ?? []
        eventTaskLinks = try container.decodeIfPresent([EventTaskLinkBackup].self, forKey: .eventTaskLinks) ?? []
        recurringEffortValues = try container.decodeIfPresent([RecurringEffortValueBackup].self, forKey: .recurringEffortValues) ?? []
        recurringEffortOverrides = try container.decodeIfPresent([RecurringEffortOverrideBackup].self, forKey: .recurringEffortOverrides) ?? []
        recurringOccurrencesDone = try container.decodeIfPresent([RecurringOccurrenceDoneBackup].self, forKey: .recurringOccurrencesDone) ?? []
        dayLunches = try container.decodeIfPresent([DayLunchBackup].self, forKey: .dayLunches) ?? []
        eventAvailabilityMarks = try container.decodeIfPresent([EventAvailabilityMarkBackup].self, forKey: .eventAvailabilityMarks) ?? []
        eventMergeDecisions = try container.decodeIfPresent([EventMergeDecisionBackup].self, forKey: .eventMergeDecisions) ?? []
        eventTravelOverrides = try container.decodeIfPresent([EventTravelOverrideBackup].self, forKey: .eventTravelOverrides) ?? []
        reminderOverrides = try container.decodeIfPresent([ReminderOverrideBackup].self, forKey: .reminderOverrides) ?? []
        eventDeadlineMarks = try container.decodeIfPresent([EventDeadlineMarkBackup].self, forKey: .eventDeadlineMarks) ?? []
        deadlineEventLinks = try container.decodeIfPresent([DeadlineEventLinkBackup].self, forKey: .deadlineEventLinks) ?? []
        deadlineSuggestionDismissals = try container.decodeIfPresent([DeadlineSuggestionDismissalBackup].self, forKey: .deadlineSuggestionDismissals) ?? []
        meals = try container.decodeIfPresent([MealBackup].self, forKey: .meals) ?? []
        drinks = try container.decodeIfPresent([DrinkBackup].self, forKey: .drinks) ?? []
        workouts = try container.decodeIfPresent([WorkoutBackup].self, forKey: .workouts) ?? []
        weights = try container.decodeIfPresent([WeightBackup].self, forKey: .weights)
        shoppingCategories = try container.decodeIfPresent([ShoppingCategoryBackup].self, forKey: .shoppingCategories) ?? []
        shoppingAssignments = try container.decodeIfPresent([ShoppingAssignmentBackup].self, forKey: .shoppingAssignments) ?? []
        notes = try container.decodeIfPresent([NoteBackup].self, forKey: .notes) ?? []
        noteFolders = try container.decodeIfPresent([NoteFolderBackup].self, forKey: .noteFolders) ?? []
        noteAttachments = try container.decodeIfPresent([NoteAttachmentBackup].self, forKey: .noteAttachments) ?? []
        bibleStudySessions = try container.decodeIfPresent([BibleStudySessionBackup].self, forKey: .bibleStudySessions) ?? []
        bibleReadingPlans = try container.decodeIfPresent([BibleReadingPlanBackup].self, forKey: .bibleReadingPlans) ?? []
        friends = try container.decodeIfPresent([FriendBackup].self, forKey: .friends) ?? []
        friendContacts = try container.decodeIfPresent([FriendContactBackup].self, forKey: .friendContacts) ?? []
        financeAccounts = try container.decodeIfPresent([FinanceAccountBackup].self, forKey: .financeAccounts) ?? []
        financeBalances = try container.decodeIfPresent([FinanceBalanceBackup].self, forKey: .financeBalances) ?? []
        financeRecurring = try container.decodeIfPresent([FinanceRecurringBackup].self, forKey: .financeRecurring) ?? []
        financePlannedItems = try container.decodeIfPresent([FinancePlannedItemBackup].self, forKey: .financePlannedItems) ?? []
        financeGoals = try container.decodeIfPresent([FinanceGoalBackup].self, forKey: .financeGoals) ?? []
        financeCalculations = try container.decodeIfPresent([FinanceCalculationBackup].self, forKey: .financeCalculations) ?? []
        financeSettings = try container.decodeIfPresent(FinanceSettingsBackup.self, forKey: .financeSettings)
        habits = try container.decodeIfPresent([HabitBackup].self, forKey: .habits) ?? []
        habitChecks = try container.decodeIfPresent([HabitCheckBackup].self, forKey: .habitChecks) ?? []
        routineDays = try container.decodeIfPresent([RoutineDayBackup].self, forKey: .routineDays) ?? []
        eveningChecklistItems = try container.decodeIfPresent([EveningChecklistItemBackup].self, forKey: .eveningChecklistItems) ?? []
        focusMarks = try container.decodeIfPresent([FocusMarkBackup].self, forKey: .focusMarks) ?? []
        focusSessions = try container.decodeIfPresent([FocusSessionBackup].self, forKey: .focusSessions)
        effortSamples = try container.decodeIfPresent([EffortSampleBackup].self, forKey: .effortSamples)
        weekReflections = try container.decodeIfPresent([WeekReflectionBackup].self, forKey: .weekReflections) ?? []
        goalPlans = try container.decodeIfPresent([GoalPlanBackup].self, forKey: .goalPlans)
        dayHealth = try container.decodeIfPresent([DayHealthBackup].self, forKey: .dayHealth)
        foods = try container.decodeIfPresent([FoodBackup].self, forKey: .foods)
        taskActivities = try container.decodeIfPresent([TaskActivityBackup].self, forKey: .taskActivities)
        taskLoads = try container.decodeIfPresent([TaskLoadBackup].self, forKey: .taskLoads)
        waitingMarks = try container.decodeIfPresent([WaitingMarkBackup].self, forKey: .waitingMarks)
        if container.contains(.recall) { recall = try container.decode(RecallArchive.self, forKey: .recall) }
        wakePlans = try container.decodeIfPresent([WakePlan].self, forKey: .wakePlans)
        sleepNights = try container.decodeIfPresent([SleepNightBackup].self, forKey: .sleepNights)
        if let sleepNights { try SleepNightBackup.validate(sleepNights) }
        if container.contains(.experiments) {
            let values = try container.decode([ExperimentBackup].self, forKey: .experiments)
            _ = try ExperimentBackup.validated(values)
            experiments = values
        }
        if container.contains(.playbooks) {
            let values = try container.decode([PlaybookBackup].self, forKey: .playbooks)
            try PlaybookBackup.validate(values)
            playbooks = values
        }
        studyGoals = try container.decodeIfPresent([StudyGoalBackup].self, forKey: .studyGoals)
        if let studyGoals { try StudyGoalBackup.validate(studyGoals) }
    }

    /// Model names of everything the file holds, for the completeness check against the schema.
    static let modelNames: Set<String> = ["AppSettings", LocalTaskBackup.modelName, LocalOccurrenceCompletionBackup.modelName, DayAssignmentBackup.modelName, DayOverrideBackup.modelName, ReminderEstimateBackup.modelName, EventTaskLinkBackup.modelName, RecurringEffortValueBackup.modelName, RecurringEffortOverrideBackup.modelName, RecurringOccurrenceDoneBackup.modelName, DayLunchBackup.modelName, EventAvailabilityMarkBackup.modelName, EventMergeDecisionBackup.modelName, EventTravelOverrideBackup.modelName, ReminderOverrideBackup.modelName, EventDeadlineMarkBackup.modelName, DeadlineEventLinkBackup.modelName, DeadlineSuggestionDismissalBackup.modelName, MealBackup.modelName, DrinkBackup.modelName, WorkoutBackup.modelName, WeightBackup.modelName, ShoppingCategoryBackup.modelName, ShoppingAssignmentBackup.modelName, NoteBackup.modelName, NoteFolderBackup.modelName, NoteAttachmentBackup.modelName, BibleStudySessionBackup.modelName, BibleReadingPlanBackup.modelName, FriendBackup.modelName, FriendContactBackup.modelName, FinanceAccountBackup.modelName, FinanceBalanceBackup.modelName, FinanceRecurringBackup.modelName, FinancePlannedItemBackup.modelName, FinanceGoalBackup.modelName, FinanceCalculationBackup.modelName, HabitBackup.modelName, HabitCheckBackup.modelName, RoutineDayBackup.modelName, EveningChecklistItemBackup.modelName, FocusMarkBackup.modelName, FocusSessionBackup.modelName, EffortSampleBackup.modelName, WeekReflectionBackup.modelName, GoalPlanBackup.modelName, DayHealthBackup.modelName, FoodBackup.modelName, TaskActivityBackup.modelName, WaitingMarkBackup.modelName, TaskLoadBackup.modelName, SleepNightBackup.modelName,
        RecallDeckBackup.modelName, RecallCardBackup.modelName,
        ExperimentBackup.modelName, ExperimentBackup.dayModelName,
        PlaybookBackup.modelName,
        StudyGoalBackup.modelName]
}

extension BackupEntities {
    /// All records of the models in the backup. `includePrivate: false` leaves out journal and Bible Study content: the notes of
    /// those kinds, their system folders, the sessions and the attachments of those notes. `includeFinance: false` leaves the six
    /// finance lists empty and the finance settings out. `attachments` supplies the bytes of the attachments; without it the file
    /// holds none.
    @MainActor
    init(collecting context: ModelContext, settings: AppSettings, includePrivate: Bool, includeFinance: Bool = false,
         attachments: NoteAttachmentStore? = nil, wakePlans: [WakePlan]? = nil) {
        self.init()
        self.settings = AppSettingsBackup(settings)
        localTasks = Self.fetch(LocalTask.self, in: context).map(LocalTaskBackup.init)
        localOccurrenceCompletions = Self.fetch(LocalOccurrenceCompletion.self, in: context).map(LocalOccurrenceCompletionBackup.init)
        dayAssignments = Self.fetch(DayAssignment.self, in: context).map(DayAssignmentBackup.init)
        dayOverrides = Self.fetch(DayOverrideRecord.self, in: context).map(DayOverrideBackup.init)
        reminderEstimates = Self.fetch(ReminderEstimateRecord.self, in: context).map(ReminderEstimateBackup.init)
        eventTaskLinks = Self.fetch(EventTaskLink.self, in: context).map(EventTaskLinkBackup.init)
        recurringEffortValues = Self.fetch(RecurringEffortValue.self, in: context).map(RecurringEffortValueBackup.init)
        recurringEffortOverrides = Self.fetch(RecurringEffortOverride.self, in: context).map(RecurringEffortOverrideBackup.init)
        recurringOccurrencesDone = Self.fetch(RecurringOccurrenceDone.self, in: context).map(RecurringOccurrenceDoneBackup.init)
        dayLunches = Self.fetch(DayLunchRecord.self, in: context).map(DayLunchBackup.init)
        eventAvailabilityMarks = Self.fetch(EventAvailabilityMark.self, in: context).map(EventAvailabilityMarkBackup.init)
        eventMergeDecisions = Self.fetch(EventMergeDecision.self, in: context).map(EventMergeDecisionBackup.init)
        eventTravelOverrides = Self.fetch(EventTravelOverride.self, in: context).map(EventTravelOverrideBackup.init)
        reminderOverrides = Self.fetch(ReminderOverrideRecord.self, in: context).map(ReminderOverrideBackup.init)
        eventDeadlineMarks = Self.fetch(EventDeadlineMark.self, in: context).map(EventDeadlineMarkBackup.init)
        deadlineEventLinks = Self.fetch(DeadlineEventLink.self, in: context).map(DeadlineEventLinkBackup.init)
        deadlineSuggestionDismissals = Self.fetch(DeadlineSuggestionDismissal.self, in: context).map(DeadlineSuggestionDismissalBackup.init)
        meals = Self.fetch(MealRecord.self, in: context).map(MealBackup.init)
        drinks = Self.fetch(DrinkRecord.self, in: context).map(DrinkBackup.init)
        workouts = Self.fetch(WorkoutRecord.self, in: context).map(WorkoutBackup.init)
        weights = Self.fetch(WeightRecord.self, in: context).map(WeightBackup.init)
        shoppingCategories = Self.fetch(ShoppingCategory.self, in: context).map(ShoppingCategoryBackup.init)
        shoppingAssignments = Self.fetch(ShoppingAssignment.self, in: context).map(ShoppingAssignmentBackup.init)
        let allFolders = Self.fetch(NoteFolderRecord.self, in: context)
        let privateFolderIDs = Self.privateBackupFolderIDs(in: allFolders.map(\.info))
        notes = Self.fetch(NoteRecord.self, in: context)
            .filter { includePrivate || Self.isInDefaultBackup(noteKind: $0.kind, folderID: $0.folderID, privateFolderIDs: privateFolderIDs) }
            .map(NoteBackup.init)
        noteFolders = allFolders
            .filter { includePrivate || !privateFolderIDs.contains($0.id) }
            .map(NoteFolderBackup.init)
        let keptNoteIDs = Set(notes.map(\.id))
        noteAttachments = attachments.map { store in
            store.records().filter { $0.noteID.map(keptNoteIDs.contains) ?? false }
                .compactMap { record in store.data(for: record.id).map { NoteAttachmentBackup(record, data: $0) } }
        } ?? []
        bibleStudySessions = includePrivate ? Self.fetch(BibleStudySessionRecord.self, in: context).map(BibleStudySessionBackup.init) : []
        bibleReadingPlans = includePrivate ? Self.fetch(BibleReadingPlanRecord.self, in: context).map(BibleReadingPlanBackup.init) : []
        friends = Self.fetch(FriendRecord.self, in: context).map(FriendBackup.init)
        friendContacts = Self.fetch(FriendContactRecord.self, in: context).map(FriendContactBackup.init)
        if includeFinance {
            financeAccounts = Self.fetch(FinanceAccountRecord.self, in: context).map(FinanceAccountBackup.init)
            financeBalances = Self.fetch(FinanceBalanceRecord.self, in: context).map(FinanceBalanceBackup.init)
            financeRecurring = Self.fetch(FinanceRecurringRecord.self, in: context).map(FinanceRecurringBackup.init)
            financePlannedItems = Self.fetch(FinancePlannedItemRecord.self, in: context).map(FinancePlannedItemBackup.init)
            financeGoals = Self.fetch(FinanceGoalRecord.self, in: context).map(FinanceGoalBackup.init)
            financeCalculations = Self.fetch(FinanceCalculationRecord.self, in: context).map(FinanceCalculationBackup.init)
            financeSettings = FinanceSettingsBackup(settings)
        }
        habits = Self.fetch(HabitRecord.self, in: context).map(HabitBackup.init)
        habitChecks = Self.fetch(HabitCheckRecord.self, in: context).map(HabitCheckBackup.init)
        routineDays = Self.fetch(RoutineDayRecord.self, in: context).map(RoutineDayBackup.init)
        eveningChecklistItems = Self.fetch(EveningChecklistItemRecord.self, in: context).map(EveningChecklistItemBackup.init)
        focusMarks = Self.fetch(FocusMarkRecord.self, in: context).map(FocusMarkBackup.init)
        // Only closed sessions: a running one is device-bound state and is left out.
        focusSessions = Self.fetch(FocusSessionRecord.self, in: context).filter { $0.outcomeRaw != nil }.map(FocusSessionBackup.init)
        effortSamples = Self.fetch(EffortSampleRecord.self, in: context).map(EffortSampleBackup.init)
        weekReflections = Self.fetch(WeekReflectionRecord.self, in: context).map(WeekReflectionBackup.init)
        goalPlans = Self.fetch(GoalPlanRecord.self, in: context).map(GoalPlanBackup.init)
        dayHealth = Self.fetch(DayHealthRecord.self, in: context).map(DayHealthBackup.init)
        foods = Self.fetch(FoodRecord.self, in: context).map(FoodBackup.init)
        taskActivities = Self.fetch(TaskActivityRecord.self, in: context).map(TaskActivityBackup.init)
        waitingMarks = Self.fetch(WaitingMark.self, in: context).map(WaitingMarkBackup.init)
        taskLoads = Self.fetch(TaskLoadRecord.self, in: context).map(TaskLoadBackup.init)
        self.wakePlans = wakePlans
    }

    /// Replaces the data of every model in the file with the content of the file. The settings record is updated in place. When
    /// `replacePrivate` is false (the file was written without journal and Bible Study content), the journal and Bible Study
    /// notes, their folders and the sessions on this device stay as they are. `replaceFinance` is true when the file carries the finance
    /// data (`BackupService.Header.includesFinance`): only then are the six finance models replaced and the finance settings applied;
    /// otherwise everything financial on this device stays as it is.
    ///
    /// Nothing outside the store changes before the records are saved: the settings are applied and the files of the replaced
    /// attachments are removed only after the final save succeeded. If a step after the first save throws, the previous
    /// settings are put back and the attachment files written so far are removed; the records themselves come back from the
    /// caller's safety copy (see `BackupService.restore`).
    @MainActor
    func restore(into context: ModelContext, settings: AppSettings, replacePrivate: Bool, replaceFinance: Bool = false,
                 attachments: NoteAttachmentStore? = nil) throws {
        let previousSettings = AppSettingsBackup(settings)
        let previousFinanceSettings = FinanceSettingsBackup(settings)
        let previousGoalPlansMigrated = settings.goalPlansMigrated
        var obsoleteAttachmentFiles: [URL] = []
        var writtenAttachmentFiles: [URL] = []
        do {
            try replaceEntities(into: context, settings: settings, replacePrivate: replacePrivate, replaceFinance: replaceFinance,
                                attachments: attachments,
                                obsoleteAttachmentFiles: &obsoleteAttachmentFiles, writtenAttachmentFiles: &writtenAttachmentFiles)
        } catch {
            // Files of the old attachments stay: the safety copy needs them and a record may still point at them.
            let keep = Set(obsoleteAttachmentFiles)
            attachments?.removeFiles(at: writtenAttachmentFiles.filter { !keep.contains($0) })
            throw error
        }
        // The entities are persisted: the settings and the cleanup of the disk follow.
        self.settings?.apply(to: settings)
        if replaceFinance { financeSettings?.apply(to: settings) }
        // A file without goal plans: the plans of this device would not match the restored single goals, so the first plan is
        // rebuilt from them.
        if goalPlans == nil { settings.goalPlansMigrated = false }
        do {
            if goalPlans == nil { GoalStore(context: context, settings: settings).migrateIfNeeded() }
            try context.save()
        } catch {
            previousSettings.apply(to: settings)
            previousFinanceSettings.apply(to: settings)
            settings.goalPlansMigrated = previousGoalPlansMigrated
            throw error
        }
        // A restored attachment that reuses the file name of an old one keeps its file.
        let restoredFiles = Set(writtenAttachmentFiles)
        attachments?.removeFiles(at: obsoleteAttachmentFiles.filter { !restoredFiles.contains($0) })
    }

    @MainActor
    private func replaceEntities(into context: ModelContext, settings: AppSettings, replacePrivate: Bool, replaceFinance: Bool,
                                 attachments: NoteAttachmentStore?, obsoleteAttachmentFiles: inout [URL], writtenAttachmentFiles: inout [URL]) throws {
        // Validate provenance and local UUID collisions before the first destructive save.
        if let studyGoals { try StudyGoalBackup.replace(studyGoals, in: context) }
        if let sleepNights { try SleepNightBackup.replace(sleepNights, in: context) }
        if let experiments { try ExperimentBackup.replace(experiments, in: context) }
        if let playbooks { try PlaybookBackup.replace(playbooks, in: context) }
        let existingFolders = Self.fetch(NoteFolderRecord.self, in: context)
        let existingPrivateFolders = Self.privateBackupFolderIDs(in: existingFolders.map(\.info))
        // Private notes and folders that stay on this device keep their IDs: a file that holds the same ID (a note moved into the
        // journal after the backup was written) must not insert a second record or overwrite the private one.
        let keptNoteIDs = Set(Self.fetch(NoteRecord.self, in: context)
            .filter { !(replacePrivate || Self.isInDefaultBackup(noteKind: $0.kind, folderID: $0.folderID, privateFolderIDs: existingPrivateFolders)) }
            .map(\.id))
        let keptFolderIDs: Set<UUID> = replacePrivate ? [] : existingPrivateFolders
        if let attachments {
            // The attachments of notes that stay on this device (private notes not in the file) stay too.
            let protectedNoteIDs = Set(Self.fetch(NoteRecord.self, in: context)
                .filter { !replacePrivate && !Self.isInDefaultBackup(noteKind: $0.kind, folderID: $0.folderID, privateFolderIDs: existingPrivateFolders) }
                .map(\.id))
            // Only the records go now; their files are removed once the replacement is saved.
            obsoleteAttachmentFiles = attachments.stageDelete(
                ids: attachments.records().filter { $0.noteID.map { !protectedNoteIDs.contains($0) } ?? true }.map(\.id))
        }
        Self.delete(LocalTask.self, in: context) { _ in true }
        Self.delete(LocalOccurrenceCompletion.self, in: context) { _ in true }
        Self.delete(DayAssignment.self, in: context) { _ in true }
        Self.delete(DayOverrideRecord.self, in: context) { _ in true }
        Self.delete(ReminderEstimateRecord.self, in: context) { _ in true }
        Self.delete(EventTaskLink.self, in: context) { _ in true }
        Self.delete(RecurringEffortValue.self, in: context) { _ in true }
        Self.delete(RecurringEffortOverride.self, in: context) { _ in true }
        Self.delete(RecurringOccurrenceDone.self, in: context) { _ in true }
        Self.delete(DayLunchRecord.self, in: context) { _ in true }
        Self.delete(EventAvailabilityMark.self, in: context) { _ in true }
        Self.delete(EventMergeDecision.self, in: context) { _ in true }
        Self.delete(EventTravelOverride.self, in: context) { _ in true }
        Self.delete(ReminderOverrideRecord.self, in: context) { _ in true }
        Self.delete(EventDeadlineMark.self, in: context) { _ in true }
        Self.delete(DeadlineEventLink.self, in: context) { _ in true }
        Self.delete(DeadlineSuggestionDismissal.self, in: context) { _ in true }
        Self.delete(MealRecord.self, in: context) { _ in true }
        Self.delete(DrinkRecord.self, in: context) { _ in true }
        Self.delete(WorkoutRecord.self, in: context) { _ in true }
        // Files from before the body weights leave those of this device untouched.
        if weights != nil { Self.delete(WeightRecord.self, in: context) { _ in true } }
        Self.delete(ShoppingCategory.self, in: context) { _ in true }
        Self.delete(ShoppingAssignment.self, in: context) { _ in true }
        Self.delete(NoteRecord.self, in: context) { replacePrivate || Self.isInDefaultBackup(noteKind: $0.kind, folderID: $0.folderID, privateFolderIDs: existingPrivateFolders) }
        Self.delete(NoteFolderRecord.self, in: context) { replacePrivate || !existingPrivateFolders.contains($0.id) }
        if replacePrivate { Self.delete(BibleStudySessionRecord.self, in: context) { _ in true } }
        if replacePrivate { Self.delete(BibleReadingPlanRecord.self, in: context) { _ in true } }
        Self.delete(FriendRecord.self, in: context) { _ in true }
        Self.delete(FriendContactRecord.self, in: context) { _ in true }
        // A file without finance data leaves the finance data of this device alone: it is a plain file, or one from before the area.
        if replaceFinance {
            Self.delete(FinanceAccountRecord.self, in: context) { _ in true }
            Self.delete(FinanceBalanceRecord.self, in: context) { _ in true }
            Self.delete(FinanceRecurringRecord.self, in: context) { _ in true }
            Self.delete(FinancePlannedItemRecord.self, in: context) { _ in true }
            Self.delete(FinanceGoalRecord.self, in: context) { _ in true }
            Self.delete(FinanceCalculationRecord.self, in: context) { _ in true }
        }
        Self.delete(HabitRecord.self, in: context) { _ in true }
        Self.delete(HabitCheckRecord.self, in: context) { _ in true }
        Self.delete(RoutineDayRecord.self, in: context) { _ in true }
        Self.delete(EveningChecklistItemRecord.self, in: context) { _ in true }
        Self.delete(FocusMarkRecord.self, in: context) { _ in true }
        // A running focus session belongs to the live timer of this device and stays; only closed sessions are replaced. Files
        // from before the focus data was part of the backup leave the sessions and samples of this device untouched.
        if focusSessions != nil { Self.delete(FocusSessionRecord.self, in: context) { $0.outcomeRaw != nil } }
        if effortSamples != nil { Self.delete(EffortSampleRecord.self, in: context) { _ in true } }
        Self.delete(WeekReflectionRecord.self, in: context) { _ in true }
        Self.delete(GoalPlanRecord.self, in: context) { _ in true }
        // Files from before the stored Health values leave those of this device untouched.
        if dayHealth != nil { Self.delete(DayHealthRecord.self, in: context) { _ in true } }
        // Files from before "Meine Lebensmittel" leave the foods of this device untouched.
        if foods != nil { Self.delete(FoodRecord.self, in: context) { _ in true } }
        // Files from before the project progress leave the activity log of this device untouched.
        if taskActivities != nil { Self.delete(TaskActivityRecord.self, in: context) { _ in true } }
        // Files from before "Warte auf" leave the waiting marks of this device untouched.
        if waitingMarks != nil { Self.delete(WaitingMark.self, in: context) { _ in true } }
        // Files from before the task load ratings leave the ratings of this device untouched.
        if taskLoads != nil { Self.delete(TaskLoadRecord.self, in: context) { _ in true } }
        // Unique keys of the old records must be gone before records with the same keys come in.
        try context.save()
        for item in localTasks { context.insert(item.makeRecord()) }
        for item in localOccurrenceCompletions { context.insert(item.makeRecord()) }
        for item in dayAssignments { context.insert(item.makeRecord()) }
        for item in dayOverrides { context.insert(item.makeRecord()) }
        for item in reminderEstimates { context.insert(item.makeRecord()) }
        for item in eventTaskLinks { context.insert(item.makeRecord()) }
        for item in recurringEffortValues { context.insert(item.makeRecord()) }
        for item in recurringEffortOverrides { context.insert(item.makeRecord()) }
        for item in recurringOccurrencesDone { context.insert(item.makeRecord()) }
        for item in dayLunches { context.insert(item.makeRecord()) }
        for item in eventAvailabilityMarks { context.insert(item.makeRecord()) }
        for item in eventMergeDecisions { context.insert(item.makeRecord()) }
        for item in eventTravelOverrides { context.insert(item.makeRecord()) }
        for item in reminderOverrides { context.insert(item.makeRecord()) }
        for item in eventDeadlineMarks { context.insert(item.makeRecord()) }
        for item in deadlineEventLinks { context.insert(item.makeRecord()) }
        for item in deadlineSuggestionDismissals { context.insert(item.makeRecord()) }
        for item in meals { context.insert(item.makeRecord()) }
        for item in drinks { context.insert(item.makeRecord()) }
        for item in workouts { context.insert(item.makeRecord()) }
        for item in weights ?? [] { context.insert(item.makeRecord()) }
        for item in shoppingCategories { context.insert(item.makeRecord()) }
        for item in shoppingAssignments { context.insert(item.makeRecord()) }
        let incomingPrivateFolders = Self.privateBackupFolderIDs(in: noteFolders.map(\.info))
        var restoredNoteIDs = Set<UUID>()
        for item in notes where !keptNoteIDs.contains(item.id)
            && (replacePrivate || Self.isInDefaultBackup(noteKind: NoteKind(rawValue: item.kindRaw) ?? .free, folderID: item.folderID, privateFolderIDs: incomingPrivateFolders)) {
            context.insert(item.makeRecord())
            restoredNoteIDs.insert(item.id)
        }
        for item in noteFolders where !keptFolderIDs.contains(item.id) && (replacePrivate || !incomingPrivateFolders.contains(item.id)) {
            context.insert(item.makeRecord())
        }
        if let attachments {
            for item in noteAttachments where item.noteID.map(restoredNoteIDs.contains) ?? true {
                writtenAttachmentFiles.append(
                    try attachments.restore(id: item.id, noteID: item.noteID, fileName: item.fileName, typeIdentifier: item.typeIdentifier,
                                            createdAt: item.createdAt, data: item.data, roleRaw: item.roleRaw ?? "",
                                            companionOfID: item.companionOfID, recognizedText: item.recognizedText, pageCount: item.pageCount ?? 0))
            }
        }
        if replacePrivate { for item in bibleStudySessions { context.insert(item.makeRecord()) } }
        if replacePrivate { for item in bibleReadingPlans { context.insert(item.makeRecord()) } }
        for item in friends { context.insert(item.makeRecord()) }
        for item in friendContacts { context.insert(item.makeRecord()) }
        if replaceFinance {
            for item in financeAccounts { context.insert(item.makeRecord()) }
            for item in financeBalances { context.insert(item.makeRecord()) }
            for item in financeRecurring { context.insert(item.makeRecord()) }
            for item in financePlannedItems { context.insert(item.makeRecord()) }
            for item in financeGoals { context.insert(item.makeRecord()) }
            for item in financeCalculations { context.insert(item.makeRecord()) }
        }
        for item in habits { context.insert(item.makeRecord()) }
        for item in habitChecks { context.insert(item.makeRecord()) }
        for item in routineDays { context.insert(item.makeRecord()) }
        for item in eveningChecklistItems { context.insert(item.makeRecord()) }
        for item in focusMarks { context.insert(item.makeRecord()) }
        let keptSessionIDs = Set(Self.fetch(FocusSessionRecord.self, in: context).map(\.id))
        for item in focusSessions ?? [] where item.outcomeRaw != nil && !keptSessionIDs.contains(item.id) { context.insert(item.makeRecord()) }
        for item in effortSamples ?? [] { context.insert(item.makeRecord()) }
        for item in weekReflections { context.insert(item.makeRecord()) }
        for item in goalPlans ?? [] { context.insert(item.makeRecord()) }
        for item in dayHealth ?? [] { context.insert(item.makeRecord()) }
        for item in foods ?? [] { context.insert(item.makeRecord()) }
        for item in taskActivities ?? [] { context.insert(item.makeRecord()) }
        for item in waitingMarks ?? [] { context.insert(item.makeRecord()) }
        for item in taskLoads ?? [] { context.insert(item.makeRecord()) }
        try context.save()
    }

    static func privateBackupFolderIDs(in folders: [NoteFolderInfo]) -> Set<UUID> {
        var result = Set<UUID>()
        for folder in folders where !isInDefaultBackup(folderRole: folder.role) {
            result.formUnion(NoteFolderRules.subtreeIDs(of: folder.id, in: folders))
        }
        return result
    }

    static func isInDefaultBackup(noteKind: NoteKind, folderID: UUID?, privateFolderIDs: Set<UUID>) -> Bool {
        noteKind.isInDefaultBackup && !(folderID.map(privateFolderIDs.contains) ?? false)
    }

    /// Whether a note folder is part of a backup written without the switch "Tagebuch und Bible Study einschließen": the
    /// user's own folders and the fixed folders of Brain Dump, Tagesstart, Tagesabschluss and Dream Log are, journal and
    /// Bible Study are not.
    private static func isInDefaultBackup(folderRole: NoteFolderRole?) -> Bool {
        folderRole?.isInDefaultBackup ?? true
    }

    @MainActor
    private static func fetch<Record: PersistentModel>(_ type: Record.Type, in context: ModelContext) -> [Record] {
        (try? context.fetch(FetchDescriptor<Record>())) ?? []
    }

    @MainActor
    private static func delete<Record: PersistentModel>(_ type: Record.Type, in context: ModelContext, where matches: (Record) -> Bool) {
        for record in fetch(type, in: context) where matches(record) { context.delete(record) }
    }
}
