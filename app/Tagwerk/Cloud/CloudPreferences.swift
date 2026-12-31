import Foundation

/// Only portable settings. Keep authorizations, health goals and measurements, lock state,
/// device bookmarks, pending actions and cache metadata local even when importing a newer file.
@MainActor
struct CloudPreferences {
    private struct Field {
        let key: String
        let isOptional: Bool
        let read: (AppSettings) throws -> Data?
        let apply: (AppSettings, Data) throws -> Void
    }

    private var fields: [Field] = []

    private mutating func add<Value: Codable>(_ name: String, _ path: ReferenceWritableKeyPath<AppSettings, Value>) {
        fields.append(Field(key: "settings/" + name, isOptional: false,
                            read: { try JSONEncoder().encode($0[keyPath: path]) },
                            apply: { $0[keyPath: path] = try JSONDecoder().decode(Value.self, from: $1) }))
    }

    /// Optional portable preference added after the initial snapshot schema: omitted when `nil`, and ignored when absent from older snapshots.
    private mutating func addOptional<Value: Codable>(_ name: String, _ path: ReferenceWritableKeyPath<AppSettings, Value?>) {
        fields.append(Field(key: "settings/" + name, isOptional: true,
                            read: { guard let value = $0[keyPath: path] else { return nil }; return try JSONEncoder().encode(value) },
                            apply: { $0[keyPath: path] = try JSONDecoder().decode(Value.self, from: $1) }))
    }

    private mutating func addOptionalValue<Value: Codable>(_ name: String, _ path: ReferenceWritableKeyPath<AppSettings, Value>) {
        fields.append(Field(key: "settings/" + name, isOptional: true,
                            read: { try JSONEncoder().encode($0[keyPath: path]) },
                            apply: { $0[keyPath: path] = try JSONDecoder().decode(Value.self, from: $1) }))
    }

    var requiredKeys: Set<String> {
        Set(fields.filter { !$0.isOptional }.map(\.key))
    }

    init() {
        add("workdayStartMinutes", \.workdayStartMinutes)
        add("workdayEndMinutes", \.workdayEndMinutes)
        add("lunchStartMinutes", \.lunchStartMinutes)
        add("lunchDurationMinutes", \.lunchDurationMinutes)
        add("bufferMinutes", \.bufferMinutes)
        add("leadTimeMinutes", \.leadTimeMinutes)
        add("deadlineCalendarNotifications", \.deadlineCalendarNotifications)
        add("githubTaskNotifications", \.githubTaskNotifications)
        add("jiraTaskNotifications", \.jiraTaskNotifications)
        add("jiraSelectionsData", \.jiraSelectionsData)
        add("reminderTaskNotifications", \.reminderTaskNotifications)
        add("localTaskNotifications", \.localTaskNotifications)
        add("selectedCalendarIDs", \.selectedCalendarIDs)
        add("selectedReminderListIDs", \.selectedReminderListIDs)
        add("selectedProjectIDs", \.selectedProjectIDs)
        addOptional("remoteManualSelectionsData", \.remoteManualSelectionsData)
        add("weekScheduleData", \.weekScheduleData)
        add("planCalendarID", \.planCalendarID)
        add("deadlineCalendarIDs", \.deadlineCalendarIDs)
        add("defaultTaskMinutes", \.defaultTaskMinutes)
        addOptionalValue("deadlineForecastEnabled", \.deadlineForecastEnabled)
        add("defaultEventMinutes", \.defaultEventMinutes)
        add("mergeDuplicateEvents", \.mergeDuplicateEvents)
        add("dayTimelineStyle", \.dayTimelineStyle)
        add("prefersTimelineList", \.prefersTimelineList)
        add("aiModelSlug", \.aiModelSlug)
        add("aiReasoningEffort", \.aiReasoningEffort)
        add("aiWorkAhead", \.aiWorkAhead)
        add("aiLongerDays", \.aiLongerDays)
        add("saturatedFatEnabled", \.saturatedFatEnabled)
        add("saltEnabled", \.saltEnabled)
        add("bodyFatEnabled", \.bodyFatEnabled)
        add("morningWeightEnabled", \.morningWeightEnabled)
        add("drinkPreset1Milliliters", \.drinkPreset1Milliliters)
        add("drinkPreset2Milliliters", \.drinkPreset2Milliliters)
        add("drinkPreset3Milliliters", \.drinkPreset3Milliliters)
        add("shoppingListID", \.shoppingListID)
        add("shoppingSuggestionDismissed", \.shoppingSuggestionDismissed)
        add("shoppingCategoriesSeeded", \.shoppingCategoriesSeeded)
        add("showsIntakeInPlan", \.showsIntakeInPlan)
        add("widgetShowsNutrition", \.widgetShowsNutrition)
        add("bedtimeMinutes", \.bedtimeMinutes)
        add("eveningRemindersEnabled", \.eveningRemindersEnabled)
        add("morningReminderEnabled", \.morningReminderEnabled)
        add("morningReminderMinutes", \.morningReminderMinutes)
        add("weekPlanningReminderEnabled", \.weekPlanningReminderEnabled)
        add("weekPlanningReminderWeekday", \.weekPlanningReminderWeekday)
        add("weekPlanningReminderMinutes", \.weekPlanningReminderMinutes)
        add("recentRepositories", \.recentRepositories)
        add("bibleStudyOfferRaw", \.bibleStudyOfferRaw)
        add("bibleStudyReminderEnabled", \.bibleStudyReminderEnabled)
        add("bibleStudyReminderTimesData", \.bibleStudyReminderTimesData)
        add("bibleStudyReminderShowsPassage", \.bibleStudyReminderShowsPassage)
        add("showsRoutinesInPlan", \.showsRoutinesInPlan)
        add("noteSortOrderRaw", \.noteSortOrderRaw)
        add("noteSortAscending", \.noteSortAscending)
        add("noteGroupsByDate", \.noteGroupsByDate)
        add("backupIncludesPrivateNotes", \.backupIncludesPrivateNotes)
        add("quietHoursEnabled", \.quietHoursEnabled)
        add("quietHoursStartsAtBedtime", \.quietHoursStartsAtBedtime)
        add("quietStartMinutes", \.quietStartMinutes)
        add("quietEndMinutes", \.quietEndMinutes)
        add("reminderDefaultsData", \.reminderDefaultsData)
        add("focusWorkMinutes", \.focusWorkMinutes)
        add("focusShortBreakMinutes", \.focusShortBreakMinutes)
        add("focusLongBreakMinutes", \.focusLongBreakMinutes)
        add("focusRounds", \.focusRounds)
        add("focusUsesPomodoro", \.focusUsesPomodoro)
        add("focusAsksDurationAtStart", \.focusAsksDurationAtStart)
        add("focusLastStartMinutes", \.focusLastStartMinutes)
        add("effortHistoryInPlanning", \.effortHistoryInPlanning)
        add("travelTimeEnabled", \.travelTimeEnabled)
        add("homeAddress", \.homeAddress)
        add("homeLatitude", \.homeLatitude)
        add("homeLongitude", \.homeLongitude)
        add("travelTransportRaw", \.travelTransportRaw)
        add("travelShowsReturn", \.travelShowsReturn)
        add("voiceInputEnabled", \.voiceInputEnabled)
        add("voiceRecognitionLanguage", \.voiceRecognitionLanguage)
        add("recipeLanguage", \.recipeLanguage)
        add("voiceAnswerLanguage", \.voiceAnswerLanguage)
        add("shoppingLanguage", \.shoppingLanguage)
        add("dictationPlaceLanguagesData", \.dictationPlaceLanguagesData)
        add("voiceReadAloud", \.voiceReadAloud)
        add("voiceGermanVoiceID", \.voiceGermanVoiceID)
        add("voiceEnglishVoiceID", \.voiceEnglishVoiceID)
        add("voiceRate", \.voiceRate)
        add("voiceAnnounceActions", \.voiceAnnounceActions)
        add("voiceModeSendDelay", \.voiceModeSendDelay)
        add("voiceModeSilenceLimit", \.voiceModeSilenceLimit)
        add("adviceEnabled", \.adviceEnabled)
        add("adviceShowsInMorning", \.adviceShowsInMorning)
        add("adviceShowsInPlan", \.adviceShowsInPlan)
        add("friendCloseDays", \.friendCloseDays)
        add("friendFriendsDays", \.friendFriendsDays)
        add("friendAcquaintancesDays", \.friendAcquaintancesDays)
        add("friendMorningSuggestionEnabled", \.friendMorningSuggestionEnabled)
        add("friendEveningQuestionEnabled", \.friendEveningQuestionEnabled)
        add("friendCalendarSuggestionsEnabled", \.friendCalendarSuggestionsEnabled)
        add("financeEnabled", \.financeEnabled)
        add("financeIntroShown", \.financeIntroShown)
        add("financeInBackup", \.financeInBackup)
        add("financeVariableSpendingCents", \.financeVariableSpendingCents)
        add("financeVariableMarginPercent", \.financeVariableMarginPercent)
        add("financeBufferCents", \.financeBufferCents)
        add("financeCancelTaskOffered", \.financeCancelTaskOffered)
        add("financeBalanceTaskOffered", \.financeBalanceTaskOffered)
        add("financeBalanceTaskKey", \.financeBalanceTaskKey)
        add("financeTaxRateMilliPercent", \.financeTaxRateMilliPercent)
        add("financeTaxAllowanceCents", \.financeTaxAllowanceCents)
        add("financeTaxPartialExemptionPercent", \.financeTaxPartialExemptionPercent)
        add("financeTaxValuesDayKey", \.financeTaxValuesDayKey)
        add("waitingSectionExpanded", \.waitingSectionExpanded)
        add("waitingFollowUpNotifications", \.waitingFollowUpNotifications)
        add("waitingDefaultFollowUpDays", \.waitingDefaultFollowUpDays)
        add("aiPlanningRulesData", \.aiPlanningRulesData)
        add("dayPlannerSettingsData", \.dayPlannerSettingsData)
        addOptionalValue("appleModelFallbackEnabled", \.appleModelFallbackEnabled)
        addOptional("remoteModuleEnabled", \.remoteModuleEnabled)
        addOptional("notesModuleEnabled", \.notesModuleEnabled)
        addOptional("shoppingModuleEnabled", \.shoppingModuleEnabled)
        addOptional("captureModuleEnabled", \.captureModuleEnabled)
        addOptional("alarmModuleEnabled", \.alarmModuleEnabled)
        addOptional("friendsModuleEnabled", \.friendsModuleEnabled)
        addOptional("experimentsModuleEnabled", \.experimentsModuleEnabled)
        addOptionalValue("decisionsModuleEnabled", \.decisionsModuleEnabled)
        addOptional("journalModuleEnabled", \.journalModuleEnabled)
        addOptional("bibleStudyModuleEnabled", \.bibleStudyModuleEnabled)
    }

    func read(_ settings: AppSettings) throws -> CloudRows {
        var result: CloudRows = [:]
        for field in fields {
            if let data = try field.read(settings) {
                result[field.key] = data
            }
        }
        return result
    }

    func apply(_ rows: CloudRows, to settings: AppSettings) throws {
        for field in fields {
            guard let value = rows[field.key] else {
                if field.isOptional { continue }
                throw CloudFailure.invalidData
            }
            if try field.read(settings) != value { try field.apply(settings, value) }
        }
        // A later module activation cannot renew the local notification consent.
        if !settings.decisionsModuleEnabled { settings.decisionReviewNotifications = false }
    }
}
