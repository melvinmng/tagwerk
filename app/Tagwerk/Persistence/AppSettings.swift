import Foundation
import SwiftData
import TagwerkCore

/// One entry per setting. The key is read from SwiftData on every access, including
/// after a restore or a direct update that bypassed the computed property's setter.
final class CachedSetting<Key: Equatable, Value> {
    private var entry: (key: Key, value: Value)?

    func value(for key: Key, decode: (Key) -> Value) -> Value {
        if let entry, entry.key == key { return entry.value }
        let value = decode(key)
        entry = (key, value)
        return value
    }
}

extension CachedSetting where Key == Data?, Value: Decodable {
    func decoded(_ data: Data?, default fallback: @autoclosure () -> Value) -> Value {
        value(for: data) { bytes in
            bytes.flatMap { try? JSONDecoder().decode(Value.self, from: $0) } ?? fallback()
        }
    }
}

struct DecodedSettings {
    struct ReminderKey: Equatable {
        let data: Data?
        let leadTimeMinutes: Int
    }

    let reminders = CachedSetting<ReminderKey, ReminderDefaults>()
    let schedule = CachedSetting<Data?, WeekSchedule>()
    let dayPlanner = CachedSetting<Data?, DayPlannerSettings>()
    let contacts = CachedSetting<Data?, [String: RemoteContactLink]>()
    let languages = CachedSetting<Data?, [String: String]>()
    let planningRules = CachedSetting<Data?, [String]>()
    let bibleStudyTimes = CachedSetting<Data?, [BibleStudyReminderTime]>()
    let jiraSelections = CachedSetting<Data?, [String: [String]]>()
}

/// User preferences, stored as a single SwiftData object.
/// Schema rule: later attributes must be optional or have a default value.
@Model
final class AppSettings {
    @Transient private(set) var decodedSettings = DecodedSettings()

    var workdayStartMinutes: Int = 540
    var workdayEndMinutes: Int = 1080
    var lunchStartMinutes: Int = 720
    var lunchDurationMinutes: Int = 60
    var bufferMinutes: Int = 10
    var leadTimeMinutes: Int = 120
    /// Notifications for events of deadline calendars (design 2b §11.13), next to those for tasks.
    var deadlineCalendarNotifications: Bool = true
    /// Notifications for tasks of each source; the Reminders app alerts only at the due moment, if at all.
    var githubTaskNotifications: Bool = true
    var jiraTaskNotifications: Bool = true
    /// Per account and site. No tokens or issue contents.
    var jiraSelectionsData: Data? = nil
    var reminderTaskNotifications: Bool = true
    var localTaskNotifications: Bool = true
    /// `nil` means the default selection (see `CalendarSelection.defaultSelected`).
    var selectedCalendarIDs: [String]? = nil
    /// `nil` means all reminder lists.
    var selectedReminderListIDs: [String]? = nil
    var setupCompleted: Bool = false
    /// Last manual choices per remote account. This has no effect on the active selection.
    var remoteManualSelectionsData: Data? = nil
    /// Automatic when absent. An empty array explicitly excludes every project.
    var selectedProjectIDs: [String]? = nil
    /// Original storage name retained for migration. Unprefixed keys are GitHub logins, Jira keys are site-scoped.
    var gitHubContactLinksData: Data? = nil
    /// JSON of `WeekSchedule`; `nil` means the standard week (Mon–Fri 09:00–18:00).
    var weekScheduleData: Data? = nil
    /// Calendar Tagwerk writes time blocks into.
    var planCalendarID: String? = nil
    /// Calendars whose events count as important deadlines.
    var deadlineCalendarIDs: [String]? = nil
    /// Duration counted for tasks without effort.
    var defaultTaskMinutes: Int = 30
    /// Opt in to the local forecast in the calendar and project progress.
    var deadlineForecastEnabled: Bool = false
    var defaultEventMinutes: Int = 60
    /// Shows identical events from several calendars as one row (design §13.11).
    var mergeDuplicateEvents: Bool = true
    /// Day timeline as rows with free stretches ("list") or as a to-scale hour grid ("grid"), design §13.4.
    var dayTimelineStyle: String = "list"
    /// The day opens in the row list instead of the hour grid (grid is the default, design §13.15 S1).
    var prefersTimelineList: Bool = false
    /// ChatGPT model for all AI features; `nil` means "Automatisch" (the first model of the list).
    var aiModelSlug: String? = nil
    /// Whether Apple's on-device Foundation Models may act as a local fallback for text-only AI helpers.
    var appleModelFallbackEnabled: Bool = true
    /// Local-only module setup classification state: 0 = unclassified, 1 = fresh setup started, 2 = confirmed or migrated.
    var moduleSetupVersion: Int = 0
    /// Optional module switches (`nil` = legacy/unconfigured; explicit `Bool` = chosen by user or migration).
    var remoteModuleEnabled: Bool? = nil
    var notesModuleEnabled: Bool? = nil
    var shoppingModuleEnabled: Bool? = nil
    var captureModuleEnabled: Bool? = nil
    var alarmModuleEnabled: Bool? = nil
    var friendsModuleEnabled: Bool? = nil
    var experimentsModuleEnabled: Bool? = nil
    var recallModuleEnabled: Bool = false
    var decisionsModuleEnabled: Bool = false
    var decisionReviewNotifications: Bool = false
    /// Device-local and independent of the notes and finance sessions.
    var decisionLockEnabled: Bool = false
    var booksModuleEnabled: Bool = false
    var counterModuleEnabled: Bool = false
    var studyGoalsModuleEnabled: Bool = false
    var booksInEvening: Bool = false
    var journalModuleEnabled: Bool? = nil
    var bibleStudyModuleEnabled: Bool? = nil
    /// Last model list from ChatGPT (JSON of `[AIModel]`), kept to avoid loading it on every call.
    var aiModelsData: Data? = nil
    var aiModelsFetchedAt: Date? = nil
    /// Reasoning effort for all AI calls; `nil` means the model's own default ("Automatisch").
    var aiReasoningEffort: String? = nil
    /// "Vorarbeiten, wenn Luft ist": AI plans may pull in tasks of the next days.
    var aiWorkAhead: Bool = true
    /// "Längere Tage vorschlagen": `AIPlanner.LongerDays` raw value.
    var aiLongerDays: String = "forDeadlines"
    /// "Planungsvorgaben" (mockup VR1) as JSON: at most five short sentences.
    var aiPlanningRulesData: Data?
    /// Settings of the rule-based day planner as JSON (`DayPlannerSettings`): rules, list defaults, AI rating switch. `nil` means
    /// the standard settings.
    var dayPlannerSettingsData: Data?
    /// Daily and weekly goals of the "Erfassen" tab (phase 3 design §8.5: placeholders, not a recommendation).
    var goalKilocalories: Int = 2300
    var goalWaterMilliliters: Int = 2000
    /// Former weekly goal as a number of workouts; no longer shown, kept in the schema (attributes are never removed)
    /// and read once by `migrateWorkoutGoalIfNeeded()`.
    var goalWorkoutsPerWeek: Int = 3
    /// Weekly training time goal in minutes; 0 hides the tile. A placeholder like the other goals, not a recommendation.
    var goalWorkoutMinutesPerWeek: Int = 150
    /// Daily step goal; 0 shows the steps without a goal.
    var goalStepsPerDay: Int = 8000
    /// The one-time takeover of the old workout goal ran.
    var workoutGoalMigrated: Bool = false
    var proteinGoalEnabled: Bool = false
    var goalProteinGrams: Int = 120
    /// The one-time takeover of the single goals as the first goal plan ran (`GoalStore.migrateIfNeeded()`).
    var goalPlansMigrated: Bool = false
    /// Share of the active energy that raises the daily budget, in percent: 0, 50, 75 or 100. Half is the default because
    /// wrist devices estimate the active energy rather coarsely (decision BU1b).
    var activityCreditPercent: Int = 50
    /// Counts the nutrition entries of other apps from Health as eaten ("Einträge anderer Apps mitzählen"); off by default
    /// (decision NU5b).
    var countsForeignNutrition: Bool = false
    /// The consent for the online search in Open Food Facts (decision LM1d): the search words, or a barcode, go to a third party. Off by
    /// default. The contact address below is optional.
    var foodLookupConsent: Bool = false
    /// The optional contact address the user typed for the operator of Open Food Facts, who asks every client to identify itself in each
    /// request. Without one the requests name the project URL. It is never filled in by the app: not from the device, not from an
    /// account. `nil` until the user types one.
    var foodLookupContact: String? = nil
    /// Further nutrients that can be switched on in the meal sheet, the nutrient card and the Health mirror (decision NU1b: fibre and
    /// sugar are always there, saturated fat and salt are optional).
    var saturatedFatEnabled: Bool = false
    var saltEnabled: Bool = false
    /// The second field of the weight sheet and the second line of the weight chart (decision KG4b); off by default.
    var bodyFatEnabled: Bool = false
    /// The weight row of the morning start (decision KG1c); it replaces a notification, so it is on by default.
    var morningWeightEnabled: Bool = true
    /// The three quick-button portions of the tab ("Trinkportionen"), see `DrinkPresets`. Read and set through `drinkPresets`.
    var drinkPreset1Milliliters: Int = 250
    var drinkPreset2Milliliters: Int = 330
    var drinkPreset3Milliliters: Int = 500
    /// The one-time consent for meal estimates (main design §7). The settings switch binds to it; off means typing values.
    var mealEstimationConsent: Bool = false
    /// Phase 5: the reminder list that serves as the shopping list; `nil` means none. Its reminders are not tasks.
    /// Written only through `AppEnvironment.setShoppingList(_:)`, which reloads everything that depends on it.
    var shoppingListID: String? = nil
    /// The card suggesting a shopping list was answered with "Nicht jetzt".
    var shoppingSuggestionDismissed: Bool = false
    /// The built-in shopping categories were created once; deleting them later does not bring them back.
    var shoppingCategoriesSeeded: Bool = false
    /// The one-time consent for "Mit ChatGPT sortieren" and "Artikel übersetzen"; the settings switch binds to it. It only counts
    /// together with `shoppingSortConsentVersion`.
    var shoppingSortConsent: Bool = false
    /// The version of the text the consent was given for: 0 is the text that named sorting only, so a consent given before
    /// translating existed counts again only after the user agreed to the new text.
    var shoppingSortConsentVersion: Int = 0
    /// The one-time consent for "Rezept hinzufügen" (reading a recipe with ChatGPT); the settings switch binds to it.
    var shoppingRecipeConsent: Bool = false
    /// The one-time consent for "Mit ChatGPT zusammenfassen" on a shared mail (#166); the settings switch binds to it.
    var mailSummaryConsent: Bool = false
    /// The assistant may find non-private notes (title and excerpt), read them in full and, in the notes chat, change them
    /// (issue #173, decision D5). One switch for the whole scope; off by default. Journal, Bible Study and Dream Log never count.
    var noteAssistantConsent: Bool = false
    /// The Health card in the tab was dismissed with "Nicht jetzt".
    var healthCardDismissed: Bool = false
    /// Phase 4: the calories/water line in the head of "Planen" (today's day view, from the first entry).
    var showsIntakeInPlan: Bool = true
    /// Phase 4: calories and water in the "Heute" widget; off keeps the values out of the shared snapshot file.
    var widgetShowsNutrition: Bool = true

    /// Phase 7 routines: target bedtime in minutes after midnight (23:00); the evening checklist counts back from it.
    var bedtimeMinutes: Int = 1380
    /// Notifications of the evening checklist; at most four, one per point with a time anchor.
    var eveningRemindersEnabled: Bool = true
    /// The optional reminder to start the day, off by default.
    var morningReminderEnabled: Bool = false
    var morningReminderMinutes: Int = 450
    /// The optional weekly reminder for the weekly planning (#164): off by default, Sunday (1) at 18:00.
    var weekPlanningReminderEnabled: Bool = false
    var weekPlanningReminderWeekday: Int = 1
    var weekPlanningReminderMinutes: Int = 1080
    /// Repositories chosen last for a new GitHub issue ("Zuletzt verwendet" of the repository picker), newest first, at most
    /// `RecentChoices.storedLimit`. Only names; a repository that is no longer in the catalog is not shown.
    var recentRepositories: [String]? = nil
    /// The day (`PlanDay.dayKey`) on which the card "Wochenplanung" in "Planen" was hidden or the planning was finished; the card
    /// stays away for the rest of that day (RO15b). Not part of the backup.
    var weekPlanningCardDismissedDayKey: String? = nil
    /// Where "Bible Study starten" is offered (`BibleStudyOffer` raw value): the evening wrap-up, as before the choice existed.
    var bibleStudyOfferRaw: String = "evening"
    /// The reminder to read the Bible (BS6): off by default. The times with their weekdays are a JSON list of
    /// `BibleStudyReminderTime`.
    var bibleStudyReminderEnabled: Bool = false
    var bibleStudyReminderTimesData: Data? = nil
    /// The notification names the book and the next verse ("Weiter in Römer ab 3,27"); off, it only says "Zeit für Bible Study.".
    var bibleStudyReminderShowsPassage: Bool = true
    /// The day (`PlanDay.dayKey`) on which "Heute nicht" dropped the reminder. Not part of the backup: it only concerns today.
    var bibleStudySkippedDayKey: String? = nil
    /// "Nicht jetzt" on the suggested reminder time (BS8): no suggestion before this moment. Not part of the backup.
    var bibleStudySuggestionSnoozedUntil: Date? = nil
    /// The suggestions (`BibleStudyHabitTime.Suggestion.key`, comma separated) whose card was already shown after a completed
    /// session: the card comes once per new suggestion; the settings page keeps showing it. Not part of the backup.
    var bibleStudySuggestionShownKeys: String? = nil
    /// The one-time upgrade of "Helle Lichter ausmachen" (offset 60) in an untouched five-point list was done. Not part of the
    /// backup: it only keeps a list that the user changed afterwards from being upgraded again.
    var lightsOffsetUpgradeDone: Bool = false
    /// The routine card and the evening line in "Planen".
    var showsRoutinesInPlan: Bool = true
    /// "Notizen an ChatGPT senden": a thought note may be sent, only on a tap on "Vorschläge holen".
    var noteSuggestionConsent: Bool = false

    /// Order of the note lists (`NoteSortOrder` raw value); one setting for all folders.
    var noteSortOrderRaw: String = "modified"
    /// Turns the order of the note lists around ("Älteste zuerst"; for the title order "Z bis A"). One setting for all folders.
    var noteSortAscending: Bool = false
    /// Date groups ("Heute", "Letzte 7 Tage", months) in the note lists; has no effect on the title order.
    var noteGroupsByDate: Bool = true

    /// The lock of the notes (NL1a). "Mit Face ID schützen": locked notes (and, with the next switch, private folders) stay
    /// hidden until the device owner is checked. These three values belong to this device and are not part of a backup.
    var noteLockEnabled: Bool = false
    /// "Private Ordner sperren": journal, Bible Study and Dream Log are protected like locked notes.
    var noteLockPrivateFolders: Bool = false
    /// The explanation before the first lock was shown (`NoteLockIntroSheet`).
    var noteLockExplained: Bool = false

    /// The habit "Bewegung" was switched once from "Training erfasst" to the combined source (GW1c). Device state, not part of a
    /// backup: it only keeps a habit that the user changed afterwards from being switched again.
    var movementSourceMigrated: Bool = false

    /// Data backup (#158). "Tagebuch und Bible Study einschließen" applies to "Jetzt sichern" and the automatic backup.
    var backupIncludesPrivateNotes: Bool = true
    var autoBackupEnabled: Bool = false
    /// Security-scoped bookmark of the folder for automatic backups. Tied to this device, so it is not part of a backup.
    var backupFolderBookmark: Data? = nil
    var lastAutoBackupAt: Date? = nil
    /// Why the last automatic backup failed; shown in the settings, blocks nothing.
    var lastBackupError: String? = nil
    /// Backups are encrypted with the password of this device (DS6b). The key is in the Keychain of this iPhone; neither the switch
    /// nor the key is part of a backup, so a restore never turns encryption on or off.
    var backupEncryptionEnabled: Bool = false
    /// The one-time question "Passwort festlegen?" when the automatic backup is switched on without a password was shown.
    var backupPlainHintShown: Bool = false

    /// Quiet hours (plan quiet-hours, #169): task and deadline notifications that fall into the window move to its end.
    var quietHoursEnabled: Bool = false
    /// The window starts at `bedtimeMinutes`; `quietStartMinutes` applies only while this is off.
    var quietHoursStartsAtBedtime: Bool = true
    var quietStartMinutes: Int = 1380
    var quietEndMinutes: Int = 420

    /// JSON of `ReminderDefaults` (plan P4); `nil` means the defaults that behave like the former lead time.
    var reminderDefaultsData: Data? = nil
    /// Focus filter "Mitteilungen zurückhalten" (runtime state, not a preference): set while a Focus with the filter is
    /// active, and the start kept after it ended until the notifications that came due meanwhile were caught up.
    var focusQuietSince: Date? = nil
    var focusQuietCatchUpFrom: Date? = nil
    var focusQuietCatchUpAt: Date? = nil
    /// Upper bound of the catch-up window, see `FocusQuiet.State.catchUpUntil`.
    var focusQuietCatchUpUntil: Date? = nil

    /// Focus timer (plan P3, #161): durations of the phases, the number of rounds and whether breaks are used at all.
    var focusWorkMinutes: Int = 25
    var focusShortBreakMinutes: Int = 5
    var focusLongBreakMinutes: Int = 15
    var focusRounds: Int = 4
    var focusUsesPomodoro: Bool = true
    /// "Dauer beim Start fragen": the start sheet (FO7b) is shown before a session starts.
    var focusAsksDurationAtStart: Bool = true
    /// Minutes of the last choice in the start sheet; `nil` before the first one.
    var focusLastStartMinutes: Int? = nil
    /// "Erfahrungswerte in der Planung nutzen" (#162): the AI planning gets an expected effort per task.
    var effortHistoryInPlanning: Bool = true

    /// Travel time before events with a place (#168). The home address and its coordinates stay on this device; the
    /// address text goes to Apple Maps only, to look up the way, never to ChatGPT.
    var travelTimeEnabled: Bool = true
    var homeAddress: String? = nil
    var homeLatitude: Double? = nil
    var homeLongitude: Double? = nil
    /// `TravelTransport` raw value.
    var travelTransportRaw: String = "automobile"
    /// "Rückweg anzeigen" (PL15c): the way home after the last event and before a long gap; off by default.
    var travelShowsReturn: Bool = false

    /// Voice: microphone in conversations (plan voice-chat, SP7a).
    var voiceInputEnabled: Bool = true
    /// The one-time explanation before the first recording (SP8a) was confirmed.
    var voiceExplained: Bool = false
    /// "auto" follows the iPhone language; otherwise a `VoiceLanguage` raw value.
    var voiceRecognitionLanguage: String = "auto"
    /// The language recipes are created in (#216): "auto" follows the app language, otherwise a `VoiceLanguage` raw value.
    var recipeLanguage: String = "auto"
    /// The language the voice chat answers in (Einstellungen › Sprachen): "spoken" answers in the language the user speaks,
    /// otherwise a `VoiceLanguage` raw value. `nil` until `migrateVoiceAnswerLanguageIfNeeded()` derived it from the former
    /// shared value `voiceRecognitionLanguage`, which is now the dictation language only.
    var voiceAnswerLanguage: String? = nil
    /// The language of new shopping items: "recipes" follows the recipe language, "auto" the app language, otherwise a
    /// `VoiceLanguage` raw value.
    var shoppingLanguage: String = "recipes"
    /// JSON of `[String: String]`: the language last chosen on the dictation switch per place (`DictationPlace`). Stays on
    /// this device and is not part of the backup.
    var dictationPlaceLanguagesData: Data? = nil
    /// The raw value of the language the open shopping items were last translated into, or kept in with "So lassen" (L6). `nil`
    /// before the first run. Stays on this device and is not part of the backup: after a restore the list adopts its current
    /// language and shows no card.
    var shoppingItemsLanguage: String? = nil
    /// `ReadAloudPolicy` raw value; "never" by default (SP3).
    var voiceReadAloud: String = "never"
    /// Chosen system voices per language; nil picks the best installed voice.
    var voiceGermanVoiceID: String? = nil
    var voiceEnglishVoiceID: String? = nil
    /// `AVSpeechUtterance.rate`, 0...1.
    var voiceRate: Double = 0.5
    /// Read action cards aloud when answers are read (SP4a).
    var voiceAnnounceActions: Bool = true
    /// Voice mode (SP5a, Task 12): seconds of pause before sending, seconds of silence before pausing, and
    /// whether the one-time explanation was shown.
    var voiceModeSendDelay: Double = 2
    var voiceModeSilenceLimit: Double = 30
    var voiceModeExplained: Bool = false

    /// The Siri tip above the shopping list / the drink buttons was closed or its shortcut ran once (#188 SI3). Hint state of the
    /// device; not part of the backup.
    var siriTipShoppingDone: Bool = false
    var siriTipWaterDone: Bool = false

    /// "Daily advice" (#364): one Carnegie card per day. The main switch also drives the widget (App Group `ControlState`);
    /// the two place switches choose where the card shows up in the app. All three are part of the backup.
    var adviceEnabled: Bool = true
    var adviceShowsInMorning: Bool = true
    var adviceShowsInPlan: Bool = true
    /// The day (`PlanDay.dayKey`) on which the advice row in "Planen" was hidden; it stays away for the rest of that day. Not part
    /// of the backup.
    var adviceRowDismissedDayKey: String? = nil
    /// The day on which the answer side of the day's card was shown ("angesehen"). Not part of the backup.
    var adviceSeenDayKey: String? = nil

    /// "Freunde": the three circles in days (an own value per person overrides them), the three switches for where the app
    /// suggests contacts, and the day on which the suggestion of the day was dealt with. The values and switches are part of the
    /// backup; the day is not (it belongs to the day it was written on).
    var friendCloseDays: Int = 14
    var friendFriendsDays: Int = 28
    var friendAcquaintancesDays: Int = 84
    var friendMorningSuggestionEnabled: Bool = true
    var friendEveningQuestionEnabled: Bool = true
    var friendCalendarSuggestionsEnabled: Bool = true
    /// "YYYY-MM-DD": the day on which the suggestion in the morning start was taken over as a task.
    var friendSuggestionDoneDayKey: String? = nil

    /// "Finanzen": the switch of the area, the one-time sheets, the lock, the backup switch, the estimates and the tax values.
    /// All of it belongs to the finance data: it travels in the finance part of an encrypted backup (`FinanceSettingsBackup`),
    /// never in `AppSettingsBackup`.
    var financeEnabled: Bool = false
    /// The sheet shown when the area is switched on for the first time was shown.
    var financeIntroShown: Bool = false
    /// The one-time question whether the backup encryption should be switched on was asked.
    var financeEncryptionPromptShown: Bool = false
    /// "Finanzen mit Face ID schützen"; takes effect only with a device passcode.
    var financeLockEnabled: Bool = true
    /// Finance data go into the encrypted backup.
    var financeInBackup: Bool = true
    /// Estimated variable spending per month, in cents.
    var financeVariableSpendingCents: Int = 0
    /// Width of the estimate band in percent (a setting, not a measurement).
    var financeVariableMarginPercent: Int = 15
    /// Minimum buffer in cents.
    var financeBufferCents: Int = 0
    /// The two kinds of local tasks the area may create; each can be switched off.
    var financeCancelTaskOffered: Bool = true
    var financeBalanceTaskOffered: Bool = true
    /// `TaskID.key` of the task "Kontostände eintragen"; empty when there is none.
    var financeBalanceTaskKey: String = ""
    /// Tax rate in thousandths of a percent (26375 = 26.375 %).
    var financeTaxRateMilliPercent: Int = 26_375
    /// Still free saver's allowance in cents (100000 = 1,000 EUR, single assessment).
    var financeTaxAllowanceCents: Int = 100_000
    /// Partial exemption in percent (0, 15 or 30).
    var financeTaxPartialExemptionPercent: Int = 30
    /// "YYYY-MM-DD" of the last change of the tax values; empty means the start values.
    var financeTaxValuesDayKey: String = ""

    /// "Warte auf": whether the section at the end of the task list is expanded, whether a follow-up day brings a notification, and
    /// the preselected distance of the follow-up date in days (0 = no date). All three are part of the backup.
    var waitingSectionExpanded: Bool = false
    var waitingFollowUpNotifications: Bool = true
    var waitingDefaultFollowUpDays: Int = 3

    /// The preselected follow-up distance, limited to the allowed range.
    var waitingDefaultDays: Int {
        min(max(waitingDefaultFollowUpDays, WaitingRule.allowedDefaultDays.lowerBound), WaitingRule.allowedDefaultDays.upperBound)
    }

    /// The three circles as the rules of the friend lamp want them (each value inside 1...365).
    var friendRhythm: FriendRhythm {
        get { FriendRhythm(closeDays: friendCloseDays, friendsDays: friendFriendsDays, acquaintancesDays: friendAcquaintancesDays) }
        set {
            friendCloseDays = FriendRhythm.clamped(newValue.closeDays)
            friendFriendsDays = FriendRhythm.clamped(newValue.friendsDays)
            friendAcquaintancesDays = FriendRhythm.clamped(newValue.acquaintancesDays)
        }
    }

    /// The focus timer durations as the rules want them (clamped).
    var focusTimerSettings: FocusTimerSettings {
        get {
            FocusTimerSettings(workMinutes: focusWorkMinutes, shortBreakMinutes: focusShortBreakMinutes,
                               longBreakMinutes: focusLongBreakMinutes, rounds: focusRounds, isPomodoro: focusUsesPomodoro)
        }
        set {
            let clamped = newValue.clamped
            focusWorkMinutes = clamped.workMinutes
            focusShortBreakMinutes = clamped.shortBreakMinutes
            focusLongBreakMinutes = clamped.longBreakMinutes
            focusRounds = clamped.rounds
            focusUsesPomodoro = clamped.isPomodoro
        }
    }

    /// The quick-button portions as the rules want them (three values, each inside the range, in the user's order).
    var drinkPresets: [Int] {
        get { DrinkPresets.resolved([drinkPreset1Milliliters, drinkPreset2Milliliters, drinkPreset3Milliliters]) }
        set {
            let resolved = DrinkPresets.resolved(newValue)
            drinkPreset1Milliliters = resolved[0]
            drinkPreset2Milliliters = resolved[1]
            drinkPreset3Milliliters = resolved[2]
        }
    }

    /// The reminder times of Bible Study; an unreadable or missing list is empty.
    var bibleStudyReminderTimes: [BibleStudyReminderTime] {
        get { decodedSettings.bibleStudyTimes.decoded(bibleStudyReminderTimesData, default: []) }
        set { bibleStudyReminderTimesData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }

    var bibleStudyOffer: BibleStudyOffer {
        get { BibleStudyOffer(rawValue: bibleStudyOfferRaw) ?? .evening }
        set { bibleStudyOfferRaw = newValue.rawValue }
    }

    var noteSortOrder: NoteSortOrder {
        get { NoteSortOrder(rawValue: noteSortOrderRaw) ?? .modified }
        set { noteSortOrderRaw = newValue.rawValue }
    }

    static let maximumPlanningRules = 5

    var aiPlanningRules: [String] {
        get { decodedSettings.planningRules.decoded(aiPlanningRulesData, default: []) }
        set { aiPlanningRulesData = try? JSONEncoder().encode(Array(newValue.prefix(Self.maximumPlanningRules))) }
    }

    var weekSchedule: WeekSchedule {
        get { decodedSettings.schedule.decoded(weekScheduleData, default: .standard) }
        set { weekScheduleData = try? JSONEncoder().encode(newValue) }
    }

    // MARK: Goal planning (strand G of the nutrition plan; all new fields of that strand stay together here)

    /// Body values for the cross-check of goals, typed by the user as the fallback for Health. Height in whole centimetres,
    /// birth year only (never the date of birth), `FormulaSex` raw value.
    var bodyHeightCm: Int? = nil
    var birthYear: Int? = nil
    var formulaSexRaw: String? = nil
    /// The body fields whose typed value wins over Health (comma-separated `BodyField` raw values): the user changed them on purpose.
    /// Without the marker a typed value is only the fallback for a silent Health. Optional, so existing stores migrate without a value.
    var bodyOverridesRaw: String? = nil
    /// What Health delivered at the last reading of the group `bodyProfile`, in the same shape. A later silent answer keeps these.
    var healthBodyHeightCm: Int? = nil
    var healthBirthYear: Int? = nil
    var healthFormulaSexRaw: String? = nil
    /// When Health last delivered at least one body value; device state, not part of the backup.
    var healthBodyProfileReadAt: Date? = nil
    /// The consent "Ziele mit ChatGPT planen" (decision PV1b): only the chat "Ziele planen" and only the data package the user selects
    /// before each conversation. Off by default; a backup without the field restores it as off.
    var goalPlanningConsent: Bool = false
    /// The groups of the data package the user switched off at the last conversation, as comma-separated `GoalDataGroup` raw values.
    /// A device preference, not part of the backup.
    var goalDataOffGroupsRaw: String? = nil

    /// The groups that start switched off in the data sheet.
    var goalDataOffGroups: Set<GoalDataGroup> {
        get { Set((goalDataOffGroupsRaw ?? "").split(separator: ",").compactMap { GoalDataGroup(rawValue: String($0)) }) }
        set { goalDataOffGroupsRaw = newValue.isEmpty ? nil : newValue.map(\.rawValue).sorted().joined(separator: ",") }
    }

    /// The body values the user typed.
    var typedBodyValues: BodyProfileValues {
        get { BodyProfileValues(heightCm: bodyHeightCm, birthYear: birthYear, sex: formulaSexRaw.flatMap(FormulaSex.init(rawValue:))) }
        set {
            bodyHeightCm = newValue.heightCm
            birthYear = newValue.birthYear
            formulaSexRaw = newValue.sex?.rawValue
        }
    }

    /// The body fields the user overrides on purpose.
    var bodyOverrides: Set<BodyField> {
        get { Set((bodyOverridesRaw ?? "").split(separator: ",").compactMap { BodyField(rawValue: String($0)) }) }
        set { bodyOverridesRaw = newValue.isEmpty ? nil : newValue.map(\.rawValue).sorted().joined(separator: ",") }
    }

    /// The body values Health delivered at the last reading.
    var healthBodyValues: BodyProfileValues {
        get {
            BodyProfileValues(heightCm: healthBodyHeightCm, birthYear: healthBirthYear,
                              sex: healthFormulaSexRaw.flatMap(FormulaSex.init(rawValue:)))
        }
        set {
            healthBodyHeightCm = newValue.heightCm
            healthBirthYear = newValue.birthYear
            healthFormulaSexRaw = newValue.sex?.rawValue
        }
    }

    init() {}

    /// Returns the single settings object, creating it on first access.
    @MainActor
    static func current(in context: ModelContext) throws -> AppSettings {
        if let existing = try context.fetch(FetchDescriptor<AppSettings>()).first {
            return existing
        }
        let settings = AppSettings()
        context.insert(settings)
        try context.save()
        return settings
    }
}

extension AppSettings {
    /// One-time takeover when the workout goal moved from a count to minutes: a switched-off goal (0) stays off;
    /// any other count keeps the minute default. Runs once, also on a fresh install, so it never touches a later choice.
    func migrateWorkoutGoalIfNeeded() {
        guard !workoutGoalMigrated else { return }
        if goalWorkoutsPerWeek == 0 { goalWorkoutMinutesPerWeek = 0 }
        workoutGoalMigrated = true
    }

    /// The stored language settings as the rules read them.
    var contentLanguages: ContentLanguages {
        ContentLanguages(dictation: voiceRecognitionLanguage, answer: voiceAnswerLanguage, recipe: recipeLanguage,
                         shopping: shoppingLanguage,
                         places: decodedSettings.languages.value(for: dictationPlaceLanguagesData, decode: ContentLanguages.decodePlaces))
    }

    /// The dictation language at `place`: the language remembered there, else the dictation setting (shopping: its own language).
    func dictationLanguage(at place: DictationPlace) -> VoiceLanguage {
        contentLanguages.dictationLanguage(at: place)
    }

    /// Remembers the language the user switched to while dictating at `place` (SP4b). The switch applies at this place only and
    /// goes away again when it is switched back to the dictation setting. The shopping list has no entry of its own: its switch
    /// is the shopping language (SP5b).
    func rememberDictationLanguage(_ language: VoiceLanguage, at place: DictationPlace) {
        if place == .shopping {
            shoppingLanguage = language.rawValue
        } else {
            dictationPlaceLanguagesData = ContentLanguages.encodePlaces(contentLanguages.places(switching: place, to: language))
        }
    }

    /// The text of the consent for sorting and translating shopping items that is current now (version 1 names translating too).
    static let currentShoppingSortConsentVersion = 1

    /// Whether the user agreed to the current text of the consent; a consent given for an earlier text asks again once.
    var hasShoppingSortConsent: Bool {
        get { shoppingSortConsent && shoppingSortConsentVersion >= Self.currentShoppingSortConsentVersion }
        set {
            shoppingSortConsent = newValue
            shoppingSortConsentVersion = newValue ? Self.currentShoppingSortConsentVersion : 0
        }
    }

    /// The tap on the language mark of the shopping list (SP5b): the other language, stored as a fixed value. From "Wie Rezepte"
    /// or "Wie die App" it also becomes fixed, so a later change of the recipe or app language does not switch the list silently.
    func toggleShoppingLanguage() {
        shoppingLanguage = (contentLanguages.shoppingLanguage() == .german ? VoiceLanguage.english : .german).rawValue
    }

    /// One-time takeover when the voice chat answer language became its own setting: it starts from the former shared value
    /// `voiceRecognitionLanguage`, so the app behaves as before the update. Writes only while the answer language has never
    /// been set, so a later change of the dictation language leaves the answer language alone.
    func migrateVoiceAnswerLanguageIfNeeded() {
        guard voiceAnswerLanguage == nil else { return }
        voiceAnswerLanguage = ContentLanguages.migratedAnswer(fromDictation: voiceRecognitionLanguage)
    }

    /// The quiet hours the settings describe; `nil` when switched off or empty.
    var quietHours: QuietHours? {
        QuietHours.resolved(enabled: quietHoursEnabled, startsAtBedtime: quietHoursStartsAtBedtime, bedtimeMinutes: bedtimeMinutes,
                            startMinutes: quietStartMinutes, endMinutes: quietEndMinutes)
    }

    /// The reminders entries get without a list of their own; `leadTimeMinutes` stays in the schema as the source of the
    /// migrated defaults.
    var reminderDefaults: ReminderDefaults {
        get {
            let key = DecodedSettings.ReminderKey(data: reminderDefaultsData, leadTimeMinutes: leadTimeMinutes)
            return decodedSettings.reminders.value(for: key) { ReminderDefaults.decode($0.data, leadTimeMinutes: $0.leadTimeMinutes) }
        }
        set { reminderDefaultsData = newValue.encoded() }
    }

    /// The Focus filter state, see `FocusQuiet`.
    var focusQuietState: FocusQuiet.State {
        get {
            FocusQuiet.State(since: focusQuietSince, catchUpFrom: focusQuietCatchUpFrom, catchUpAt: focusQuietCatchUpAt,
                             catchUpUntil: focusQuietCatchUpUntil)
        }
        set {
            focusQuietSince = newValue.since
            focusQuietCatchUpFrom = newValue.catchUpFrom
            focusQuietCatchUpAt = newValue.catchUpAt
            focusQuietCatchUpUntil = newValue.catchUpUntil
        }
    }

    /// Task sources whose switch for notifications is on.
    var notifiedTaskSources: Set<TaskSource> {
        var sources: Set<TaskSource> = []
        if jiraTaskNotifications { sources.insert(.jira) }
        if githubTaskNotifications { sources.insert(.github) }
        if reminderTaskNotifications { sources.insert(.reminders) }
        if localTaskNotifications { sources.insert(.local) }
        return sources
    }
}

extension AppSettings {
    /// The online search may send a request: the user agreed. The contact address is optional and does not matter here.
    var isFoodLookupEnabled: Bool { foodLookupConsent }

    /// Takes over what the user typed into the contact field. A valid address is stored; an empty field removes it (the requests then
    /// name the project URL and the online search stays on); anything else changes nothing. Returns what happened, for the message.
    @discardableResult
    func commitFoodLookupContact(_ entered: String) -> ProductSearchRules.ContactChange {
        let change = ProductSearchRules.contactChange(entered: entered)
        switch change {
        case .cleared:
            foodLookupContact = nil
        case .accepted(let address):
            foodLookupContact = address
        case .invalid:
            break
        }
        return change
    }

    /// The user agreed to the online search, with the given address or without one (an empty entry). Does nothing for an entry that is
    /// neither empty nor a valid address.
    func agreeToFoodLookup(contact entered: String) {
        switch ProductSearchRules.contactChange(entered: entered) {
        case .cleared:
            foodLookupContact = nil
        case .accepted(let address):
            foodLookupContact = address
        case .invalid:
            return
        }
        foodLookupConsent = true
    }

    /// The further nutrients the screens show: fiber and sugar always, saturated fat and salt when switched on (decision NU1b).
    var visibleNutrients: [Nutrient] {
        Nutrient.allCases.filter { nutrient in
            switch nutrient {
            case .fiber, .sugar: true
            case .saturatedFat: saturatedFatEnabled
            case .salt: saltEnabled
            }
        }
    }
}
