import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The data backup (#158). All data is invented.
@MainActor
struct BackupTests {
    final class Clock { var now = testNow() }
    let clock = Clock()
    let calendar = testCalendar()
    let source: ModelContainer
    let sourceSettings: AppSettings
    let backup: BackupService
    let sourceFiles: NoteAttachmentStore
    let sourceKeys: BackupKeyStore
    let sourceSafetyDirectory = FileManager.default.temporaryDirectory.appending(path: "backup-safety-" + UUID().uuidString, directoryHint: .isDirectory)
    let sourceDirectory = FileManager.default.temporaryDirectory.appending(path: "backup-source-" + UUID().uuidString, directoryHint: .isDirectory)

    init() throws {
        source = try ModelContainerFactory.make(inMemory: true)
        sourceSettings = try AppSettings.current(in: source.mainContext)
        // The app takes the answer language over at launch, so a backup always carries it.
        sourceSettings.migrateVoiceAnswerLanguageIfNeeded()
        let clock = self.clock
        sourceFiles = NoteAttachmentStore(context: source.mainContext, directory: sourceDirectory, now: { clock.now })
        sourceKeys = .inMemory()
        backup = BackupService(context: source.mainContext, settings: sourceSettings, calendar: calendar, appVersion: "1.0-test",
                               now: { clock.now }, attachments: sourceFiles, keyStore: sourceKeys,
                               safetyCopyDirectory: sourceSafetyDirectory)
        Self.populate(source.mainContext, settings: sourceSettings, now: clock.now)
        Self.addAttachments(sourceFiles, context: source.mainContext)
    }

    /// A target with its own settings record, as a fresh install has.
    private func makeTarget(directory: URL = FileManager.default.temporaryDirectory.appending(path: "backup-target-" + UUID().uuidString, directoryHint: .isDirectory))
        throws -> (container: ModelContainer, settings: AppSettings, service: BackupService, files: NoteAttachmentStore) {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let clock = self.clock
        let files = NoteAttachmentStore(context: container.mainContext, directory: directory, now: { clock.now })
        let service = BackupService(context: container.mainContext, settings: settings, calendar: calendar, appVersion: "1.0-test",
                                    now: { clock.now }, attachments: files, keyStore: .inMemory(),
                                    safetyCopyDirectory: directory.appending(path: "safety", directoryHint: .isDirectory))
        return (container, settings, service, files)
    }

    // MARK: Test data

    /// One record of every model in the backup, with values that differ from the defaults.
    static func populate(_ context: ModelContext, settings: AppSettings, now: Date) {
        let day = PlanDay(year: 2026, month: 11, day: 18)
        settings.goalKilocalories = 2100
        settings.bedtimeMinutes = 1320
        settings.selectedCalendarIDs = ["cal-1", "cal-2"]
        settings.shoppingListID = "list-7"
        settings.noteSortOrderRaw = "title"
        settings.aiModelsData = Data("[models]".utf8)
        settings.backupIncludesPrivateNotes = true
        settings.autoBackupEnabled = true
        settings.backupFolderBookmark = Data("bookmark".utf8)

        let task = LocalTask(title: "Quellen sichten", createdAt: now)
        task.notes = "Drei Quellen"
        task.dueYear = 2026; task.dueMonth = 11; task.dueDay = 20
        task.priorityRaw = 2
        task.estimateMinutes = 45
        task.recurrenceData = Data("{\"rule\":1}".utf8)
        context.insert(task)
        context.insert(LocalOccurrenceCompletion(taskID: task.id, completedAt: now, previousDue: DueDate(year: 2026, month: 11, day: 19),
                                                 previousCount: 3, revision: 2))
        let assignment = DayAssignment(taskKey: "local|1", day: day, order: 3, createdAt: now)
        context.insert(assignment)
        context.insert(DayOverrideRecord(day: day, override: .off))
        context.insert(ReminderEstimateRecord(reminderID: "rem-1", minutes: 25))
        context.insert(EventTaskLink(eventKey: "evt-1", taskKey: "local|1", createdAt: now))
        context.insert(RecurringEffortValue(reminderID: "rem-2", from: day, minutes: 30))
        context.insert(RecurringEffortOverride(reminderID: "rem-2", day: day, minutes: 0))
        context.insert(RecurringOccurrenceDone(reminderID: "rem-2", day: day))
        context.insert(DayLunchRecord(day: day, startMinutes: 750, minutes: 45))
        context.insert(EventAvailabilityMark(eventKey: "evt-2", seriesFrom: now, isFree: true))
        context.insert(EventTravelOverride(TravelOverride(eventKey: "evt-2", seriesFrom: now, mode: .fixed(minutes: 35))))
        context.insert(EventMergeDecision(key: "merge-1", placeholderEventID: "evt-3", ruleTitle: "Vorlesung", ruleCalendarID: "cal-1", isMerged: true))
        let mark = EventDeadlineMark(eventKey: "evt-4", externalID: "ext-4", calendarID: "cal-2", title: "Klausur", start: now, isAllDay: true,
                                     isSeries: false, createdAt: now)
        mark.lastSeen = now
        context.insert(mark)
        context.insert(DeadlineEventLink(deadlineKey: "event:evt-4", eventKey: "evt-5", isSeries: true, externalID: "ext-5", calendarID: "cal-2",
                                         title: "Lernen", start: now, deadlineTitle: "Klausur", until: now.addingTimeInterval(86_400), createdAt: now))
        context.insert(DeadlineSuggestionDismissal(eventKey: "evt-6", start: now))
        context.insert(ReminderOverrideRecord(ReminderOverride(itemKey: "deadline:evt-4", scope: .seriesFrom(day), storage: .tagwerk,
                                                               offsets: [.before(amount: 2, unit: .days)]), updatedAt: now))
        settings.reminderDefaultsData = ReminderDefaults.legacy(leadTimeMinutes: 90).encoded()
        let meal = MealRecord(MealValue(id: UUID(), date: now, kind: .lunch, title: "Nudeln", items: [], origin: .manual), estimatedAt: now, healthVersion: 3)
        meal.healthSynced = true
        context.insert(meal)
        context.insert(DrinkRecord(DrinkValue(id: UUID(), date: now, milliliters: 250), healthVersion: 2))
        let weight = WeightRecord(WeightValue(id: UUID(), date: now, kilograms: 81.4, bodyFatPercent: 22.5), healthVersion: 3)
        weight.healthSynced = true
        context.insert(weight)
        let workout = WorkoutRecord(id: UUID(), activity: .running, start: now, minutes: 40, kilocalories: 310.5, healthVersion: 2)
        workout.healthSynced = true
        workout.energyInHealth = false
        context.insert(workout)
        let category = ShoppingCategory(name: "Backwaren", sortIndex: 4, builtinKey: nil, createdAt: now)
        context.insert(category)
        context.insert(ShoppingAssignment(nameKey: "brot", categoryID: category.id, sourceRaw: "manual", updatedAt: now))

        let folder = NoteFolderRecord(name: "Studium", parentID: nil, order: 2, now: now)
        context.insert(folder)
        let own = NoteRecord(text: "Geschenkidee\nBuch", wasDictated: true, now: now)
        own.folderID = folder.id
        own.isPinned = true
        own.processedAt = now
        own.derivedActionCount = 2
        context.insert(own)
        let eveningFolder = NoteFolderRecord(name: "Tagesabschluss", order: 4, role: .eveningRoutine, now: now)
        context.insert(eveningFolder)
        let thought = NoteRecord(text: "Ruhiger Tag", kind: .evening, dayKey: "2026-11-18", now: now)
        thought.folderID = eveningFolder.id
        context.insert(thought)
        let brainDumpFolder = NoteFolderRecord(name: "Brain Dump", order: 3, role: .brainDump, now: now)
        context.insert(brainDumpFolder)
        let brainDumpNote = NoteRecord(text: "Kopf leeren", now: now)
        brainDumpNote.folderID = brainDumpFolder.id
        context.insert(brainDumpNote)
        let dreamFolder = NoteFolderRecord(name: "Dream Log", order: 5, role: .dreamLog, now: now)
        context.insert(dreamFolder)
        let dream = NoteRecord(text: "Traum vom Meer", kind: .dream, dayKey: "2026-11-18", now: now)
        dream.folderID = dreamFolder.id
        context.insert(dream)
        let trashed = NoteRecord(text: "Alt", now: now)
        trashed.deletedAt = now
        trashed.importSourceID = "abc"
        context.insert(trashed)
        let journalFolder = NoteFolderRecord(name: "Tagebuch mit Gott", role: .journal, now: now)
        context.insert(journalFolder)
        let journal = NoteRecord(text: "Allgemeine Stimmung\nDankbar", kind: .journal, dayKey: "2026-11-18", now: now)
        journal.folderID = journalFolder.id
        context.insert(journal)
        let bibleFolder = NoteFolderRecord(name: "Bible Study", role: .bibleStudy, now: now)
        context.insert(bibleFolder)
        let bibleNote = NoteRecord(text: "Römer\n\nNotizen", kind: .bibleStudy, now: now)
        bibleNote.folderID = bibleFolder.id
        bibleNote.bookKey = "45"
        context.insert(bibleNote)
        let session = BibleStudySessionRecord(dayKey: "2026-11-18", book: "45", passage: "3,21-31", noteID: bibleNote.id, startedAt: now)
        session.completedAt = now
        session.startChapter = 3
        session.startVerse = 21
        session.endChapter = 4
        session.endVerse = 9
        context.insert(session)
        let readingPlan = BibleReadingPlanRecord(book: "45", unit: .verses, amount: 15, startDayKey: "2026-11-16", createdAt: now)
        var readingPlanValue = BibleReadingPlan(
            book: 45, sections: BibleReadingPlanBuilder.sections(book: 45, from: BibleReference(chapter: 1, verse: 1), toChapter: 16,
                                                                 unit: .verses, amount: 15),
            weekdays: [2, 3, 4, 5, 6], anchorDay: PlanDay(year: 2026, month: 11, day: 16))
        readingPlanValue.markRead(throughSection: 3)
        readingPlanValue.redistribute(from: PlanDay(year: 2026, month: 11, day: 18))
        readingPlan.apply(readingPlanValue)
        readingPlan.closedAt = now
        context.insert(readingPlan)

        settings.friendCloseDays = 10
        settings.friendFriendsDays = 30
        settings.friendAcquaintancesDays = 90
        settings.friendMorningSuggestionEnabled = false
        settings.friendEveningQuestionEnabled = false
        settings.friendCalendarSuggestionsEnabled = false
        settings.friendSuggestionDoneDayKey = "2026-11-18"
        let friend = FriendRecord(givenName: "Jonas", familyName: "Weber", circle: .close, createdAt: now)
        friend.contactIdentifier = "contact-jonas"
        friend.thumbnail = Data([0xFF, 0xD8, 0x01, 0x02, 0xFF, 0xD9])
        friend.birthdayMonth = 3
        friend.birthdayDay = 4
        friend.customIntervalDays = 10
        friend.snoozedUntilKey = "2026-11-25"
        friend.isPaused = true
        friend.note = "Mag Bouldern"
        friend.taskKey = "local:5F3A"
        context.insert(friend)
        context.insert(FriendContactRecord(friendID: friend.id, dayKey: "2026-11-10", kind: .called, note: "Geburtstag", source: .evening,
                                           eventKey: "evt-9", createdAt: now))
        context.insert(FriendSuggestionDismissal(eventKey: "evt-9", friendID: friend.id, start: now))

        settings.waitingSectionExpanded = true
        settings.waitingFollowUpNotifications = false
        settings.waitingDefaultFollowUpDays = 7
        let detachedMark = WaitingMark(taskKey: "github:I_77", createdAt: now)
        detachedMark.personName = "Mira"
        detachedMark.friendID = friend.id
        detachedMark.note = "Entwurf des Logos"
        detachedMark.followUp = PlanDay(year: 2026, month: 11, day: 23)
        detachedMark.updatedAt = now.addingTimeInterval(60)
        detachedMark.title = "Logo abstimmen"
        detachedMark.containerName = "beispiel/app"
        detachedMark.urlString = "https://github.com/beispiel/app/issues/77"
        detachedMark.detachedSince = now.addingTimeInterval(120)
        detachedMark.detachedReasonRaw = WaitingDetachedReason.handedOver.rawValue
        detachedMark.detachedDetail = "@mira"
        context.insert(detachedMark)
        let plainMark = WaitingMark(taskKey: "local:5F3A", createdAt: now)
        plainMark.title = "Quellen sichten"
        plainMark.containerName = "Lokal"
        context.insert(plainMark)

        let habit = Habit(name: "Lesen", symbol: "book", order: 1, source: .journal, daysPerWeek: 5, daylightMinutes: 30, start: day,
                          pausedSince: nil, pauses: [HabitPause(from: day, to: day.adding(days: 2, calendar: testCalendar()))])
        context.insert(HabitRecord(habit, createdAt: now))
        context.insert(HabitCheckRecord(habitID: habit.id, day: day, checkedAt: now))
        let routineDay = RoutineDayRecord(day: day)
        routineDay.gratitudeData = Data("[\"Sonne\"]".utf8)
        routineDay.startCompletedAt = now
        routineDay.startDismissed = true
        routineDay.closeCompletedAt = now
        routineDay.checkedItemIDsData = Data("[]".utf8)
        context.insert(routineDay)
        context.insert(EveningChecklistItemRecord(ChecklistItem(title: "Handy weglegen", order: 2, offsetMinutes: 60), createdAt: now))
        let focus = FocusMarkRecord(taskKey: "local|1", title: "Quellen sichten", day: day, order: 1, createdAt: now)
        focus.doneAt = now
        context.insert(focus)
        let focusState = FocusTimerState(start: now, settings: FocusTimerSettings(), pauses: [DateInterval(start: now.addingTimeInterval(600), duration: 120)],
                                         skips: [now.addingTimeInterval(1500)], endedAt: now.addingTimeInterval(1800))
        let focusSession = FocusSessionRecord(taskKey: "local|1", blockEventID: "evt-7", title: "Quellen sichten", state: focusState)
        focusSession.outcome = .completed
        focusSession.focusedSeconds = 1500
        focusSession.activityID = "activity-1"
        context.insert(focusSession)
        let effort = EffortSampleRecord(taskKey: "local|1", source: .local, labels: ["Studium"], estimateMinutes: 45, actualMinutes: 38,
                                        method: .partialBlock, completedAt: now)
        effort.trimmedEventID = "evt-7"
        effort.trimmedOriginalEnd = now.addingTimeInterval(3600)
        effort.trimmedNewEnd = now.addingTimeInterval(2400)
        context.insert(effort)
        settings.focusWorkMinutes = 50
        settings.focusShortBreakMinutes = 10
        settings.focusLongBreakMinutes = 30
        settings.focusRounds = 3
        settings.focusUsesPomodoro = false
        settings.effortHistoryInPlanning = false
        let reflection = WeekReflectionRecord(weekStart: day, updatedAt: now)
        reflection.wentWell = "Viel geschafft"
        reflection.burdens = "Wenig Schlaf"
        reflection.plannedHabits = true
        reflection.goalsProgress = "Projekt läuft"
        reflection.gratitudeTaken = true
        context.insert(reflection)
        context.insert(DayHealthRecord(DayHealth(day: day, activeKcal: 512.5, creditPercent: 75,
                                                 foreign: ForeignIntake(kcal: 340, protein: 12, carbs: 40, fat: 9,
                                                                        nutrients: NutrientValues(fiber: 5, sugar: 11, saturatedFat: 3, salt: 1.5),
                                                                        waterMilliliters: 250, sources: ["Yazio"])), updatedAt: now))
        context.insert(FoodRecord(FoodValue(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000F1") ?? UUID(), name: "Skyr natur",
                                            reference: .perPiece(grams: 150), kcal: 93, protein: 16.5, carbs: nil, fat: 0.3,
                                            nutrients: NutrientValues(fiber: nil, sugar: 6, saturatedFat: 0.2, salt: 0.15),
                                            origin: .openFoodFacts, barcode: "4000000000000",
                                            sourceNote: "Open Food Facts, abgerufen am 18.11.2026"), createdAt: now))
        context.insert(TaskActivityRecord(TaskActivityEntry(
            kind: .statusChanged, taskKey: "github:I_1", title: "Projektfortschritt", from: "Ready", to: "In progress",
            projectKeys: ["gitHubProject:PVT_1"], occurredAt: now), id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1") ?? UUID()))
        context.insert(TaskLoadRecord(taskKey: "github:I_1", level: .high, source: .manual, updatedAt: now))
        context.insert(TaskLoadRecord(taskKey: "local:2", level: .low, source: .ai, updatedAt: now))
        settings.foodLookupConsent = true
        settings.foodLookupContact = "backup@example.org"
        settings.activityCreditPercent = 75
        settings.countsForeignNutrition = true
        settings.saturatedFatEnabled = true
        settings.saltEnabled = true
        settings.bodyFatEnabled = true
        settings.morningWeightEnabled = false
        settings.adviceEnabled = false
        settings.adviceShowsInMorning = false
        settings.adviceShowsInPlan = false
        settings.goalPlansMigrated = true
        context.insert(GoalPlanRecord(GoalPlan(validFrom: day, kcal: 2100, proteinGrams: 110, carbsGrams: 240, fatGrams: 70,
                                               fiberGrams: 30, sugarLimitGrams: 50, waterMilliliters: 2500, stepsPerDay: 9000,
                                               workoutMinutesPerWeek: 180, activeKcalPerDay: 450, targetWeightKg: 72.5,
                                               paceKgPerWeek: -0.4, origin: .assistant, note: "Cut")))
        try? context.save()
    }

    /// One attachment of an own note and one of the journal entry, so the backup has to tell them apart.
    static func addAttachments(_ files: NoteAttachmentStore, context: ModelContext) {
        let notes = (try? context.fetch(FetchDescriptor<NoteRecord>())) ?? []
        let folder = FileManager.default.temporaryDirectory.appending(path: "backup-files-" + UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (text, name, bytes) in [("Geschenkidee\nBuch", "Plan.pdf", 1500), ("Allgemeine Stimmung\nDankbar", "Gebet.pdf", 900)] {
            // A different byte pattern per file, so one file's base64 is never a part of the other's.
            let factor = name == "Plan.pdf" ? 1 : 7
            guard let note = notes.first(where: { $0.text == text }) else { continue }
            let url = folder.appending(path: name)
            try? Data((0..<bytes).map { UInt8(($0 * factor + 3) % 251) }).write(to: url)
            _ = try? files.addFile(at: url, to: note.id)
            note.text += "\n" + (files.attachments(of: note.id).last.map { MarkdownText.reference(for: $0.id, name: name, isImage: false) } ?? "")
        }
        try? context.save()
    }

    // MARK: Helpers

    /// Each list of a `BackupEntities` as a set of its JSON texts, so the comparison ignores the order of a fetch.
    private func canonical(_ entities: BackupEntities) throws -> [String: Set<String>] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var result: [String: Set<String>] = [:]
        for child in Mirror(reflecting: entities).children {
            guard let label = child.label else { continue }
            if let settings = child.value as? AppSettingsBackup? {
                result[label] = settings.map { [String(decoding: (try? encoder.encode($0)) ?? Data(), as: UTF8.self)] } ?? []
            } else if let list = child.value as? [any BackupEntity] {
                result[label] = Set(try list.map { String(decoding: try encoder.encode($0), as: UTF8.self) })
            }
        }
        return result
    }

    private func entities(of context: ModelContext, settings: AppSettings, includePrivate: Bool = true,
                          attachments: NoteAttachmentStore? = nil) throws -> BackupEntities {
        try BackupEntities(collecting: context, settings: settings, includePrivate: includePrivate, attachments: attachments)
    }

    // MARK: Completeness

    @Test func everyModelOfTheSchema_isInTheBackupOrExcludedWithAReason() {
        let schemaNames = Set(ModelContainerFactory.schema.entities.map(\.name))
        let included = BackupEntities.modelNames
        let excluded = Set(BackupCoverage.excluded.keys)
        #expect(included.isDisjoint(with: excluded), "a model cannot be both in the backup and excluded")
        let undecided = schemaNames.subtracting(included).subtracting(excluded)
        #expect(undecided.isEmpty, "models without a backup decision: \(undecided.sorted())")
        let unknown = included.union(excluded).subtracting(schemaNames)
        #expect(unknown.isEmpty, "backup or exclusion entries for models that are not in the schema: \(unknown.sorted())")
        #expect(BackupCoverage.excluded.values.allSatisfy { !$0.isEmpty })
    }

    @Test func eventDurationRestoresIndependentlyOfTaskDuration() throws {
        sourceSettings.defaultEventMinutes = 90
        sourceSettings.defaultTaskMinutes = 45
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(target.settings.defaultEventMinutes == 90)
        #expect(target.settings.defaultTaskMinutes == 45)
        var legacy = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy["defaultEventMinutes"] = nil
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: legacy))
        older.apply(to: target.settings)
        #expect(target.settings.defaultEventMinutes == 60)
        #expect(target.settings.defaultTaskMinutes == 45)
    }

    @Test func settingsBackup_roundTripsWeekPlanningReminder() throws {
        sourceSettings.weekPlanningReminderEnabled = true
        sourceSettings.weekPlanningReminderWeekday = 6
        sourceSettings.weekPlanningReminderMinutes = 1140
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let decoded = try JSONDecoder().decode(AppSettingsBackup.self, from: data)
        let target = try makeTarget()
        decoded.apply(to: target.settings)
        #expect(target.settings.weekPlanningReminderEnabled)
        #expect(target.settings.weekPlanningReminderWeekday == 6 && target.settings.weekPlanningReminderMinutes == 1140)
        // An older backup without the three fields keeps the defaults of the target.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["weekPlanningReminderEnabled", "weekPlanningReminderWeekday", "weekPlanningReminderMinutes"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let fresh = try makeTarget()
        older.apply(to: fresh.settings)
        #expect(!fresh.settings.weekPlanningReminderEnabled)
        #expect(fresh.settings.weekPlanningReminderWeekday == 1 && fresh.settings.weekPlanningReminderMinutes == 1080)
    }

    @Test func backup_keepsJiraAndGitHubSelectionsSeparateAndReadsPreJiraSettings() throws {
        sourceSettings.selectedProjectIDs = ["existing-project"]
        sourceSettings.rememberSelection(["shared"], for: "github:viewer")
        sourceSettings.rememberSelection([], for: "jira:site")
        sourceSettings.jiraSelections = ["siteA-userA": ["siteA:project:42"], "siteB-userB": []]
        sourceSettings.jiraTaskNotifications = false
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(target.settings.selectedProjectIDs == ["existing-project"])
        #expect(target.settings.rememberedSelection(for: "github:viewer") == ["shared"])
        #expect(target.settings.rememberedSelection(for: "jira:site") == [])
        #expect(target.settings.rememberedSelection(for: "jira:other") == nil)
        #expect(target.settings.jiraSelections == sourceSettings.jiraSelections)
        #expect(!target.settings.jiraTaskNotifications)

        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["jiraSelectionsData"] = nil
        object["remoteManualSelectionsData"] = nil
        object["jiraTaskNotifications"] = nil
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let fresh = try makeTarget()
        fresh.settings.jiraSelections = ["kept": ["site:board:73"]]
        older.apply(to: fresh.settings)
        #expect(fresh.settings.jiraSelections == ["kept": ["site:board:73"]])
        #expect(fresh.settings.jiraTaskNotifications)
        #expect(fresh.settings.selectedProjectIDs == ["existing-project"])

        // A malformed provider selection cannot silently broaden what is loaded.
        let first = target.settings.jiraSelections
        sourceSettings.jiraSelectionsData = Data("invalid".utf8)
        AppSettingsBackup(sourceSettings).apply(to: target.settings)
        #expect(target.settings.jiraSelections == first)

        // A new backup with the default scope explicitly resets the target's previous selection.
        sourceSettings.jiraSelectionsData = nil
        AppSettingsBackup(sourceSettings).apply(to: target.settings)
        #expect(target.settings.jiraSelections.isEmpty)
    }

    @Test func backup_roundTripsRecentRepositories() throws {
        sourceSettings.recentRepositories = ["octo/app", "acme/platform"]
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(target.settings.recentRepositories == ["octo/app", "acme/platform"])
        // An older backup without the field keeps the list of the target.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["recentRepositories"] = nil
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let fresh = try makeTarget()
        fresh.settings.recentRepositories = ["kept/repo"]
        older.apply(to: fresh.settings)
        #expect(fresh.settings.recentRepositories == ["kept/repo"])
    }

    @Test func backup_roundTripsOffer() throws {
        sourceSettings.bibleStudyOffer = .both
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(target.settings.bibleStudyOffer == .both)
        // An older backup without the field keeps the evening as the place of Bible Study.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["bibleStudyOfferRaw"] = nil
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let fresh = try makeTarget()
        older.apply(to: fresh.settings)
        #expect(fresh.settings.bibleStudyOffer == .evening)
    }

    @Test func backup_roundTripsTimesAndSwitches() throws {
        let times = [BibleStudyReminderTime(minutes: 405, weekdays: [2, 3, 4, 5, 6]), BibleStudyReminderTime(minutes: 510, weekdays: [7, 1])]
        sourceSettings.bibleStudyReminderEnabled = true
        sourceSettings.bibleStudyReminderTimes = times
        sourceSettings.bibleStudyReminderShowsPassage = false
        sourceSettings.bibleStudySkippedDayKey = "2026-11-20"
        sourceSettings.bibleStudySuggestionSnoozedUntil = testNow()
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(target.settings.bibleStudyReminderEnabled && !target.settings.bibleStudyReminderShowsPassage)
        #expect(target.settings.bibleStudyReminderTimes == times)
        // "Heute nicht" and the snooze belong to the moment and are not restored.
        #expect(target.settings.bibleStudySkippedDayKey == nil && target.settings.bibleStudySuggestionSnoozedUntil == nil)
        // An older backup without the fields keeps the defaults of the target: off, no times, the passage shown.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["bibleStudyReminderEnabled", "bibleStudyReminderTimesData", "bibleStudyReminderShowsPassage"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let fresh = try makeTarget()
        older.apply(to: fresh.settings)
        #expect(!fresh.settings.bibleStudyReminderEnabled && fresh.settings.bibleStudyReminderTimes.isEmpty)
        #expect(fresh.settings.bibleStudyReminderShowsPassage)
    }

    @Test func focusStartSettings_roundTrip() throws {
        sourceSettings.focusAsksDurationAtStart = false
        sourceSettings.focusLastStartMinutes = 45
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(!target.settings.focusAsksDurationAtStart && target.settings.focusLastStartMinutes == 45)
        // A backup written before the start sheet keeps the defaults of the target.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["focusAsksDurationAtStart", "focusLastStartMinutes"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let fresh = try makeTarget()
        older.apply(to: fresh.settings)
        #expect(fresh.settings.focusAsksDurationAtStart && fresh.settings.focusLastStartMinutes == nil)
    }

    @Test func backup_roundTripsNoteAssistantConsent() throws {
        sourceSettings.noteAssistantConsent = true
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let decoded = try JSONDecoder().decode(AppSettingsBackup.self, from: data)
        let target = try makeTarget()
        #expect(!target.settings.noteAssistantConsent)
        decoded.apply(to: target.settings)
        #expect(target.settings.noteAssistantConsent)
    }

    @Test func backup_withoutTheField_keepsCurrentValue() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["noteAssistantConsent"] = nil
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try makeTarget()
        target.settings.noteAssistantConsent = true
        older.apply(to: target.settings)
        #expect(target.settings.noteAssistantConsent)
    }

    @Test func weekReflectionBackup_roundTripsNewFields() throws {
        let record = WeekReflectionRecord(weekStart: PlanDay(year: 2026, month: 11, day: 16), updatedAt: clock.now)
        record.goalsProgress = "Projekt läuft"
        record.gratitudeTaken = true
        let decoded = try JSONDecoder().decode(WeekReflectionBackup.self, from: JSONEncoder().encode(WeekReflectionBackup(record)))
        let restored = decoded.makeRecord()
        #expect(restored.goalsProgress == "Projekt läuft" && restored.gratitudeTaken)
    }

    @Test func weekReflectionBackup_decodesAnOlderBackupWithoutNewFields() throws {
        let json = """
        {"weekKey":"2026-11-16","wentWell":"Viel geschafft","burdens":"Wenig Schlaf","plannedAppointments":true,
         "plannedHabits":true,"plannedTasks":false,"updatedAt":0}
        """
        let decoder = JSONDecoder()
        let backup = try decoder.decode(WeekReflectionBackup.self, from: Data(json.utf8))
        let record = backup.makeRecord()
        #expect(record.wentWell == "Viel geschafft" && record.goalsProgress.isEmpty && !record.gratitudeTaken)
        #expect(record.value.calendarPlanned)
    }

    @Test func theTestData_holdsARecordOfEveryModelInTheBackup() throws {
        var counts: [String: Int] = [:]
        func count(_ entities: BackupEntities) {
            // A single portable experiment covers both tables.
            if let experiments = entities.experiments, !experiments.isEmpty {
                counts[ExperimentBackup.modelName] = experiments.count
                let days = experiments.reduce(0) { $0 + $1.days.count }
                if days > 0 { counts[ExperimentBackup.dayModelName] = days }
            }
            for child in Mirror(reflecting: entities).children {
                if let list = child.value as? [any BackupEntity], let first = list.first { counts[type(of: first).modelName, default: 0] += list.count }
            }
        }
        count(try entities(of: source.mainContext, settings: sourceSettings, attachments: sourceFiles))
        // The finance models only appear in an encrypted file and stay out of this data (a plain backup holds none, and the comparison
        // sheet shows a row for them): a second container holds a record of each, collected the way an encrypted file does.
        let finance = try ModelContainerFactory.make(inMemory: true)
        let financeSettings = try AppSettings.current(in: finance.mainContext)
        FinanceBackupTests.populateFinance(finance.mainContext, settings: financeSettings, now: clock.now)
        try ExperimentSamples.insert(in: finance)
        finance.mainContext.insert(SleepNightRecord(Night(start: clock.now, end: clock.now.addingTimeInterval(60), snores: 0)))
        finance.mainContext.insert(try DecisionRecord(card: DecisionTransferTests.card()))
        let recall = RecallStore(context: finance.mainContext)
        let deck = try recall.createDeck(name: "Example")
        try recall.createCard(deckID: deck, front: "Question", back: "Answer")
        try PlaybookStore(container: finance).save(samplePlaybook())
        finance.mainContext.insert(CounterRow(.counter, label: "Example").makeRecord())
        finance.mainContext.insert(try StudyGoalBackup(StudyGoalBackupTests.sample()).makeRecord())
        let service = BackupService(context: finance.mainContext, settings: financeSettings, keyStore: .inMemory())
        try service.enableEncryption(with: cheapMaterial())
        let secured = try service.inspectFile(service.makeBackupFile().data).entities
        count(secured)
        counts[CounterRow.modelName] = secured.counters?.count
        let decisions = try #require(secured.decisions)
        if !decisions.records.isEmpty { counts[DecisionBackup.modelName] = decisions.records.count }
        let archive = try #require(secured.recall)
        if !archive.decks.isEmpty { counts[RecallDeckBackup.modelName] = archive.decks.count }
        if !archive.cards.isEmpty { counts[RecallCardBackup.modelName] = archive.cards.count }
        let missing = BackupEntities.modelNames.subtracting(counts.keys).subtracting(["AppSettings"])
        #expect(missing.isEmpty, "no test record for: \(missing.sorted())")
    }

    @Test func goalPlanBackup_roundTripsEveryField() throws {
        let plan = try #require(try source.mainContext.fetch(FetchDescriptor<GoalPlanRecord>()).first)
        let decoded = try JSONDecoder().decode(GoalPlanBackup.self, from: JSONEncoder().encode(GoalPlanBackup(plan)))
        #expect(decoded.makeRecord().value == plan.value)
        #expect(plan.value.fiberGrams == 30 && plan.value.targetWeightKg == 72.5 && plan.value.origin == .assistant)
    }

    @Test func backup_roundTripsTheEnergyFlagOfAWorkoutAndTheForeignSwitch() throws {
        let workout = try #require(try source.mainContext.fetch(FetchDescriptor<WorkoutRecord>()).first)
        let decoded = try JSONDecoder().decode(WorkoutBackup.self, from: JSONEncoder().encode(WorkoutBackup(workout)))
        #expect(decoded.makeRecord().energyInHealth == false && decoded.makeRecord().healthSynced)
        // A file from before the flag decodes to "unknown", so the current permission decides.
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkoutBackup(workout))) as? [String: Any])
        object["energyInHealth"] = nil
        let older = try JSONDecoder().decode(WorkoutBackup.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(older.makeRecord().energyInHealth == nil)
        let settings = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONEncoder().encode(AppSettingsBackup(sourceSettings)))
        let target = try makeTarget()
        settings.apply(to: target.settings)
        #expect(target.settings.countsForeignNutrition && target.settings.saturatedFatEnabled && target.settings.saltEnabled)
        #expect(target.settings.bodyFatEnabled && !target.settings.morningWeightEnabled)
    }

    @Test func settingsBackup_withoutWeightSwitches_keepsTheDeviceValues() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["bodyFatEnabled", "morningWeightEnabled"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try makeTarget()
        older.apply(to: target.settings)
        #expect(!target.settings.bodyFatEnabled && target.settings.morningWeightEnabled)
    }

    @Test func settingsBackup_roundTripsTheAdviceSwitches() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        #expect(target.settings.adviceEnabled && target.settings.adviceShowsInMorning && target.settings.adviceShowsInPlan)
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(!target.settings.adviceEnabled && !target.settings.adviceShowsInMorning && !target.settings.adviceShowsInPlan)
    }

    @Test func settingsBackup_withoutAdviceSwitches_leavesTheAdviceOn() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["adviceEnabled", "adviceShowsInMorning", "adviceShowsInPlan"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try makeTarget()
        older.apply(to: target.settings)
        #expect(target.settings.adviceEnabled && target.settings.adviceShowsInMorning && target.settings.adviceShowsInPlan)
    }

    @Test func settingsBackup_leavesTheAdviceDayKeysOnTheDevice() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["adviceRowDismissedDayKey"] == nil && object["adviceSeenDayKey"] == nil)
    }

    @Test func settingsBackup_withoutGoalPlanFields_keepsTheDeviceValues() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["goalPlansMigrated", "activityCreditPercent", "countsForeignNutrition", "saturatedFatEnabled", "saltEnabled"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try makeTarget()
        older.apply(to: target.settings)
        #expect(target.settings.activityCreditPercent == 50 && !target.settings.goalPlansMigrated && !target.settings.countsForeignNutrition
                && !target.settings.saturatedFatEnabled && !target.settings.saltEnabled)
    }

    @Test func settingsBackup_carriesTheOnlineSearchConsentAndAddress() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let restored = try JSONDecoder().decode(AppSettingsBackup.self, from: data)
        let target = try makeTarget()
        restored.apply(to: target.settings)
        #expect(target.settings.foodLookupConsent && target.settings.foodLookupContact == "backup@example.org")
        #expect(target.settings.isFoodLookupEnabled)
    }

    @Test func settingsBackup_withoutOnlineSearchFields_keepsTheDeviceValues() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["foodLookupConsent", "foodLookupContact"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try makeTarget()
        target.settings.foodLookupConsent = true
        target.settings.foodLookupContact = "device@example.org"
        older.apply(to: target.settings)
        #expect(target.settings.foodLookupConsent && target.settings.foodLookupContact == "device@example.org")
        let fresh = try makeTarget()
        older.apply(to: fresh.settings)
        #expect(!fresh.settings.foodLookupConsent && fresh.settings.foodLookupContact == nil, "an old file switches nothing on")
    }

    @Test func restore_oldFileWithoutGoalPlans_rebuildsTheFirstPlanFromTheRestoredGoals() throws {
        // A file from before the goal plans has no list; its single goals become the plan instead of the plans of the device.
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["goalPlans"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        target.container.mainContext.insert(GoalPlanRecord(GoalPlan(validFrom: PlanDay(year: 2026, month: 1, day: 1), kcal: 1500,
                                                                    waterMilliliters: 1000, stepsPerDay: 1, workoutMinutesPerWeek: 1)))
        let inspection = try target.service.inspect(JSONSerialization.data(withJSONObject: object))
        try target.service.restore(inspection)
        let plans = try target.container.mainContext.fetch(FetchDescriptor<GoalPlanRecord>())
        #expect(plans.count == 1)
        #expect(plans.first?.kcal == 2100, "the plan is built from the restored goalKilocalories")
        #expect(target.settings.goalPlansMigrated)
    }

    @Test func restore_oldFileWithoutDayHealth_keepsTheStoredValuesOfTheDevice() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["dayHealth"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        let day = PlanDay(year: 2026, month: 11, day: 1)
        target.container.mainContext.insert(DayHealthRecord(DayHealth(day: day, activeKcal: 300, creditPercent: 50), updatedAt: clock.now))
        try target.service.restore(try target.service.inspect(JSONSerialization.data(withJSONObject: object)))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<DayHealthRecord>())
        #expect(stored.map(\.dayKey) == ["2026-11-01"])
    }

    @Test func restore_withDayHealth_replacesTheStoredValues() throws {
        let target = try makeTarget()
        target.container.mainContext.insert(DayHealthRecord(DayHealth(day: PlanDay(year: 2026, month: 11, day: 1), activeKcal: 300,
                                                                      creditPercent: 50), updatedAt: clock.now))
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<DayHealthRecord>())
        #expect(stored.map(\.dayKey) == ["2026-11-18"])
        #expect(stored.first?.value.foreign.sources == ["Yazio"])
    }

    @Test func backup_roundTripsTheBodyWeights() throws {
        let weight = try #require(try source.mainContext.fetch(FetchDescriptor<WeightRecord>()).first)
        let decoded = try JSONDecoder().decode(WeightBackup.self, from: JSONEncoder().encode(WeightBackup(weight)))
        let restored = decoded.makeRecord()
        #expect(restored.value == weight.value)
        #expect(restored.healthVersion == 3 && restored.healthSynced)
        #expect(restored.bodyFatPercent == 22.5)
    }

    @Test func restore_oldFileWithoutWeights_keepsTheWeightsOfTheDevice() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["weights"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        target.container.mainContext.insert(WeightRecord(WeightValue(id: UUID(), date: clock.now, kilograms: 77.7)))
        try target.service.restore(try target.service.inspect(JSONSerialization.data(withJSONObject: object)))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<WeightRecord>())
        #expect(stored.map(\.kilograms) == [77.7])
    }

    @Test func restore_withWeights_replacesTheWeightsOfTheDevice() throws {
        let target = try makeTarget()
        target.container.mainContext.insert(WeightRecord(WeightValue(id: UUID(), date: clock.now, kilograms: 77.7)))
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<WeightRecord>())
        #expect(stored.map(\.kilograms) == [81.4])
    }

    @Test func restore_oldFileWithoutFoods_keepsTheFoodsOfTheDevice() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["foods"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        target.container.mainContext.insert(FoodRecord(FoodValue(name: "Nur auf dem Ziel", reference: .per100g, kcal: 100)))
        try target.service.restore(try target.service.inspect(JSONSerialization.data(withJSONObject: object)))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<FoodRecord>())
        #expect(stored.map(\.name) == ["Nur auf dem Ziel"])
    }

    @Test func restore_withFoods_replacesTheFoodsAndKeepsEveryValue() throws {
        let target = try makeTarget()
        target.container.mainContext.insert(FoodRecord(FoodValue(name: "Nur auf dem Ziel", reference: .per100g, kcal: 100)))
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<FoodRecord>())
        #expect(stored.count == 1)
        let food = try #require(stored.first?.value)
        #expect(food.name == "Skyr natur" && food.reference == .perPiece(grams: 150) && food.kcal == 93)
        #expect(food.protein == 16.5 && food.carbs == nil && food.fat == 0.3, "an unknown value stays unknown")
        #expect(food.nutrients == NutrientValues(fiber: nil, sugar: 6, saturatedFat: 0.2, salt: 0.15))
        #expect(food.origin == .openFoodFacts && food.barcode == "4000000000000")
        #expect(food.sourceNote == "Open Food Facts, abgerufen am 18.11.2026")
    }

    @Test func restore_oldFileWithoutTheActivityLog_keepsTheLogOfTheDevice() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["taskActivities"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        target.container.mainContext.insert(TaskActivityRecord(TaskActivityEntry(
            kind: .completed, taskKey: "local:1", title: "Nur auf dem Ziel", projectKeys: ["local:local"], occurredAt: clock.now)))
        try target.service.restore(try target.service.inspect(JSONSerialization.data(withJSONObject: object)))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<TaskActivityRecord>())
        #expect(stored.map(\.title) == ["Nur auf dem Ziel"])
    }

    @Test func restore_withTheActivityLog_replacesTheLogAndKeepsEveryValue() throws {
        let target = try makeTarget()
        target.container.mainContext.insert(TaskActivityRecord(TaskActivityEntry(
            kind: .completed, taskKey: "local:1", title: "Nur auf dem Ziel", projectKeys: ["local:local"], occurredAt: clock.now)))
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<TaskActivityRecord>())
        #expect(stored.count == 1)
        let entry = try #require(stored.first?.entry)
        #expect(entry.kind == .statusChanged && entry.from == "Ready" && entry.to == "In progress")
        #expect(entry.projectKeys == ["gitHubProject:PVT_1"] && entry.taskKey == "github:I_1")
    }

    @Test func restore_oldFileWithoutTheTaskLoads_keepsTheRatingsOfTheDevice() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["taskLoads"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        target.container.mainContext.insert(TaskLoadRecord(taskKey: "local:9", level: .medium, source: .manual, updatedAt: clock.now))
        try target.service.restore(try target.service.inspect(JSONSerialization.data(withJSONObject: object)))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<TaskLoadRecord>())
        #expect(stored.map(\.taskKey) == ["local:9"], "a file without the ratings must not wipe the ratings of the device")
    }

    @Test func inspect_oldFileWithoutTheTaskLoads_decodesWithNoList() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["taskLoads"] = nil
        object["entities"] = entities
        let inspection = try backup.inspect(JSONSerialization.data(withJSONObject: object))
        #expect(inspection.entities.taskLoads == nil)
    }

    @Test func restore_withTheTaskLoads_replacesTheRatingsAndKeepsEveryValue() throws {
        let target = try makeTarget()
        target.container.mainContext.insert(TaskLoadRecord(taskKey: "local:9", level: .medium, source: .manual, updatedAt: clock.now))
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let store = TaskLoadStore(context: target.container.mainContext)
        let all = store.all()
        #expect(all.count == 2)
        let manual = try #require(all[TaskID(source: .github, rawValue: "I_1")])
        #expect(manual.level == .high && manual.source == .manual && manual.updatedAt == clock.now)
        let estimate = try #require(all[TaskID(source: .local, rawValue: "2")])
        #expect(estimate.level == .low && estimate.source == .ai)
    }

    // MARK: Round trip

    @Test func roundTrip_everyModelSurvivesExportAndImport() throws {
        let data = try backup.makeBackupData()
        let target = try makeTarget()
        let inspection = try target.service.inspect(data)
        try target.service.restore(inspection)
        let before = try canonical(entities(of: source.mainContext, settings: sourceSettings, attachments: sourceFiles))
        let after = try canonical(entities(of: target.container.mainContext, settings: target.settings, attachments: target.files))
        for key in before.keys.sorted() { #expect(before[key] == after[key], "\(key) differs after the round trip") }
        #expect(before.values.contains { !$0.isEmpty })
    }

    @Test func roundTrip_survivesAFileOnDiskAndASecondRestore() throws {
        let data = try backup.makeBackupData()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let target = try makeTarget()
        let reloaded = try Data(contentsOf: url)
        try target.service.restore(try target.service.inspect(reloaded))
        // Restoring the same file again replaces, it does not duplicate.
        try target.service.restore(try target.service.inspect(reloaded))
        let counts = try entities(of: target.container.mainContext, settings: target.settings, attachments: target.files)
        #expect(counts.localTasks.count == 1 && counts.notes.count == 7 && counts.habits.count == 1 && counts.noteFolders.count == 6)
    }

    @Test func settings_areAppliedInPlace_withoutDeviceBoundValues() throws {
        let target = try makeTarget()
        target.settings.aiModelsData = Data("[local models]".utf8)
        target.settings.backupFolderBookmark = Data("local bookmark".utf8)
        target.settings.autoBackupEnabled = false
        let record = target.settings
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        #expect(target.settings === record, "the settings record must stay the same instance")
        #expect(record.goalKilocalories == 2100 && record.bedtimeMinutes == 1320 && record.selectedCalendarIDs == ["cal-1", "cal-2"])
        #expect(record.shoppingListID == "list-7" && record.noteSortOrderRaw == "title")
        // The cache and everything tied to this device stay as they were.
        #expect(record.aiModelsData == Data("[local models]".utf8))
        #expect(record.backupFolderBookmark == Data("local bookmark".utf8) && record.autoBackupEnabled == false)
    }

    @Test func restore_replacesWhatIsInTheFile_andKeepsWhatIsNot() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        context.insert(LocalTask(title: "Nur auf dem Ziel", createdAt: clock.now))
        context.insert(CachedGitHubIssue(issueID: "i-1", payload: Data(), fetchedAt: clock.now))
        try context.save()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let titles = try context.fetch(FetchDescriptor<LocalTask>()).map(\.title)
        #expect(titles == ["Quellen sichten"])
        // Models that are not in the backup are not touched.
        #expect(try context.fetchCount(FetchDescriptor<CachedGitHubIssue>()) == 1)
    }

    // MARK: Safety rules

    @Test func theFile_holdsNoSecrets() throws {
        let text = String(decoding: try backup.makeBackupData(), as: UTF8.self)
        for forbidden in ["github.credentials", "chatgpt.tokens", "chatgpt.client-id", "chatgpt.host-id", "accessToken", "access_token",
                          "refreshToken", "refresh_token", "idToken", "Bearer ", "apiKey", "client_secret"] {
            #expect(!text.contains(forbidden), "the backup mentions \(forbidden)")
        }
        // The Keychain accounts are the only places for secrets; none of their names is in the code that writes the file.
        #expect(KeychainChatGPTCredentialStore.tokensAccount == "chatgpt.tokens" && KeychainCredentialStore.account == "github.credentials")
        #expect(text.contains("\"format\" : \"tagwerk-backup\"") && text.contains("\"schemaVersion\" : 2"))
    }

    @Test func aHigherVersion_isRefused_andNothingChanges() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: try backup.makeBackupData()) as? [String: Any])
        object["schemaVersion"] = BackupRules.schemaVersion + 1
        let data = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        #expect(throws: BackupService.BackupError.newerVersion(BackupRules.schemaVersion + 1)) { try target.service.inspect(data) }
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }

    @Test func otherFiles_areRefused() throws {
        let target = try makeTarget()
        #expect(throws: BackupService.BackupError.notABackup) { try target.service.inspect(Data("not json".utf8)) }
        #expect(throws: BackupService.BackupError.notABackup) { try target.service.inspect(Data("{\"format\":\"other\",\"schemaVersion\":1}".utf8)) }
        let broken = Data("{\"format\":\"tagwerk-backup\",\"schemaVersion\":1,\"appVersion\":\"1\",\"createdAt\":\"x\",\"includesPrivateNotes\":true,\"entities\":{\"localTasks\":5}}".utf8)
        #expect(throws: BackupService.BackupError.damaged) { try target.service.inspect(broken) }
    }

    @Test func backup_roundTripsReminderDefaultsAndOverrides() throws {
        let data = try backup.makeBackupData()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(data))
        #expect(target.settings.reminderDefaultsData == ReminderDefaults.legacy(leadTimeMinutes: 90).encoded())
        let records = try target.container.mainContext.fetch(FetchDescriptor<ReminderOverrideRecord>())
        let override = try #require(records.first?.override)
        #expect(records.count == 1)
        #expect(override.itemKey == "deadline:evt-4")
        #expect(override.scope == .seriesFrom(PlanDay(year: 2026, month: 11, day: 18)))
        #expect(override.offsets == [.before(amount: 2, unit: .days)])
    }

    /// A backup from before every task source got its own default list holds one list "task"; it applies to all three.
    @Test func backupWithFormerTaskDefaults_restoresToEveryTaskKind() throws {
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var settings = try #require(entities["settings"] as? [String: Any])
        var former = ReminderDefaults()
        former.set([.before(amount: 3, unit: .hours)], for: .localTask, isAllDay: false)
        let formerJSON = String(decoding: former.encoded(), as: UTF8.self).replacingOccurrences(of: "\"localTask\"", with: "\"task\"")
        #expect(formerJSON.contains("\"task\""))
        settings["reminderDefaultsData"] = Data(formerJSON.utf8).base64EncodedString()
        entities["settings"] = settings
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(old))
        for kind in [ReminderKind.localTask, .githubIssue, .appleReminder] {
            #expect(target.settings.reminderDefaults.offsets(for: kind, isAllDay: false) == [.before(amount: 3, unit: .hours)])
        }
    }

    @Test func backup_keepsEventLists() throws {
        let context = source.mainContext
        let day = PlanDay(year: 2026, month: 11, day: 20)
        context.insert(ReminderOverrideRecord(ReminderOverride(itemKey: "event:evt-9", scope: .seriesFrom(day), storage: .tagwerk,
                                                               offsets: [.before(amount: 1, unit: .days), .before(amount: 15, unit: .minutes)]),
                                              updatedAt: clock.now))
        context.insert(ReminderOverrideRecord(ReminderOverride(itemKey: "event:evt-9", scope: .occurrence("evt-9|1800000000"), storage: .tagwerk,
                                                               offsets: []), updatedAt: clock.now))
        try context.save()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let restored = try target.container.mainContext.fetch(FetchDescriptor<ReminderOverrideRecord>()).compactMap(\.override)
            .filter { $0.itemKey == "event:evt-9" }
        #expect(restored.count == 2)
        let series = try #require(restored.first { $0.scope == .seriesFrom(day) })
        #expect(series.storage == .tagwerk)
        #expect(Set(series.offsets) == [.before(amount: 15, unit: .minutes), .before(amount: 1, unit: .days)])
        let single = try #require(restored.first { $0.scope == .occurrence("evt-9|1800000000") })
        #expect(single.offsets.isEmpty)
    }

    @Test func backup_keepsTheAnchorOfAnAppleReminderList_andReadsAFileWithoutOne() throws {
        let context = source.mainContext
        let anchor = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        let record = ReminderOverrideRecord(ReminderOverride(itemKey: "task:reminders:r1", scope: .always, storage: .eventKit,
                                                             offsets: [.at(daysBefore: 1, hour: 18, minute: 0)]), updatedAt: clock.now)
        record.anchorDue = anchor
        context.insert(record)
        try context.save()
        let data = try backup.makeBackupData()

        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(data))
        let restored = try target.container.mainContext.fetch(FetchDescriptor<ReminderOverrideRecord>()).first { $0.itemKey == "task:reminders:r1" }
        #expect(restored?.anchorDue == anchor)

        // A file from before the anchor existed has no such key: the list comes back without one.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var lists = try #require(entities["reminderOverrides"] as? [[String: Any]])
        for index in lists.indices { lists[index]["anchorDueData"] = nil }
        entities["reminderOverrides"] = lists
        object["entities"] = entities
        let older = try makeTarget()
        try older.service.restore(try older.service.inspect(JSONSerialization.data(withJSONObject: object)))
        let readBack = try older.container.mainContext.fetch(FetchDescriptor<ReminderOverrideRecord>()).first { $0.itemKey == "task:reminders:r1" }
        #expect(readBack != nil && readBack?.anchorDue == nil)
    }

    @Test func restore_backupWithoutEventLists_plansNoEventNotifications() throws {
        // The fixture holds a deadline list but no event list, like every backup written before event lists existed.
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let restored = ReminderOverrideStore(context: target.container.mainContext).overrides()
        #expect(!restored.keys.contains { $0.hasPrefix("event:") })
        let start = clock.now.addingTimeInterval(86_400)
        let event = CalendarEvent(id: "evt-9", externalID: nil, calendarID: "cal", title: "Termin", start: start,
                                  end: start.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
        let rules = NotificationRules(leadTimeMinutes: 120, includesDeadlineCalendars: false, minimumDelay: 0,
                                      defaults: target.settings.reminderDefaults, overrides: restored)
        let plan = notificationPlanResult(tasks: [], deadlineEvents: [], eventReminders: [event], rules: rules, now: clock.now,
                                          calendar: .tagwerk)
        #expect(plan.notifications.isEmpty)
    }

    @Test func oldBackupWithoutReminderFields_restores() throws {
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities.removeValue(forKey: "reminderOverrides")
        var settings = try #require(entities["settings"] as? [String: Any])
        settings.removeValue(forKey: "reminderDefaultsData")
        entities["settings"] = settings
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        target.settings.reminderDefaultsData = ReminderDefaults.legacy(leadTimeMinutes: 30).encoded()
        try target.service.restore(try target.service.inspect(old))
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<ReminderOverrideRecord>()) == 0)
        // The file knows nothing of reminder defaults, so they fall back to the ones derived from the lead time.
        #expect(target.settings.reminderDefaultsData == nil)
        #expect(target.settings.reminderDefaults == .legacy(leadTimeMinutes: target.settings.leadTimeMinutes))
    }

    // MARK: Manual travel time (F2)

    @Test func backup_roundTripsManualTravelTimes() throws {
        let context = source.mainContext
        context.insert(EventTravelOverride(TravelOverride(eventKey: "evt-8|1800000000", seriesFrom: nil, mode: .none)))
        context.insert(EventTravelOverride(TravelOverride(eventKey: "evt-9", seriesFrom: nil, mode: .automatic)))
        try context.save()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let restored = try target.container.mainContext.fetch(FetchDescriptor<EventTravelOverride>()).map(\.asOverride)
        #expect(Set(restored.map(\.mode)) == [.fixed(minutes: 35), .none, .automatic])
        #expect(restored.contains { $0.eventKey == "evt-2" && $0.seriesFrom != nil && $0.mode == .fixed(minutes: 35) })
        #expect(restored.contains { $0.eventKey == "evt-8|1800000000" && $0.seriesFrom == nil && $0.mode == .none })
    }

    @Test func travelOverride_withoutNewFields_restoresAsBefore() throws {
        // A file written before transport and start per event existed has neither key in its entries.
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var entries = try #require(entities["eventTravelOverrides"] as? [[String: Any]])
        #expect(!entries.isEmpty)
        for index in entries.indices {
            entries[index].removeValue(forKey: "transportRaw")
            entries[index].removeValue(forKey: "startRaw")
        }
        entities["eventTravelOverrides"] = entries
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(old))
        let restored = try target.container.mainContext.fetch(FetchDescriptor<EventTravelOverride>()).map(\.asOverride)
        #expect(restored == [TravelOverride(eventKey: "evt-2", seriesFrom: clock.now, mode: .fixed(minutes: 35))])
    }

    @Test func session_roundTripsReferenceFields() throws {
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let session = try #require(try target.container.mainContext.fetch(FetchDescriptor<BibleStudySessionRecord>()).first)
        #expect(session.passage == "3,21-31" && session.completedAt != nil)
        #expect(session.startChapter == 3 && session.startVerse == 21 && session.endChapter == 4 && session.endVerse == 9)
    }

    // MARK: Reading plans

    @Test func readingPlans_roundTripWithPrivateContent() throws {
        let original = try #require(try source.mainContext.fetch(FetchDescriptor<BibleReadingPlanRecord>()).first)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let restored = try #require(try target.container.mainContext.fetch(FetchDescriptor<BibleReadingPlanRecord>()).first)
        #expect(restored.id == original.id && restored.book == "45" && restored.unitRaw == "verses" && restored.amount == 15)
        #expect(restored.weekdayMask == original.weekdayMask && restored.sectionsData == original.sectionsData && restored.sectionsData != nil)
        #expect(restored.startDayKey == "2026-11-16" && restored.anchorDayKey == "2026-11-18" && restored.anchorSection == original.anchorSection)
        #expect(restored.readChapter == original.readChapter && restored.readVerse == original.readVerse && restored.readChapter > 0)
        #expect(restored.createdAt == original.createdAt && restored.closedAt == original.closedAt && restored.closedAt != nil)
        #expect(restored.plan == original.plan && restored.plan != nil)
    }

    @Test func readingPlans_areLeftOutWithoutPrivateContent() throws {
        let data = try backup.makeBackupData(includePrivate: false)
        let inspection = try makeTarget().service.inspect(data)
        #expect(inspection.entities.bibleReadingPlans.isEmpty)
    }

    @Test func restore_withoutPrivateContent_keepsReadingPlansOfThisDevice() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        let local = BibleReadingPlanRecord(book: "43", unit: .chapters, amount: 1, startDayKey: "2026-12-01", createdAt: clock.now)
        context.insert(local)
        try context.save()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData(includePrivate: false)))
        let plans = try context.fetch(FetchDescriptor<BibleReadingPlanRecord>())
        #expect(plans.map(\.id) == [local.id])
    }

    @Test func restore_withPrivateContent_replacesReadingPlansOfThisDevice() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        let local = BibleReadingPlanRecord(book: "43", unit: .chapters, amount: 1, startDayKey: "2026-12-01", createdAt: clock.now)
        context.insert(local)
        try context.save()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let plans = try context.fetch(FetchDescriptor<BibleReadingPlanRecord>())
        #expect(plans.count == 1 && plans.first?.book == "45" && plans.first?.id != local.id)
    }

    @Test func restore_fileFromBeforeReadingPlans_reads() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        #expect(entities["bibleReadingPlans"] != nil)
        entities["bibleReadingPlans"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        let inspection = try target.service.inspect(try JSONSerialization.data(withJSONObject: object))
        #expect(inspection.entities.bibleReadingPlans.isEmpty)
        try target.service.restore(inspection)
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<BibleReadingPlanRecord>()) == 0)
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<BibleStudySessionRecord>()) == 1)
    }

    // MARK: Friends

    @Test func friends_roundTrip() throws {
        let original = try #require(try source.mainContext.fetch(FetchDescriptor<FriendRecord>()).first)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let restored = try #require(try target.container.mainContext.fetch(FetchDescriptor<FriendRecord>()).first)
        #expect(restored.id == original.id && restored.givenName == "Jonas" && restored.familyName == "Weber")
        #expect(restored.contactIdentifier == "contact-jonas" && restored.thumbnail == Data([0xFF, 0xD8, 0x01, 0x02, 0xFF, 0xD9]))
        #expect(restored.birthdayMonth == 3 && restored.birthdayDay == 4 && restored.circleRaw == "close" && restored.customIntervalDays == 10)
        #expect(restored.snoozedUntilKey == "2026-11-25" && restored.isPaused && restored.note == "Mag Bouldern")
        #expect(restored.taskKey == "local:5F3A" && restored.createdAt == original.createdAt)
    }

    @Test func friendContacts_roundTrip() throws {
        let original = try #require(try source.mainContext.fetch(FetchDescriptor<FriendContactRecord>()).first)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let restored = try #require(try target.container.mainContext.fetch(FetchDescriptor<FriendContactRecord>()).first)
        #expect(restored.id == original.id && restored.friendID == original.friendID && restored.dayKey == "2026-11-10")
        #expect(restored.kindRaw == "called" && restored.note == "Geburtstag" && restored.sourceRaw == "evening")
        #expect(restored.eventKey == "evt-9" && restored.createdAt == original.createdAt)
    }

    @Test func friends_areInTheDefaultBackup() throws {
        // The switch for journal and Bible Study does not touch the friends.
        let inspection = try makeTarget().service.inspect(try backup.makeBackupData(includePrivate: false))
        #expect(inspection.entities.friends.count == 1 && inspection.entities.friendContacts.count == 1)
    }

    @Test func declinedFriendSuggestions_areNotInTheBackup() throws {
        let data = try backup.makeBackupData()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entities = try #require(object["entities"] as? [String: Any])
        #expect(entities["friendSuggestionDismissals"] == nil)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(data))
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<FriendSuggestionDismissal>()) == 0)
    }

    @Test func friendSettings_roundTrip() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        #expect(target.settings.friendRhythm == FriendRhythm() && target.settings.friendMorningSuggestionEnabled)
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(target.settings.friendCloseDays == 10 && target.settings.friendFriendsDays == 30 && target.settings.friendAcquaintancesDays == 90)
        #expect(!target.settings.friendMorningSuggestionEnabled && !target.settings.friendEveningQuestionEnabled
                && !target.settings.friendCalendarSuggestionsEnabled)
    }

    @Test func friendSettings_withoutTheFields_keepTheDeviceValues() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["friendCloseDays", "friendFriendsDays", "friendAcquaintancesDays", "friendMorningSuggestionEnabled",
                    "friendEveningQuestionEnabled", "friendCalendarSuggestionsEnabled"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try makeTarget()
        target.settings.friendCloseDays = 21
        older.apply(to: target.settings)
        #expect(target.settings.friendCloseDays == 21 && target.settings.friendMorningSuggestionEnabled)
    }

    // MARK: Waiting marks

    @Test func waitingMarks_roundTrip() throws {
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let marks = try target.container.mainContext.fetch(FetchDescriptor<WaitingMark>()).sorted { $0.taskKey < $1.taskKey }
        #expect(marks.map(\.taskKey) == ["github:I_77", "local:5F3A"])
        let detached = try #require(marks.first)
        #expect(detached.personName == "Mira" && detached.note == "Entwurf des Logos" && detached.friendID != nil)
        #expect(detached.followUp == PlanDay(year: 2026, month: 11, day: 23))
        #expect(detached.createdAt == clock.now && detached.updatedAt == clock.now.addingTimeInterval(60))
        #expect(detached.title == "Logo abstimmen" && detached.containerName == "beispiel/app")
        #expect(detached.urlString == "https://github.com/beispiel/app/issues/77")
        #expect(detached.detachedSince == clock.now.addingTimeInterval(120))
        #expect(detached.detachedReasonRaw == "handedOver" && detached.detachedDetail == "@mira")
        // The three day fields stay empty when the mark has no follow-up day.
        let plain = try #require(marks.last)
        #expect(plain.followUp == nil && plain.followUpYear == nil && plain.followUpMonth == nil && plain.followUpDay == nil)
        #expect(plain.personName.isEmpty && plain.friendID == nil && plain.detachedSince == nil && plain.detachedReasonRaw == nil)
    }

    @Test func waitingSettings_roundTrip() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let target = try makeTarget()
        #expect(!target.settings.waitingSectionExpanded && target.settings.waitingFollowUpNotifications)
        #expect(target.settings.waitingDefaultFollowUpDays == 3)
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: target.settings)
        #expect(target.settings.waitingSectionExpanded && !target.settings.waitingFollowUpNotifications)
        #expect(target.settings.waitingDefaultFollowUpDays == 7)
    }

    @Test func waitingSettings_withoutTheFields_keepTheDeviceValues() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["waitingSectionExpanded", "waitingFollowUpNotifications", "waitingDefaultFollowUpDays"] { object[key] = nil }
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try makeTarget()
        target.settings.waitingDefaultFollowUpDays = 14
        older.apply(to: target.settings)
        #expect(target.settings.waitingDefaultFollowUpDays == 14 && target.settings.waitingFollowUpNotifications)
    }

    @Test func waitingSettings_defaultDaysAreClampedOnRestore() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["waitingDefaultFollowUpDays"] = 400
        let loud = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try makeTarget()
        loud.apply(to: target.settings)
        #expect(target.settings.waitingDefaultFollowUpDays == 30)
    }

    @Test func restore_fileWithoutWaitingList_keepsMarksOfTheDevice() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        #expect(entities["waitingMarks"] != nil)
        entities["waitingMarks"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        let own = WaitingMark(taskKey: "local:ONLY-HERE", createdAt: clock.now)
        own.personName = "Nur auf dem Ziel"
        target.container.mainContext.insert(own)
        try target.service.restore(try target.service.inspect(JSONSerialization.data(withJSONObject: object)))
        let stored = try target.container.mainContext.fetch(FetchDescriptor<WaitingMark>())
        #expect(stored.map(\.taskKey) == ["local:ONLY-HERE"] && stored.first?.personName == "Nur auf dem Ziel")
    }

    @Test func restore_fileWithEmptyList_clearsMarks() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["waitingMarks"] = [Any]()
        object["entities"] = entities
        let target = try makeTarget()
        target.container.mainContext.insert(WaitingMark(taskKey: "local:ONLY-HERE", createdAt: clock.now))
        try target.service.restore(try target.service.inspect(JSONSerialization.data(withJSONObject: object)))
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<WaitingMark>()) == 0)
    }

    @Test func restore_replacesTheMarksOfThisDevice() throws {
        let target = try makeTarget()
        target.container.mainContext.insert(WaitingMark(taskKey: "local:ONLY-HERE", createdAt: clock.now))
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let keys = try target.container.mainContext.fetch(FetchDescriptor<WaitingMark>()).map(\.taskKey).sorted()
        #expect(keys == ["github:I_77", "local:5F3A"])
    }

    @Test func waitingMarks_areInTheDefaultBackup() throws {
        // The switch for journal and Bible Study does not touch the marks.
        let inspection = try makeTarget().service.inspect(try backup.makeBackupData(includePrivate: false))
        #expect(inspection.entities.waitingMarks?.count == 2)
    }

    @Test func friendSettings_leaveTheSuggestionDayOnTheDevice() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(sourceSettings))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["friendSuggestionDoneDayKey"] == nil)
        #expect(sourceSettings.friendSuggestionDoneDayKey == "2026-11-18")
    }

    @Test func restore_replacesTheFriendsOfThisDevice() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        let local = FriendRecord(givenName: "Lokal", familyName: "", circle: .friends, createdAt: clock.now)
        context.insert(local)
        context.insert(FriendContactRecord(friendID: local.id, dayKey: "2026-11-01", kind: .met, note: "", source: .manual, eventKey: nil,
                                           createdAt: clock.now))
        try context.save()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let friends = try context.fetch(FetchDescriptor<FriendRecord>())
        #expect(friends.map(\.givenName) == ["Jonas"])
        #expect(try context.fetch(FetchDescriptor<FriendContactRecord>()).map(\.friendID) == friends.map(\.id))
    }

    @Test func restore_fileFromBeforeFriends_readsAndClearsFriends() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: backup.makeBackupData()) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        #expect(entities["friends"] != nil && entities["friendContacts"] != nil)
        entities["friends"] = nil
        entities["friendContacts"] = nil
        object["entities"] = entities
        let target = try makeTarget()
        let context = target.container.mainContext
        context.insert(FriendRecord(givenName: "Lokal", familyName: "", circle: .friends, createdAt: clock.now))
        try context.save()
        let inspection = try target.service.inspect(try JSONSerialization.data(withJSONObject: object))
        #expect(inspection.entities.friends.isEmpty && inspection.entities.friendContacts.isEmpty)
        try target.service.restore(inspection)
        // Like every other part of the file, the friends of the device are replaced: by nothing.
        #expect(try context.fetchCount(FetchDescriptor<FriendRecord>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<FriendContactRecord>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<BibleReadingPlanRecord>()) == 1)
    }

    @Test func session_fromAnOlderBackup_restoresWithUnknownReference() throws {
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var sessions = try #require(entities["bibleStudySessions"] as? [[String: Any]])
        #expect(!sessions.isEmpty)
        sessions = sessions.map { item in
            var item = item
            for key in ["startChapter", "startVerse", "endChapter", "endVerse"] { item.removeValue(forKey: key) }
            return item
        }
        entities["bibleStudySessions"] = sessions
        object["entities"] = entities
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try JSONSerialization.data(withJSONObject: object)))
        let session = try #require(try target.container.mainContext.fetch(FetchDescriptor<BibleStudySessionRecord>()).first)
        #expect(session.passage == "3,21-31" && session.startChapter == 0 && session.endChapter == 0)
        #expect(session.resolvedPassage == BiblePassage(start: BibleReference(chapter: 3, verse: 21), end: BibleReference(chapter: 3, verse: 31)))
    }

    @Test func travelOverride_withTransportAndStart_roundTrips() throws {
        let context = source.mainContext
        context.insert(EventTravelOverride(TravelOverride(eventKey: "evt-10", seriesFrom: nil, mode: .automatic,
                                                          transport: .transit, start: .home)))
        try context.save()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let restored = try target.container.mainContext.fetch(FetchDescriptor<EventTravelOverride>()).map(\.asOverride)
        #expect(restored.contains(TravelOverride(eventKey: "evt-10", seriesFrom: nil, mode: .automatic, transport: .transit, start: .home)))
    }

    @Test func oldBackupWithoutManualTravelTimes_restores() throws {
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities.removeValue(forKey: "eventTravelOverrides")
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        target.container.mainContext.insert(EventTravelOverride(TravelOverride(eventKey: "left-over", seriesFrom: nil, mode: .none)))
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(old))
        // The file stands for the state it was written in, which had no manual travel times.
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<EventTravelOverride>()) == 0)
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<EventAvailabilityMark>()) == 1)
    }

    // MARK: Focus timer data

    @Test func backup_roundTripsFocusSessionsEffortSamplesAndSettings() throws {
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        let context = target.container.mainContext
        let session = try #require(try context.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(session.outcome == .completed && session.focusedSeconds == 1500 && session.taskKey == "local|1" && session.blockEventID == "evt-7")
        #expect(session.state.pauses.count == 1 && session.state.skips.count == 1 && session.endedAt == clock.now.addingTimeInterval(1800))
        #expect(session.activityID == nil, "the Live Activity belongs to this device and is not restored")
        #expect(session.piece != nil)
        let sample = try #require(try context.fetch(FetchDescriptor<EffortSampleRecord>()).first)
        #expect(sample.actualMinutes == 38 && sample.estimateMinutes == 45 && sample.methodRaw == EffortMethod.partialBlock.rawValue && sample.value.labels == ["Studium"])
        #expect(sample.trimmedEventID == "evt-7" && sample.trimmedNewEnd == clock.now.addingTimeInterval(2400))
        #expect(target.settings.focusWorkMinutes == 50 && target.settings.focusRounds == 3 && !target.settings.focusUsesPomodoro)
        #expect(!target.settings.effortHistoryInPlanning)
    }

    // MARK: Recipe language

    @Test func recipeLanguage_roundTripsThroughABackup() throws {
        let origin = try makeTarget()
        origin.settings.recipeLanguage = "en-US"
        try origin.container.mainContext.save()
        let target = try makeTarget()
        #expect(target.settings.recipeLanguage == "auto")
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(target.settings.recipeLanguage == "en-US")
    }

    // MARK: Content languages (L1)

    @Test func backup_roundTripsBothLanguageFields() throws {
        let origin = try makeTarget()
        origin.settings.voiceAnswerLanguage = "en-US"
        origin.settings.shoppingLanguage = "de-DE"
        origin.settings.dictationPlaceLanguagesData = ContentLanguages.encodePlaces(["notes": "en-US"])
        try origin.container.mainContext.save()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(target.settings.voiceAnswerLanguage == "en-US")
        #expect(target.settings.shoppingLanguage == "de-DE")
        #expect(target.settings.dictationPlaceLanguagesData == nil, "the place switches stay on the device")
    }

    @Test func restore_backupWithoutAnswerLanguage_migratesFromRestoredDictation() throws {
        let origin = try makeTarget()
        origin.settings.voiceRecognitionLanguage = "en-US"
        try origin.container.mainContext.save()
        let data = try origin.service.makeBackupData()
        let old = try removingSettingsKeys(["voiceAnswerLanguage", "shoppingLanguage"], from: data)
        let target = try makeTarget()
        target.settings.voiceAnswerLanguage = "de-DE"
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(old))
        #expect(target.settings.voiceRecognitionLanguage == "en-US")
        #expect(target.settings.voiceAnswerLanguage == "en-US", "the answer language is derived from the restored dictation language")
    }

    @Test func restore_backupWithoutAnswerLanguage_withAutoDictation_answersAsSpoken() throws {
        let origin = try makeTarget()
        let old = try removingSettingsKeys(["voiceAnswerLanguage", "shoppingLanguage"], from: try origin.service.makeBackupData())
        let target = try makeTarget()
        target.settings.voiceAnswerLanguage = "en-US"
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(old))
        #expect(target.settings.voiceAnswerLanguage == ContentLanguages.spoken)
    }

    @Test func restore_backupWithoutShoppingLanguage_keepsLikeRecipes() throws {
        let origin = try makeTarget()
        let old = try removingSettingsKeys(["voiceAnswerLanguage", "shoppingLanguage"], from: try origin.service.makeBackupData())
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(old))
        #expect(target.settings.shoppingLanguage == ContentLanguages.likeRecipes)
        // A value chosen on this device is kept, like the recipe language.
        target.settings.shoppingLanguage = "en-US"
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(old))
        #expect(target.settings.shoppingLanguage == "en-US")
    }

    /// A backup as an older app version wrote it: the settings object lacks `keys`.
    private func removingSettingsKeys(_ keys: [String], from data: Data) throws -> Data {
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var settings = try #require(entities["settings"] as? [String: Any])
        for key in keys { settings.removeValue(forKey: key) }
        entities["settings"] = settings
        object["entities"] = entities
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test func restore_clearsTheSettledShoppingLanguage_soNoCardAppears() throws {
        let origin = try makeTarget()
        origin.settings.shoppingLanguage = "en-US"
        try origin.container.mainContext.save()
        let target = try makeTarget()
        target.settings.shoppingItemsLanguage = "de-DE"
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(target.settings.shoppingLanguage == "en-US")
        #expect(target.settings.shoppingItemsLanguage == nil, "device state: the restored list adopts its language instead of offering a translation")
    }

    // MARK: Shopping consent (SPC4b)

    @Test func shoppingConsent_roundTripsWithItsVersion() throws {
        let origin = try makeTarget()
        origin.settings.hasShoppingSortConsent = true
        try origin.container.mainContext.save()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(target.settings.hasShoppingSortConsent)
    }

    @Test func shoppingConsent_ofAnOldBackup_asksAgain() throws {
        let origin = try makeTarget()
        origin.settings.shoppingSortConsent = true
        try origin.container.mainContext.save()
        let old = try removingSettingsKeys(["shoppingSortConsentVersion"], from: try origin.service.makeBackupData())
        let target = try makeTarget()
        target.settings.hasShoppingSortConsent = true
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(old))
        #expect(target.settings.shoppingSortConsent && !target.settings.hasShoppingSortConsent)
    }

    @Test func gratitudeOnlyDay_survivesRestore() throws {
        let origin = try makeTarget()
        let day = PlanDay(year: 2026, month: 11, day: 17)
        let record = RoutineDayRecord(day: day)
        record.gratitudeData = try JSONEncoder().encode(["Sonne", "Ruhe"])
        origin.container.mainContext.insert(record)
        try origin.container.mainContext.save()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        // No note was created for the day; the entry of "Tagesstart" comes from the routine record alone.
        #expect(RoutineStore(context: target.container.mainContext).gratitudeDays() == [day: ["Sonne", "Ruhe"]])
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<NoteRecord>()) == 0)
    }

    // MARK: Note list order

    @Test func settings_roundTripSortDirectionAndGrouping() throws {
        let origin = try makeTarget()
        origin.settings.noteSortAscending = true
        origin.settings.noteGroupsByDate = false
        try origin.container.mainContext.save()
        let target = try makeTarget()
        #expect(!target.settings.noteSortAscending && target.settings.noteGroupsByDate)
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(target.settings.noteSortAscending && !target.settings.noteGroupsByDate)
    }

    @Test func settings_olderFileKeepsDefaults() throws {
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var settings = try #require(entities["settings"] as? [String: Any])
        settings.removeValue(forKey: "noteSortAscending")
        settings.removeValue(forKey: "noteGroupsByDate")
        entities["settings"] = settings
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        target.settings.noteSortAscending = true
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(old))
        // A missing value keeps what the device has.
        #expect(target.settings.noteSortAscending && target.settings.noteGroupsByDate)
    }

    // MARK: Locked notes

    @Test func lockedNote_roundTrips() throws {
        let origin = try makeTarget()
        let note = try #require(NoteStore(context: origin.container.mainContext).create(text: "Geheimes"))
        note.isLocked = true
        try origin.container.mainContext.save()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        let restored = try #require(try target.container.mainContext.fetch(FetchDescriptor<NoteRecord>()).first)
        #expect(restored.text == "Geheimes" && restored.isLocked)
    }

    @Test func olderFileWithoutField_isUnlocked() throws {
        let origin = try makeTarget()
        _ = NoteStore(context: origin.container.mainContext).create(text: "Frei")
        try origin.container.mainContext.save()
        let data = try origin.service.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var notes = try #require(entities["notes"] as? [[String: Any]])
        for index in notes.indices { notes[index].removeValue(forKey: "isLocked") }
        entities["notes"] = notes
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(old))
        let restored = try #require(try target.container.mainContext.fetch(FetchDescriptor<NoteRecord>()).first)
        #expect(!restored.isLocked)
    }

    @Test func restoreWithLockedNotes_turnsProtectionOn() throws {
        let origin = try makeTarget()
        let note = try #require(NoteStore(context: origin.container.mainContext).create(text: "Geheimes"))
        note.isLocked = true
        try origin.container.mainContext.save()
        let target = try makeProtectableTarget(canProtect: true)
        #expect(!target.settings.noteLockEnabled)
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(target.settings.noteLockEnabled)
    }

    @Test func restoreWithLockedNotes_withoutPasscode_leavesItOff() throws {
        let origin = try makeTarget()
        let note = try #require(NoteStore(context: origin.container.mainContext).create(text: "Geheimes"))
        note.isLocked = true
        try origin.container.mainContext.save()
        let target = try makeProtectableTarget(canProtect: false)
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(!target.settings.noteLockEnabled)
    }

    @Test func restoreWithoutLockedNotes_leavesProtectionAlone() throws {
        let origin = try makeTarget()
        _ = NoteStore(context: origin.container.mainContext).create(text: "Frei")
        try origin.container.mainContext.save()
        let target = try makeProtectableTarget(canProtect: true)
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(!target.settings.noteLockEnabled)
    }

    @Test func lockSettings_areNotPartOfABackup() throws {
        let origin = try makeTarget()
        origin.settings.noteLockEnabled = true
        origin.settings.noteLockPrivateFolders = true
        try origin.container.mainContext.save()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(!target.settings.noteLockEnabled && !target.settings.noteLockPrivateFolders)
    }

    /// A target whose device can or cannot check its owner.
    private func makeProtectableTarget(canProtect: Bool) throws -> (container: ModelContainer, settings: AppSettings, service: BackupService) {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let clock = self.clock
        let service = BackupService(context: container.mainContext, settings: settings, calendar: calendar, appVersion: "1.0-test",
                                    now: { clock.now }, canProtectNotes: { canProtect })
        return (container, settings, service)
    }

    // MARK: Drink portions

    @Test func drinkPresets_roundTripThroughABackup() throws {
        let origin = try makeTarget()
        origin.settings.drinkPresets = [800, 200, 1000]
        try origin.container.mainContext.save()
        let target = try makeTarget()
        #expect(target.settings.drinkPresets == [250, 330, 500])
        try target.service.restore(try target.service.inspect(try origin.service.makeBackupData()))
        #expect(target.settings.drinkPresets == [800, 200, 1000])
    }

    @Test func oldBackupWithoutDrinkPresets_restores_andKeepsTheDevicePortions() throws {
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var settings = try #require(entities["settings"] as? [String: Any])
        settings.removeValue(forKey: "drinkPresets")
        entities["settings"] = settings
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        target.settings.drinkPresets = [800, 330, 500]
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(old))
        #expect(target.settings.drinkPresets == [800, 330, 500])
    }

    @Test func oldBackupWithoutRecipeLanguage_restores_andKeepsTheDeviceValue() throws {
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var settings = try #require(entities["settings"] as? [String: Any])
        settings.removeValue(forKey: "recipeLanguage")
        entities["settings"] = settings
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        target.settings.recipeLanguage = "de-DE"
        try target.container.mainContext.save()
        try target.service.restore(try target.service.inspect(old))
        #expect(target.settings.recipeLanguage == "de-DE")
    }

    @Test func aRunningFocusSession_isNotBackedUp_andSurvivesARestore() throws {
        let running = FocusSessionRecord(taskKey: "local|2", blockEventID: nil, title: "Läuft", state: FocusTimerState(start: clock.now, settings: FocusTimerSettings()))
        source.mainContext.insert(running)
        try source.mainContext.save()
        let data = try backup.makeBackupData()
        let inspection = try makeTarget().service.inspect(data)
        #expect(inspection.entities.focusSessions?.count == 1, "only the closed session is written")
        // On a device with its own running session and an older closed one, only the closed one is replaced.
        let target = try makeTarget()
        let context = target.container.mainContext
        let local = FocusSessionRecord(taskKey: "local|3", blockEventID: nil, title: "Hier", state: FocusTimerState(start: clock.now, settings: FocusTimerSettings()))
        context.insert(local)
        let oldClosed = FocusSessionRecord(taskKey: "local|4", blockEventID: nil, title: "Alt", state: FocusTimerState(start: clock.now, settings: FocusTimerSettings()))
        oldClosed.outcome = .aborted
        context.insert(oldClosed)
        try context.save()
        try target.service.restore(inspection)
        let titles = try context.fetch(FetchDescriptor<FocusSessionRecord>()).map(\.title).sorted()
        #expect(titles == ["Hier", "Quellen sichten"])
        #expect(local.isRunning && !local.isDeleted)
    }

    @Test func oldBackupWithoutFocusData_restores_andKeepsTheFocusDataOfTheDevice() throws {
        let data = try backup.makeBackupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities.removeValue(forKey: "focusSessions")
        entities.removeValue(forKey: "effortSamples")
        var settings = try #require(entities["settings"] as? [String: Any])
        for key in ["focusWorkMinutes", "focusShortBreakMinutes", "focusLongBreakMinutes", "focusRounds", "focusUsesPomodoro", "effortHistoryInPlanning"] {
            settings.removeValue(forKey: key)
        }
        entities["settings"] = settings
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        let context = target.container.mainContext
        let closed = FocusSessionRecord(taskKey: "local|4", blockEventID: nil, title: "Lokal", state: FocusTimerState(start: clock.now, settings: FocusTimerSettings()))
        closed.outcome = .completed
        context.insert(closed)
        context.insert(EffortSampleRecord(taskKey: "local|4", source: .local, labels: [], estimateMinutes: nil, actualMinutes: 20, method: .focus, completedAt: clock.now))
        target.settings.focusWorkMinutes = 40
        try context.save()
        try target.service.restore(try target.service.inspect(old))
        #expect(try context.fetchCount(FetchDescriptor<LocalTask>()) == 1, "the rest of the file is restored")
        #expect(try context.fetch(FetchDescriptor<FocusSessionRecord>()).map(\.title) == ["Lokal"])
        #expect(try context.fetchCount(FetchDescriptor<EffortSampleRecord>()) == 1)
        #expect(target.settings.focusWorkMinutes == 40 && target.settings.focusRounds == 4 && target.settings.focusUsesPomodoro)
    }

    @Test func aFileWithEmptyFocusLists_replacesTheFocusDataOfTheDevice() throws {
        let emptySource = try ModelContainerFactory.make(inMemory: true)
        let emptySettings = try AppSettings.current(in: emptySource.mainContext)
        let clock = self.clock
        let emptyBackup = BackupService(context: emptySource.mainContext, settings: emptySettings, calendar: calendar, appVersion: "1.0-test", now: { clock.now })
        let data = try emptyBackup.makeBackupData()
        let target = try makeTarget()
        let context = target.container.mainContext
        context.insert(EffortSampleRecord(taskKey: "local|4", source: .local, labels: [], estimateMinutes: nil, actualMinutes: 20, method: .focus, completedAt: clock.now))
        try context.save()
        try target.service.restore(try target.service.inspect(data))
        #expect(try context.fetchCount(FetchDescriptor<EffortSampleRecord>()) == 0)
    }

    @Test func aFileWithoutSomeLists_readsThemAsEmpty() throws {
        let minimal = Data("{\"format\":\"tagwerk-backup\",\"schemaVersion\":1,\"appVersion\":\"1\",\"createdAt\":\"x\",\"includesPrivateNotes\":true,\"entities\":{}}".utf8)
        let inspection = try makeTarget().service.inspect(minimal)
        #expect(inspection.entities.localTasks.isEmpty && inspection.entities.notes.isEmpty && inspection.entities.settings == nil)
    }

    // MARK: Journal and Bible Study

    @Test func withoutThePrivateSwitch_noJournalOrBibleStudyContentIsWritten() throws {
        let data = try backup.makeBackupData(includePrivate: false)
        let inspection = try makeTarget().service.inspect(data)
        #expect(!inspection.header.includesPrivateNotes)
        let kinds = Set(inspection.entities.notes.map(\.kindRaw))
        #expect(kinds == ["free", "evening", "dream"])
        #expect(Set(inspection.entities.noteFolders.map(\.name)) == ["Studium", "Brain Dump", "Tagesabschluss", "Dream Log"])
        #expect(inspection.entities.bibleStudySessions.isEmpty)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("Dankbar") && !text.contains("3,21-31") && !text.contains("Allgemeine Stimmung"))
    }

    @Test func backupWithoutPrivate_keepsBrainDumpRoutineAndDreamFolders() throws {
        let inspection = try makeTarget().service.inspect(try backup.makeBackupData(includePrivate: false))
        let roles = Set(inspection.entities.noteFolders.compactMap(\.roleRaw))
        #expect(roles == ["brainDump", "eveningRoutine", "dreamLog"])
        let texts = Set(inspection.entities.notes.map(\.text))
        #expect(texts.contains("Kopf leeren") && texts.contains("Ruhiger Tag") && texts.contains("Traum vom Meer"))
    }

    @Test func backupWithoutPrivate_keepsTheRecipesFolderAndItsNotes() throws {
        let source = try makeTarget()
        let context = source.container.mainContext
        let folder = NoteFolderRecord(name: "Rezepte", order: 6, role: .recipes, now: clock.now)
        context.insert(folder)
        let recipe = NoteRecord(text: "# Linsencurry\n\n## Zutaten\n- 250 g Linsen\n", now: clock.now)
        recipe.folderID = folder.id
        context.insert(recipe)
        try context.save()
        let inspection = try makeTarget().service.inspect(try source.service.makeBackupData(includePrivate: false))
        #expect(inspection.entities.noteFolders.compactMap(\.roleRaw).contains("recipes"))
        #expect(inspection.entities.notes.contains { $0.text.contains("250 g Linsen") && $0.folderID == folder.id })
    }

    @Test func backupWithoutPrivate_dropsJournalAndBibleStudyFolders() throws {
        let inspection = try makeTarget().service.inspect(try backup.makeBackupData(includePrivate: false))
        let roles = Set(inspection.entities.noteFolders.compactMap(\.roleRaw))
        #expect(!roles.contains("journal") && !roles.contains("bibleStudy"))
        #expect(!inspection.entities.notes.contains { $0.kindRaw == "journal" || $0.kindRaw == "bibleStudy" })
    }

    @Test func restore_routineNotesLandInTheirFolders() throws {
        // A file from before the fixed folders: thought notes without a folder. The restore files them afterwards.
        let target = try makeTarget()
        let context = target.container.mainContext
        let store = NoteStore(context: context, now: { self.clock.now })
        let service = BackupService(context: context, settings: target.settings, calendar: calendar, appVersion: "1.0-test",
                                    now: { self.clock.now }, afterRestore: { store.ensureDefaultFolders() })
        context.insert(NoteRecord(text: "Altes", kind: .morning, dayKey: "2026-11-18", now: clock.now))
        context.insert(NoteRecord(text: "Traum", kind: .dream, dayKey: "2026-11-18", now: clock.now))
        try context.save()
        let oldFile = try target.service.makeBackupData(includePrivate: false)
        try service.restore(try service.inspect(oldFile))
        let notes = try context.fetch(FetchDescriptor<NoteRecord>())
        let morning = try #require(notes.first { $0.kind == .morning })
        let dream = try #require(notes.first { $0.kind == .dream })
        #expect(morning.folderID == store.folder(role: .morningRoutine)?.id && morning.folderID != nil)
        #expect(dream.folderID == store.folder(role: .dreamLog)?.id && dream.folderID != nil)
        #expect(store.folders().compactMap(\.role).filter { $0 == .brainDump }.count == 1)
    }

    // MARK: Attachments

    @Test func backup_containsAttachmentData() throws {
        let inspection = try makeTarget().service.inspect(try backup.makeBackupData(includePrivate: true))
        let names = Set(inspection.entities.noteAttachments.map(\.fileName))
        #expect(names == ["Plan.pdf", "Gebet.pdf"])
        let plan = try #require(inspection.entities.noteAttachments.first { $0.fileName == "Plan.pdf" })
        #expect(plan.data.count == 1500 && plan.typeIdentifier == "com.adobe.pdf")
        #expect(plan.data == Data((0..<1500).map { UInt8(($0 + 3) % 251) }))
        #expect(sourceFiles.summary.count == 2 && sourceFiles.summary.bytes == 2400)
        #expect(BackupSettingsView.attachmentsText(sourceFiles.summary)?.hasPrefix("2 · ") == true)
        #expect(BackupSettingsView.attachmentsText((0, 0)) == nil && BackupSettingsView.attachmentsText(nil) == nil)
    }

    @Test func backupWithoutPrivate_dropsAttachmentsOfJournal() throws {
        let data = try backup.makeBackupData(includePrivate: false)
        let inspection = try makeTarget().service.inspect(data)
        #expect(inspection.entities.noteAttachments.map(\.fileName) == ["Plan.pdf"])
        // The bytes of the journal attachment are not in the file in any form.
        let journalBytes = Data((0..<900).map { UInt8(($0 * 7 + 3) % 251) }).base64EncodedString()
        #expect(!String(decoding: data, as: UTF8.self).contains(journalBytes.prefix(120)))
    }

    @Test(arguments: [true, false], [true, false])
    func incompleteAttachmentStopsExportAndRestoreBeforeReplacement(encrypted: Bool, missing: Bool) throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        let service = target.service
        if encrypted { try service.enableEncryption(with: cheapMaterial()) }
        let incoming = try service.inspect(backup.makeBackupData())
        let oldCopy = try service.makeSafetyCopyData()
        let id = try #require(target.files.records().first?.id)
        if missing {
            try FileManager.default.removeItem(at: target.oldFile)
        } else {
            try Data([1]).write(to: target.oldFile)
        }

        let failure = BackupService.BackupError.attachmentUnavailable
        #expect(throws: failure) { try service.makeBackupFile() }
        #expect(throws: failure) { try service.makeBackupData(includePrivate: true) }
        #expect(throws: failure) { try service.saveSafetyCopy() }
        #expect(throws: failure) { try service.restore(incoming) }
        #expect(throws: failure) { try service.restore(incoming, recoveringFrom: oldCopy) }
        #expect(BackupSettingsView.performRestore(incoming, service: service) == .stopped(BackupService.message(for: failure)))
        #expect(service.safetyCopies().isEmpty)
        #expect(try target.container.mainContext.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Nur auf dem Ziel"])
        #expect(target.settings.goalKilocalories == 1234)
        #expect(target.files.records().map(\.id) == [id])
        #expect(target.files.data(for: id) == (missing ? nil : Data([1])))
    }

    @Test func excludedAttachmentsDoNotBlockAnExportButPrivateOnesAreRequiredForRecovery() throws {
        let privateFile = try #require(sourceFiles.records().first { $0.fileName == "Gebet.pdf" })
        try FileManager.default.removeItem(at: sourceFiles.fileURL(for: privateFile))
        sourceSettings.backupIncludesPrivateNotes = false
        let exported = try backup.inspectFile(backup.makeBackupFile().data)
        #expect(exported.entities.noteAttachments.map(\.fileName) == ["Plan.pdf"])
        #expect(throws: BackupService.BackupError.attachmentUnavailable) { try backup.makeBackupFile(includePrivate: true) }
        #expect(throws: BackupService.BackupError.attachmentUnavailable) { try backup.makeSafetyCopyData() }
        let withoutStore = BackupService(context: source.mainContext, settings: sourceSettings, keyStore: .inMemory())
        #expect(throws: BackupService.BackupError.attachmentUnavailable) { try withoutStore.makeBackupFile() }
    }

    @Test func incompleteAutomaticBackupCannotOverwriteTheLastSuccess() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        sourceSettings.autoBackupEnabled = true
        let name = backup.suggestedFileName
        #expect(backup.runAutomaticBackup() == .written(name))
        let file = folder.appending(path: name)
        let original = try Data(contentsOf: file)
        let lastSuccess = sourceSettings.lastAutoBackupAt
        let attachment = try #require(sourceFiles.records().first { $0.fileName == "Plan.pdf" })
        try FileManager.default.removeItem(at: sourceFiles.fileURL(for: attachment))
        clock.now = clock.now.addingTimeInterval(1)
        #expect(backup.runAutomaticBackup() == .failed(.attachmentUnavailable))
        #expect(sourceSettings.lastAutoBackupAt == lastSuccess)
        #expect(sourceSettings.lastBackupError == BackupService.message(for: .attachmentUnavailable))
        #expect(try Data(contentsOf: file) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [name])
    }

    @Test func restore_writesAttachmentFiles() throws {
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData(includePrivate: true)))
        let restored = target.files.records()
        #expect(Set(restored.map(\.fileName)) == ["Plan.pdf", "Gebet.pdf"])
        for record in restored {
            let original = try #require(sourceFiles.record(id: record.id))
            #expect(record.noteID == original.noteID && record.byteCount == original.byteCount)
            #expect(target.files.data(for: record.id) == sourceFiles.data(for: record.id))
        }
        // A second restore replaces the files instead of doubling them.
        try target.service.restore(try target.service.inspect(try backup.makeBackupData(includePrivate: true)))
        #expect(target.files.records().count == 2)
    }

    @Test func drawingAndScan_roundTripWithCompanionAndText() throws {
        let context = source.mainContext
        let note = NoteRecord(text: "Skizze", now: clock.now)
        context.insert(note)
        try context.save()
        let picture = try sourceFiles.addData(Data((0..<300).map { UInt8(($0 * 5 + 1) % 251) }), fileName: "Zeichnung.png", type: .png, role: .drawing, to: note.id)
        let strokes = try sourceFiles.addData(Data((0..<200).map { UInt8(($0 * 11 + 2) % 251) }), fileName: "Zeichnung.strokes", type: .data, role: .strokes,
                                              to: note.id, companionOf: picture.id)
        let scan = try sourceFiles.addData(Data((0..<400).map { UInt8(($0 * 13 + 4) % 251) }), fileName: "Scan 20.11.2026.pdf", type: .pdf, role: .scan,
                                           to: note.id, pageCount: 3)
        sourceFiles.setRecognizedText("Kündigungsfrist drei Monate", for: scan.id)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData(includePrivate: true)))
        for original in [picture, strokes, scan] {
            let restored = try #require(target.files.record(id: original.id))
            #expect(restored.roleRaw == original.roleRaw && restored.companionOfID == original.companionOfID)
            #expect(restored.pageCount == original.pageCount && restored.recognizedText == original.recognizedText && restored.noteID == note.id)
            #expect(target.files.data(for: original.id) == sourceFiles.data(for: original.id))
        }
        #expect(target.files.companion(of: picture.id, role: .strokes)?.id == strokes.id)
        #expect(target.files.record(id: scan.id)?.recognizedText == "Kündigungsfrist drei Monate" && target.files.record(id: scan.id)?.pageCount == 3)
    }

    @Test func olderAttachmentWithoutNewFields_restores() throws {
        // A file written before scans and drawings carries none of the new keys.
        let data = try backup.makeBackupData(includePrivate: true)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var attachments = try #require(entities["noteAttachments"] as? [[String: Any]])
        for index in attachments.indices {
            for key in ["roleRaw", "companionOfID", "recognizedText", "pageCount"] { attachments[index].removeValue(forKey: key) }
        }
        entities["noteAttachments"] = attachments
        object["entities"] = entities
        let older = try JSONSerialization.data(withJSONObject: object)
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(older))
        let restored = target.files.records()
        #expect(Set(restored.map(\.fileName)) == ["Plan.pdf", "Gebet.pdf"])
        #expect(restored.allSatisfy { $0.roleRaw == "" && $0.companionOfID == nil && $0.recognizedText == nil && $0.pageCount == 0 })
    }

    @Test func restore_ofOlderFileWithoutAttachments_works() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        try #require(FileManager.default.fileExists(atPath: target.oldFile.path))
        let minimal = Data("{\"format\":\"tagwerk-backup\",\"schemaVersion\":1,\"appVersion\":\"1\",\"createdAt\":\"x\",\"includesPrivateNotes\":true,\"entities\":{}}".utf8)
        try target.service.restore(try target.service.inspect(minimal))
        #expect(target.files.records().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: target.oldFile.path))
    }

    @Test func restoreLeavesUnownedAttachmentsOutsideTheSafetyCopyUntouched() throws {
        let target = try makeTarget()
        let stray = NoteAttachmentRecord(noteID: UUID(), fileName: "alt.pdf", typeIdentifier: "com.adobe.pdf", byteCount: 1)
        target.container.mainContext.insert(stray)
        try target.container.mainContext.save()
        let id = stray.id
        let copy = try target.service.inspect(target.service.makeSafetyCopyData())
        #expect(copy.entities.noteAttachments.isEmpty)
        try target.service.restore(copy)
        #expect(target.files.records().map(\.id) == [id])
    }

    @Test func restoreWithoutPrivate_keepsTheAttachmentsOfTheExistingJournal() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        let entry = NoteRecord(text: "Mein Eintrag", kind: .journal, dayKey: "2026-11-01", now: clock.now)
        context.insert(entry)
        try context.save()
        let file = FileManager.default.temporaryDirectory.appending(path: "keep-" + UUID().uuidString + ".pdf")
        try Data(repeating: 1, count: 10).write(to: file)
        let kept = try target.files.addFile(at: file, to: entry.id)
        try target.service.restore(try target.service.inspect(try backup.makeBackupData(includePrivate: false)))
        #expect(target.files.url(for: kept.id) != nil)
        #expect(Set(target.files.records().map(\.fileName)) == ["Plan.pdf", kept.fileName])
    }

    @Test func restoringAFileWithoutPrivateContent_keepsTheExistingJournalAndBibleStudy() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        let folder = NoteFolderRecord(name: "Tagebuch mit Gott", role: .journal, now: clock.now)
        context.insert(folder)
        let entry = NoteRecord(text: "Mein Eintrag", kind: .journal, dayKey: "2026-11-01", now: clock.now)
        entry.folderID = folder.id
        context.insert(entry)
        context.insert(BibleStudySessionRecord(dayKey: "2026-11-01", book: "43", passage: "1", noteID: entry.id, startedAt: clock.now))
        context.insert(NoteRecord(text: "Normale Notiz, wird ersetzt", now: clock.now))
        try context.save()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData(includePrivate: false)))
        let notes = try context.fetch(FetchDescriptor<NoteRecord>())
        #expect(notes.contains { $0.text == "Mein Eintrag" } && !notes.contains { $0.text.hasPrefix("Normale Notiz") })
        #expect(try context.fetchCount(FetchDescriptor<BibleStudySessionRecord>()) == 1)
        #expect(try context.fetch(FetchDescriptor<NoteFolderRecord>()).contains { $0.role == .journal })
    }

    @Test func restoringAFileWithoutPrivateContent_neitherDuplicatesNorOverwritesANoteMovedIntoTheJournal() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        let inspection = try target.service.inspect(try backup.makeBackupData(includePrivate: false))
        let sharedID = try #require(inspection.entities.notes.first { $0.kindRaw == "free" }?.id)
        let folder = NoteFolderRecord(name: "Tagebuch mit Gott", role: .journal, now: clock.now)
        context.insert(folder)
        let moved = NoteRecord(text: "Jetzt im Tagebuch", now: clock.now)
        moved.id = sharedID
        moved.folderID = folder.id
        context.insert(moved)
        try context.save()
        try target.service.restore(inspection)
        let sameID = try context.fetch(FetchDescriptor<NoteRecord>()).filter { $0.id == sharedID }
        #expect(sameID.count == 1 && sameID[0].text == "Jetzt im Tagebuch")
    }

    @Test func restoringAFileWithPrivateContent_replacesTheExistingJournal() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        context.insert(NoteRecord(text: "Alter Eintrag", kind: .journal, dayKey: "2026-11-01", now: clock.now))
        try context.save()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData(includePrivate: true)))
        let journal = try context.fetch(FetchDescriptor<NoteRecord>()).filter { $0.kind == .journal }
        #expect(journal.count == 1 && journal[0].text.hasPrefix("Allgemeine Stimmung\nDankbar"))
    }

    // MARK: Restore safety (files, settings, recovery)

    /// A target with one note that has an attachment file, plus its own values that differ from the backup's.
    private func makeTargetWithAttachment(directory: URL) throws -> (container: ModelContainer, settings: AppSettings, service: BackupService, files: NoteAttachmentStore, oldFile: URL) {
        let target = try makeTarget(directory: directory)
        let context = target.container.mainContext
        let note = NoteRecord(text: "Nur auf dem Ziel", now: clock.now)
        context.insert(note)
        context.insert(LocalTask(title: "Nur auf dem Ziel", createdAt: clock.now))
        try context.save()
        let source = FileManager.default.temporaryDirectory.appending(path: "old-" + UUID().uuidString + ".pdf")
        try Data(repeating: 5, count: 64).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let record = try target.files.addFile(at: source, to: note.id)
        target.settings.goalKilocalories = 1234
        try context.save()
        return (target.container, target.settings, target.service, target.files, try #require(target.files.url(for: record.id)))
    }

    /// Makes the attachment folder read-only so writing a restored file fails.
    private func lockDirectory(_ directory: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
    }

    private func unlockDirectory(_ directory: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
    }

    @Test func restore_removesTheFilesOfReplacedAttachments_afterTheRecordsAreSaved() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "backup-target-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        #expect(FileManager.default.fileExists(atPath: target.oldFile.path))
        try target.service.restore(try target.service.inspect(try backup.makeBackupData(includePrivate: true)))
        #expect(!FileManager.default.fileExists(atPath: target.oldFile.path), "the file of the replaced attachment is gone")
        #expect(Set(target.files.records().map(\.fileName)) == ["Plan.pdf", "Gebet.pdf"])
        for record in target.files.records() { #expect(target.files.url(for: record.id) != nil) }
    }

    @Test func restore_ofTheSameBackupTwice_keepsTheFilesOfAttachmentsThatAreInTheFile() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "backup-target-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try makeTarget(directory: directory)
        let data = try backup.makeBackupData(includePrivate: true)
        try target.service.restore(try target.service.inspect(data))
        try target.service.restore(try target.service.inspect(data))
        let records = target.files.records()
        #expect(records.count == 2)
        for record in records { #expect(target.files.data(for: record.id) != nil, "a file that the second restore wrote again must not be removed as obsolete") }
    }

    @Test func restore_thatFailsWritingAnAttachment_keepsTheOldFilesAndTheSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "backup-target-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { unlockDirectory(directory); try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        let inspection = try target.service.inspect(try backup.makeBackupData(includePrivate: true))
        try lockDirectory(directory)
        #expect(throws: (any Error).self) {
            try inspection.entities.restore(into: target.container.mainContext, settings: target.settings, replacePrivate: true,
                                            attachments: target.files)
        }
        #expect(FileManager.default.fileExists(atPath: target.oldFile.path), "an old file is only removed after the records are saved")
        #expect(target.settings.goalKilocalories == 1234, "the settings of the file are not applied before the records are saved")
    }

    @Test(arguments: [true, false])
    func restore_thatFails_returnsToThePreviousStateFromTheSafetyCopy(viaSettings: Bool) throws {
        let folder = try makeFolder()
        let directory = folder.appending(path: "attachments", directoryHint: .isDirectory)
        defer { unlockDirectory(directory); try? FileManager.default.removeItem(at: folder) }
        let target = try makeTarget(directory: directory)
        let context = target.container.mainContext
        context.insert(LocalTask(title: "Nur auf dem Ziel", createdAt: clock.now))
        target.settings.goalKilocalories = 1234
        try context.save()
        let inspection = try target.service.inspect(try backup.makeBackupData(includePrivate: true))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try lockDirectory(directory)
        if viaSettings {
            let service = BackupService(context: context, settings: target.settings, attachments: target.files,
                                        keyStore: .inMemory(), safetyCopyDirectory: folder.appending(path: "safety"))
            let result = BackupSettingsView.performRestore(inspection, service: service)
            #expect(result == .failed(BackupService.message(for: .restoreFailed)))
            #expect(service.safetyCopies().count == 1)
        } else {
            let safetyCopy = try target.service.makeSafetyCopyData()
            #expect(throws: BackupService.BackupError.restoreFailed) { try target.service.restore(inspection, recoveringFrom: safetyCopy) }
        }
        #expect(try context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Nur auf dem Ziel"])
        #expect(target.settings.goalKilocalories == 1234)
    }

    @Test func restore_whoseRecoveryFailsToo_reportsRecoveryFailed() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "backup-target-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { unlockDirectory(directory); try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        let context = target.container.mainContext
        let account = FinanceAccountRecord(name: "Original", kind: .cash, createdAt: clock.now)
        let accountID = account.id
        context.insert(account)
        target.settings.financeBufferCents = 43
        try context.save()
        let safetyCopy = try target.service.makeSafetyCopyData()
        #expect(!BackupCrypto.isEncrypted(safetyCopy))
        FinanceBackupTests.populateFinance(source.mainContext, settings: sourceSettings, now: clock.now)
        try backup.enableEncryption(with: cheapMaterial())
        let inspection = try backup.inspectFile(backup.makeBackupFile(includePrivate: true).data)
        #expect(inspection.header.includesFinance == true)
        // The safety copy holds an attachment, so putting the old state back needs the folder that is read-only now.
        try lockDirectory(directory)
        #expect(throws: BackupService.BackupError.recoveryFailed) { try target.service.restore(inspection, recoveringFrom: safetyCopy) }
        #expect(!BackupService.message(for: .recoveryFailed).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceAccountRecord>()).map(\.id) == [accountID])
        #expect(target.settings.financeBufferCents == 43)
    }

    // MARK: Safety copy and automatic backup

    @MainActor
    private struct UnreadableTable: BackupRecordSource {
        let context: ModelContext
        let unavailable: Any.Type

        func backupRecords<Record: PersistentModel>(_ type: Record.Type) throws -> [Record] {
            guard type != unavailable else { throw CocoaError(.fileReadUnknown) }
            return try context.backupRecords(type)
        }
    }

    @Test func tableReadFailuresAbortBothRestorePathsBeforeAnyChanges() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        let context = target.container.mainContext
        let prior = try target.service.makeSafetyCopyData()
        let incoming = try backup.inspect(backup.makeBackupData())
        let failure = BackupService.BackupError.recordsUnavailable
        var reachedReplacement = false
        for type: Any.Type in [NoteFolderRecord.self, NoteAttachmentRecord.self, TaskLoadRecord.self] {
            let service = BackupService(context: context, settings: target.settings, attachments: target.files,
                                        keyStore: .inMemory(), safetyCopyDirectory: directory.appending(path: "safety"),
                                        recordSource: UnreadableTable(context: context, unavailable: type),
                                        wakePlansRestorer: { _ in reachedReplacement = true },
                                        afterRestore: { reachedReplacement = true })
            #expect(throws: failure) { try service.makeBackupFile() }
            #expect(throws: failure) { try service.makeSafetyCopyData() }
            #expect(throws: failure) { try service.restore(incoming) }
            #expect(throws: failure) { try service.restore(incoming, recoveringFrom: prior) }
            #expect(BackupSettingsView.performRestore(incoming, service: service) == .stopped(BackupService.message(for: failure)))
            #expect(service.safetyCopies().isEmpty)
        }
        #expect(!reachedReplacement)
        #expect(try context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Nur auf dem Ziel"])
        #expect(try Data(contentsOf: target.oldFile) == Data(repeating: 5, count: 64))
        #expect(target.settings.goalKilocalories == 1234)
    }

    @Test func excludedTablesAreNotReadAndEncryptedSafetyCopiesRequireAllFinanceTables() throws {
        let context = source.mainContext
        let service = BackupService(context: context, settings: sourceSettings, attachments: sourceFiles, keyStore: .inMemory(),
                                    recordSource: UnreadableTable(context: context, unavailable: FinanceBalanceRecord.self))
        sourceSettings.financeEnabled = false
        sourceSettings.financeInBackup = true
        #expect(try service.inspect(service.makeSafetyCopyData()).header.includesFinance == false)
        try service.enableEncryption(with: cheapMaterial())
        #expect(throws: BackupService.BackupError.recordsUnavailable) { try service.makeBackupFile() }
        sourceSettings.financeInBackup = false
        #expect(try service.inspectFile(service.makeBackupFile().data).header.includesFinance == false)
        #expect(throws: BackupService.BackupError.recordsUnavailable) { try service.makeSafetyCopyData() }
    }

    @Test func plainCopyRequiresReadableFinanceRowsBeforeAnEncryptedFinanceRestore() throws {
        FinanceBackupTests.populateFinance(source.mainContext, settings: sourceSettings, now: clock.now)
        try backup.enableEncryption(with: cheapMaterial())
        let incoming = try backup.inspectFile(backup.makeBackupFile().data)
        try #require(incoming.header.includesFinance == true)
        let directory = try makeFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        let context = target.container.mainContext
        let service = BackupService(context: context, settings: target.settings, attachments: target.files,
                                    keyStore: .inMemory(), safetyCopyDirectory: directory.appending(path: "safety"),
                                    recordSource: UnreadableTable(context: context, unavailable: FinanceBalanceRecord.self))
        #expect(throws: BackupService.BackupError.recordsUnavailable) { try service.restore(incoming) }
        let result = BackupSettingsView.performRestore(incoming, service: service)
        #expect(result == .stopped(BackupService.message(for: .recordsUnavailable)))
        #expect(try context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Nur auf dem Ziel"])
        #expect(try Data(contentsOf: target.oldFile) == Data(repeating: 5, count: 64))
        #expect(try context.fetchCount(FetchDescriptor<FinanceAccountRecord>()) == 0)
    }

    @Test func incompleteSuppliedSafetyCopyIsRejectedBeforeReplacement() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        let incoming = try backup.inspect(backup.makeBackupData())
        let previous = try JSONDecoder().decode(BackupService.Envelope.self, from: target.service.makeSafetyCopyData())
        var noAttachments = previous
        noAttachments.entities.noteAttachments = []
        var noTasks = previous
        noTasks.entities.localTasks = []
        let incomplete = try [JSONEncoder().encode(noAttachments), JSONEncoder().encode(noTasks),
                              target.service.makeBackupData(includePrivate: false), Data([0])]
        for copy in incomplete {
            #expect(throws: BackupService.BackupError.safetyCopyFailed) {
                try target.service.restore(incoming, recoveringFrom: copy)
            }
        }
        #expect(try target.container.mainContext.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Nur auf dem Ziel"])
        #expect(try Data(contentsOf: target.oldFile) == Data(repeating: 5, count: 64))
    }

    @Test func settingsRestoreStopsIfRetentionRemovedTheNewCopyAfterClockRollback() throws {
        let folder = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: sourceSafetyDirectory)
        }
        try backup.chooseFolder(folder)
        let originalTime = clock.now
        for _ in 0..<BackupRules.keptSafetyCopies {
            clock.now = clock.now.addingTimeInterval(3600)
            _ = try backup.saveSafetyCopy()
        }
        let existing = backup.safetyCopies()
        clock.now = originalTime
        let target = try makeTarget()
        let incoming = try target.service.inspect(target.service.makeBackupData())
        let result = BackupSettingsView.performRestore(incoming, service: backup)
        #expect(result == .stopped(BackupService.message(for: .safetyCopyFailed)))
        #expect(backup.safetyCopies() == existing)
        #expect(try source.mainContext.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Quellen sichten"])
        #expect(sourceFiles.records().count == 2)
    }

    @Test func settingsRestoreWritesACompleteEncryptedCopyBeforeReplacement() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try makeTargetWithAttachment(directory: directory)
        let service = target.service
        try service.enableEncryption(with: cheapMaterial())
        let incoming = try backup.inspect(backup.makeBackupData())
        #expect(BackupSettingsView.performRestore(incoming, service: service) == .restored)
        let copies = service.safetyCopies()
        try #require(copies.count == 1)
        #expect(copies[0].isEncrypted)
        let prior = try service.inspectFile(service.safetyCopyData(copies[0]))
        #expect(prior.header.includesPrivateNotes)
        #expect(prior.entities.noteAttachments.map(\.data) == [Data(repeating: 5, count: 64)])
        #expect(prior.entities.localTasks.map(\.title) == ["Nur auf dem Ziel"])
        #expect(target.settings.goalKilocalories == 2100)
    }

    @Test func safetyCopy_holdsEverything_andIsNotAnOwnFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        sourceSettings.backupIncludesPrivateNotes = false
        let url = try backup.writeSafetyCopy(into: directory)
        #expect(!BackupRules.isOwnFile(url.lastPathComponent))
        let inspection = try makeTarget().service.inspect(try Data(contentsOf: url))
        #expect(inspection.header.includesPrivateNotes && inspection.entities.bibleStudySessions.count == 1)
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("backup-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func automaticBackup_writesWhenDue_andOnceADay() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        sourceSettings.autoBackupEnabled = false
        #expect(backup.runAutomaticBackupIfDue() == .disabled)
        sourceSettings.autoBackupEnabled = true
        try backup.chooseFolder(folder)
        let name = BackupRules.fileName(for: clock.now, calendar: calendar)
        #expect(backup.runAutomaticBackupIfDue() == .written(name))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        #expect(sourceSettings.lastAutoBackupAt == clock.now && sourceSettings.lastBackupError == nil)
        clock.now = clock.now.addingTimeInterval(3600)
        #expect(backup.runAutomaticBackupIfDue() == .notDue)
        clock.now = clock.now.addingTimeInterval(86_400)
        #expect(backup.runAutomaticBackupIfDue() != .notDue)
        #expect(backup.folderName == folder.lastPathComponent)
    }

    @Test func automaticBackup_switchingBetweenSameNamedFoldersStartsANewInterval() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "A/Backups", directoryHint: .isDirectory)
        let second = root.appending(path: "B/Backups", directoryHint: .isDirectory)
        for folder in [first, second] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try backup.chooseFolder(first)
        let firstName = backup.suggestedFileName
        #expect(backup.runAutomaticBackupIfDue() == .written(firstName))
        let firstFile = first.appendingPathComponent(firstName)
        let original = try Data(contentsOf: firstFile)
        let existing = second.appendingPathComponent("Tagwerk-Sicherung-2026-10-01-0800.json")
        try Data("keep".utf8).write(to: existing)

        clock.now = clock.now.addingTimeInterval(3600)
        #expect(backup.runAutomaticBackupIfDue() == .notDue)
        try backup.chooseFolder(second)
        #expect(sourceSettings.lastAutoBackupAt == nil)
        #expect(backup.status == .overdue(since: nil, days: 0))
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.path) == [existing.lastPathComponent])
        let secondName = backup.suggestedFileName
        #expect(backup.runAutomaticBackupIfDue() == .written(secondName))
        #expect(backup.status == .backedUp(at: clock.now))
        #expect(backup.runAutomaticBackupIfDue() == .notDue)
        #expect(FileManager.default.fileExists(atPath: second.appendingPathComponent(secondName).path))
        #expect(try Data(contentsOf: existing) == Data("keep".utf8))
        #expect(try Data(contentsOf: firstFile) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: first.path) == [firstName])
    }

    @Test func automaticBackup_reselectingTheSameFolderPreservesTheLastSuccess() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        let savedAt = clock.now
        #expect(backup.runAutomaticBackupIfDue() == .written(backup.suggestedFileName))
        clock.now = clock.now.addingTimeInterval(3600)
        let reopened = BackupService(context: source.mainContext, settings: sourceSettings, calendar: calendar,
                                     now: { [clock] in clock.now }, keyStore: sourceKeys)
        try reopened.chooseFolder(folder.resolvingSymlinksInPath())
        #expect(sourceSettings.lastAutoBackupAt == savedAt)
        #expect(reopened.status == .backedUp(at: savedAt))
        #expect(reopened.runAutomaticBackupIfDue() == .notDue)
    }

    @Test func automaticBackup_clearingTheFolderForgetsItsHistoryAndKeepsItsFiles() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        let name = backup.suggestedFileName
        #expect(backup.runAutomaticBackupIfDue() == .written(name))
        sourceSettings.lastBackupError = BackupService.message(for: .writeFailed)
        backup.clearFolder()
        #expect(backup.folderName == nil && backup.status == .folderMissing)
        #expect(sourceSettings.lastAutoBackupAt == nil && sourceSettings.lastBackupError == nil)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        try backup.chooseFolder(folder)
        #expect(backup.status == .overdue(since: nil, days: 0))
    }

    @Test func automaticBackup_failedFolderSelectionPreservesThePreviousState() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        let bookmark = try #require(sourceSettings.backupFolderBookmark)
        let name = backup.suggestedFileName
        #expect(backup.runAutomaticBackupIfDue() == .written(name))
        let message = BackupService.message(for: .writeFailed)
        sourceSettings.lastBackupError = message
        #expect(throws: BackupService.BackupError.folderUnavailable) {
            try backup.chooseFolder(folder.appendingPathComponent(name))
        }
        #expect(sourceSettings.backupFolderBookmark == bookmark && backup.folderName == folder.lastPathComponent)
        #expect(sourceSettings.lastAutoBackupAt == clock.now && backup.status == .failed(message: message))
    }

    @Test func automaticBackup_replacingAnUnreadableBookmarkDropsTheOldErrorAndDate() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        sourceSettings.backupFolderBookmark = Data("invalid".utf8)
        sourceSettings.lastAutoBackupAt = clock.now
        sourceSettings.lastBackupError = BackupService.message(for: .folderUnavailable)
        sourceSettings.autoBackupEnabled = false
        try backup.chooseFolder(folder)
        #expect(sourceSettings.lastAutoBackupAt == nil && sourceSettings.lastBackupError == nil)
        #expect(backup.status == .off && backup.runAutomaticBackupIfDue() == .disabled)
        sourceSettings.autoBackupEnabled = true
        #expect(backup.status == .overdue(since: nil, days: 0))

        // A directory occupying the file name prevents the first write. The next minute must still be due.
        let occupied = folder.appendingPathComponent(backup.suggestedFileName, isDirectory: true)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: false)
        #expect(backup.runAutomaticBackupIfDue() == .failed(.writeFailed))
        #expect(sourceSettings.lastAutoBackupAt == nil && backup.status == .failed(message: BackupService.message(for: .writeFailed)))
        clock.now = clock.now.addingTimeInterval(60)
        #expect(backup.runAutomaticBackupIfDue() == .written(backup.suggestedFileName))
        #expect(backup.status == .backedUp(at: clock.now))
    }

    @Test(arguments: [false, true])
    func automaticBackup_clockRollbackKeepsTheWrittenFile(encrypted: Bool) throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        if encrypted { try backup.enableEncryption(with: cheapMaterial()) }
        sourceSettings.autoBackupEnabled = true
        for day in 1...7 {
            let future = clock.now.addingTimeInterval(Double(day) * 86_400)
            let name = BackupRules.fileName(for: future, calendar: calendar, encrypted: day.isMultiple(of: 2))
            try Data("old".utf8).write(to: folder.appendingPathComponent(name))
            sourceSettings.lastAutoBackupAt = future
        }
        let name = backup.suggestedFileName
        #expect(backup.runAutomaticBackupIfDue() == .written(name))
        let data = try Data(contentsOf: folder.appendingPathComponent(name))
        #expect(BackupCrypto.isEncrypted(data) == encrypted)
        #expect(backup.folderSummary()?.count == BackupRules.keptFiles)
        #expect(sourceSettings.lastAutoBackupAt == clock.now)
    }

    @Test func automaticBackup_keepsSevenOwnFiles_andNeverTouchesOthers() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for day in 1...9 {
            try Data("old".utf8).write(to: folder.appendingPathComponent(String(format: "Tagwerk-Sicherung-2026-10-%02d-0800.json", day)))
        }
        for foreign in ["Notizen.txt", "Tagwerk-Sicherung-2026-10-01-0800.json.bak", "Tagwerk-Vor-Wiederherstellung-2026-10-01-0800.json"] {
            try Data("keep".utf8).write(to: folder.appendingPathComponent(foreign))
        }
        sourceSettings.autoBackupEnabled = true
        try backup.chooseFolder(folder)
        backup.runAutomaticBackup()
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.filter(BackupRules.isOwnFile).count == BackupRules.keptFiles)
        #expect(names.contains("Notizen.txt") && names.contains("Tagwerk-Sicherung-2026-10-01-0800.json.bak")
                && names.contains("Tagwerk-Vor-Wiederherstellung-2026-10-01-0800.json"))
        #expect(names.contains(BackupRules.fileName(for: clock.now, calendar: calendar)) && !names.contains("Tagwerk-Sicherung-2026-10-01-0800.json"))
    }

    @Test func automaticBackup_reportsAMissingOrBrokenFolder_withoutThrowing() throws {
        sourceSettings.autoBackupEnabled = true
        sourceSettings.backupFolderBookmark = nil
        #expect(backup.runAutomaticBackupIfDue() == .failed(.noFolder))
        #expect(sourceSettings.lastBackupError == BackupService.message(for: .noFolder))
        sourceSettings.backupFolderBookmark = Data("not a bookmark".utf8)
        #expect(backup.runAutomaticBackupIfDue() == .failed(.folderUnavailable))
        #expect(sourceSettings.lastAutoBackupAt == nil)
        // A folder that went away after it was chosen.
        let folder = try makeFolder()
        try backup.chooseFolder(folder)
        try FileManager.default.removeItem(at: folder)
        #expect(backup.runAutomaticBackupIfDue() != .written(""))
        #expect(sourceSettings.lastBackupError != nil)
        backup.clearFolder()
        #expect(sourceSettings.backupFolderBookmark == nil && sourceSettings.lastBackupError == nil)
    }

    // MARK: Habit sources

    @Test func backup_roundTripsMovementSource() throws {
        source.mainContext.insert(HabitRecord(Habit(name: "Bewegung", symbol: "figure.walk", order: 5, source: .movement,
                                                    start: PlanDay(year: 2026, month: 11, day: 1)), createdAt: clock.now))
        try source.mainContext.save()
        let file = try backup.makeBackupData()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(file))
        let restored = try entities(of: target.container.mainContext, settings: target.settings, attachments: target.files).habits
        let movement = try #require(restored.first { $0.name == "Bewegung" })
        #expect(HabitSource(rawValue: movement.source) == .movement)
    }

    // MARK: Status card

    @Test func folderSummary_countsOnlyOwnFiles() throws {
        #expect(backup.folderSummary() == nil)
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        let empty = try #require(backup.folderSummary())
        #expect(empty.count == 0 && empty.bytes == 0)
        try Data(count: 1000).write(to: folder.appendingPathComponent("Tagwerk-Sicherung-2026-10-01-0800.json"))
        try Data(count: 500).write(to: folder.appendingPathComponent("Tagwerk-Sicherung-2026-10-02-0800.json"))
        for foreign in ["Notizen.txt", "Tagwerk-Sicherung-2026-10-01-0800.json.bak", "Tagwerk-Vor-Wiederherstellung-2026-10-01-0800.json"] {
            try Data(count: 9000).write(to: folder.appendingPathComponent(foreign))
        }
        let summary = try #require(backup.folderSummary())
        #expect(summary.count == 2 && summary.bytes == 1500)
        try FileManager.default.removeItem(at: folder)
        #expect(backup.folderSummary() == nil)
    }

    @Test func status_followsTheSettingsAndTheClock() throws {
        sourceSettings.autoBackupEnabled = false
        #expect(backup.status == .off)
        sourceSettings.autoBackupEnabled = true
        backup.clearFolder()
        #expect(backup.status == .folderMissing)
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        #expect(backup.status == .overdue(since: nil, days: 0))
        backup.runAutomaticBackup()
        #expect(backup.status == .backedUp(at: clock.now))
        clock.now = clock.now.addingTimeInterval(3 * 86_400)
        #expect(backup.status == .overdue(since: sourceSettings.lastAutoBackupAt, days: 3))
    }

    @Test func statusText_namesWhenAndWhatWithoutClaimingTheStorage() {
        let now = clock.now
        let earlierToday = now.addingTimeInterval(-3 * 3600)
        let title = BackupStatusText.title(.backedUp(at: earlierToday), now: now, calendar: calendar)
        #expect(title?.hasPrefix("Heute, ") == true && title?.hasSuffix("7:00") == true)
        let yesterday = BackupStatusText.title(.backedUp(at: now.addingTimeInterval(-86_400)), now: now, calendar: calendar)
        #expect(yesterday?.hasPrefix("Heute") == false && yesterday?.hasSuffix("10:00") == true)
        #expect(BackupStatusText.title(.overdue(since: now, days: 3), now: now, calendar: calendar) == "Seit 3 Tagen")
        #expect(BackupStatusText.headline(.overdue(since: nil, days: 0)) == "Noch nicht gesichert")
        let detail = BackupStatusText.detail(.backedUp(at: now), folderName: "Tagwerk", summary: (7, 41_000_000), includesPrivate: true)
        #expect(detail.contains("Automatisch nach „Tagwerk“") && detail.contains("Sicherungen: 7") && detail.contains("mit Tagebuch und Bible Study"))
        #expect(!detail.contains("iCloud"))
        #expect(BackupStatusText.detail(.failed(message: "Voll"), folderName: "Tagwerk", summary: nil, includesPrivate: true) == "Voll")
    }

    // MARK: Comparison before a restore

    @Test func currentCounts_matchInspectionOfOwnBackup() throws {
        let inspection = try backup.inspect(try backup.makeBackupData(includePrivate: true))
        let counts = backup.currentCounts()
        #expect(counts == inspection.counts)
        #expect(counts.tasks > 0 && counts.notes > 0 && counts.habits > 0 && counts.meals > 0 && counts.privateNotes > 0)
    }

    @Test func counts_privateNotesOnlyWithSwitch() throws {
        let with = try backup.inspect(try backup.makeBackupData(includePrivate: true))
        let without = try backup.inspect(try backup.makeBackupData(includePrivate: false))
        #expect(with.counts.privateNotes > 0 && without.counts.privateNotes == 0)
        // The notes of the daily routine are in both, so the "Notizen" row compares like with like.
        #expect(with.counts.notes == without.counts.notes && with.counts.tasks == without.counts.tasks)
        #expect(with.counts.notes + with.counts.privateNotes == with.notes)
    }

    @Test func comparison_fileWithoutPrivate_saysKept() throws {
        let device = backup.currentCounts()
        let without = try backup.inspect(try backup.makeBackupData(includePrivate: false))
        let rows = RestoreComparison.rows(device: device, inspection: without)
        #expect(rows.map(\.title) == ["Aufgaben", "Notizen", "Gewohnheiten", "Mahlzeiten", "Freunde", "Tagebuch, Bible Study"])
        let privateNotes = try #require(rows.last)
        #expect(privateNotes.device == device.privateNotes && privateNotes.file == nil)
        #expect(!privateNotes.hasFewerEntriesInBackup)
        #expect(rows.dropLast().allSatisfy { $0.file != nil })
        let with = try backup.inspect(try backup.makeBackupData(includePrivate: true))
        #expect(RestoreComparison.rows(device: device, inspection: with).last?.file == with.counts.privateNotes)
    }

    @Test func comparison_namesThePeopleOnBothSides() throws {
        let device = backup.currentCounts()
        let inspection = try backup.inspect(try backup.makeBackupData(includePrivate: false))
        let friends = try #require(RestoreComparison.rows(device: device, inspection: inspection).first { $0.title == "Freunde" })
        #expect(device.friends == 1 && friends.device == 1 && friends.file == 1)
        // A file written before the friends holds none: the restore replaces them, so the row says 0 and not "bleibt erhalten".
        var oldFile = inspection
        oldFile.entities.friends = []
        oldFile.entities.friendContacts = []
        let oldRow = try #require(RestoreComparison.rows(device: device, inspection: oldFile).first { $0.title == "Freunde" })
        #expect(oldRow.device == 1 && oldRow.file == 0)
    }

    @Test(arguments: [0, 7, 8, 9])
    func comparison_marksOnlySmallerBackupCounts(friendCount: Int) throws {
        var device = backup.currentCounts()
        device.friends = 8
        var inspection = try backup.inspect(try backup.makeBackupData(includePrivate: false))
        let friend = try #require(inspection.entities.friends.first)
        inspection.entities.friends = Array(repeating: friend, count: friendCount)

        let row = try #require(RestoreComparison.rows(device: device, inspection: inspection).first { $0.title == "Freunde" })
        #expect(row.device == 8 && row.file == friendCount)
        #expect(row.hasFewerEntriesInBackup == (friendCount < 8))
    }

    // MARK: Encryption

    /// A key with few iterations: the tests do not wait for the real cost of the derivation.
    private func cheapMaterial(_ password: String = "tagwerk password") -> BackupCrypto.KeyMaterial {
        let salt = Data((0..<16).map { UInt8($0 + 40) })
        return BackupCrypto.KeyMaterial(key: BackupCrypto.deriveKey(password: password, salt: salt, iterations: 1_000), salt: salt, iterations: 1_000)
    }

    @Test func studyGoalsOnlyTravelEncryptedAndOlderArchivesPreserveLocalAnswers() throws {
        let local = try makeTarget()
        let context = local.container.mainContext
        let sample = try StudyGoalBackup(StudyGoalBackupTests.sample())
        context.insert(sample.makeRecord())
        try context.save()
        let plain = try local.service.makeBackupFile().data
        for data in [plain, try local.service.makeSafetyCopyData(), try local.service.makeBackupData(includePrivate: true)] {
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("studyGoals") && !text.contains(sample.id.uuidString))
            #expect(!text.contains(sample.payload.base64EncodedString()))
        }
        let material = cheapMaterial()
        try local.service.enableEncryption(with: material)
        let file = try local.service.makeBackupFile().data
        let target = try makeTarget()
        let other = target.container.mainContext
        let incoming = try target.service.inspectFile(file, password: "tagwerk password")
        #expect(incoming.entities.studyGoals == [sample])
        #expect(try local.service.inspectFile(local.service.makeSafetyCopyData()).entities.studyGoals == [sample])
        try target.service.restore(incoming)
        try target.service.restore(incoming)
        #expect(try StudyGoalBackup.collect(in: other) == [sample])
        #expect(!target.settings.studyGoalsModuleEnabled)
        let old = try local.service.inspectFile(BackupCrypto.encrypt(plain, with: material))
        try target.service.restore(old)
        try target.service.restore(target.service.inspectFile(plain))
        #expect(try StudyGoalBackup.collect(in: other) == [sample])
        var envelope = try JSONDecoder().decode(BackupService.Envelope.self, from: plain)
        envelope.entities.studyGoals = [sample]
        let forged = try JSONEncoder().encode(envelope)
        #expect(throws: BackupService.BackupError.damaged) { try local.service.inspectFile(forged) }
        envelope.entities.studyGoals = [sample, sample]
        let duplicate = try BackupCrypto.encrypt(JSONEncoder().encode(envelope), with: material)
        #expect(throws: BackupService.BackupError.damaged) { try local.service.inspectFile(duplicate) }
        try StudyGoalBackup.replace([], in: context)
        try context.save()
        let empty = try local.service.inspectFile(local.service.makeBackupFile().data)
        #expect(empty.entities.studyGoals == [])
        let previous = try target.service.makeSafetyCopyData()
        let failing = BackupService(context: other, settings: target.settings, keyStore: .inMemory(),
                                    wakePlansRestorer: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try failing.restore(empty, recoveringFrom: previous)
        }
        #expect(try StudyGoalBackup.collect(in: other) == [sample])
        try target.service.restore(empty)
        #expect(try StudyGoalBackup.collect(in: other).isEmpty)
    }

    @Test func sleepHistoryOnlyTravelsInEncryptedFilesAndEmptyIsDifferentFromMissing() throws {
        let night = Night(start: clock.now, end: clock.now.addingTimeInterval(3600.25), snores: 5, timeZoneID: "Europe/Berlin")
        let foreign = SleepNightRecord(Night(start: night.start, end: night.end, snores: nil))
        foreign.sourceRaw = "healthKit"
        source.mainContext.insert(foreign)
        source.mainContext.insert(SleepNightRecord(night))
        try source.mainContext.save()
        let plain = try backup.makeBackupFile().data
        for data in [plain, try backup.makeSafetyCopyData(), try backup.makeBackupData(includePrivate: true)] {
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("sleepNights") && !text.contains("snores"))
            #expect(!text.contains(night.id.uuidString) && !text.contains(foreign.id.uuidString))
        }
        let material = cheapMaterial()
        try backup.enableEncryption(with: material)
        let file = try backup.makeBackupFile(includePrivate: false).data
        let inspection = try backup.inspectFile(file)
        #expect(inspection.entities.sleepNights?.map(\.night) == [night])
        #expect(inspection.counts.sleepNights == 1 && backup.currentCounts().sleepNights == 1)
        let safety = try backup.makeSafetyCopyData()
        #expect(try backup.inspectFile(safety).entities.sleepNights == inspection.entities.sleepNights)
        let decoded = try BackupCrypto.decrypt(file, key: material.key)
        #expect(!String(decoding: decoded, as: UTF8.self).contains(foreign.id.uuidString))
        #expect(throws: BackupService.BackupError.damaged) { try backup.inspectFile(decoded) }

        let target = try makeTarget()
        let context = target.container.mainContext
        let history = SleepHistoryStore(context: context)
        let localOnly = SleepNightRecord(Night(start: night.start, end: night.end, snores: 0))
        localOnly.sourceRaw = "healthKit"
        context.insert(localOnly)
        try context.save()
        try target.service.restore(try target.service.inspectFile(file, password: "tagwerk password"))
        #expect(try history.nights() == [night])
        let device = target.service.currentCounts()
        let older = try target.service.inspectFile(plain)
        let olderEncrypted = try BackupCrypto.encrypt(plain, with: material)
        let oldInspection = try target.service.inspectFile(olderEncrypted, password: "tagwerk password")
        #expect(older.entities.sleepNights == nil && oldInspection.entities.sleepNights == nil)
        try target.service.restore(oldInspection)
        #expect(try history.nights() == [night])
        #expect(RestoreComparison.rows(device: device, inspection: older).contains {
            $0.title == "Schlafverlauf" && $0.file == nil && $0.device == 1
        })
        try target.service.restore(older)
        #expect(try history.nights() == [night])

        try SleepHistoryStore(context: source.mainContext).remove([night])
        let empty = try backup.inspectFile(backup.makeBackupFile().data)
        #expect(empty.entities.sleepNights == [])
        #expect(RestoreComparison.rows(device: device, inspection: empty).contains {
            $0.title == "Schlafverlauf" && $0.file == 0 && $0.hasFewerEntriesInBackup
        })
        #expect(RestoreComparison.warnsAboutSleep(device: device, inspection: empty, encryptionEnabled: false))
        #expect(!RestoreComparison.warnsAboutSleep(device: device, inspection: older, encryptionEnabled: false))
        try target.service.restore(empty)
        #expect(try history.nights().isEmpty)
        #expect(try context.fetch(FetchDescriptor<SleepNightRecord>()).map(\.id) == [localOnly.id])
    }

    @Test func incompleteMigrationCannotWriteOrReplaceAnEncryptedSleepHistory() throws {
        let target = try makeTarget()
        let service = BackupService(context: target.container.mainContext, settings: target.settings, keyStore: .inMemory(),
                                    requireSleepHistory: { throw SleepHistoryStore.Failure.pendingMigration })
        let plain = try service.makeBackupFile().data
        #expect(try service.inspectFile(plain).entities.sleepNights == nil)
        try service.enableEncryption(with: cheapMaterial())
        #expect(throws: BackupService.BackupError.sleepHistoryUnavailable) { try service.makeBackupFile() }
        #expect(throws: BackupService.BackupError.sleepHistoryUnavailable) { try service.makeSafetyCopyData() }
        try backup.enableEncryption(with: cheapMaterial())
        let incoming = try backup.inspectFile(backup.makeBackupFile().data)
        #expect(throws: BackupService.BackupError.sleepHistoryUnavailable) { try service.restore(incoming) }
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }

    @Test func sleepIDCollisionWithForeignRecordAbortsBeforeReplacingOtherData() throws {
        let folder = try makeFolder()
        let directory = folder.appending(path: "attachments", directoryHint: .isDirectory)
        defer { unlockDirectory(directory); try? FileManager.default.removeItem(at: folder) }
        let target = try makeTargetWithAttachment(directory: directory)
        let context = target.container.mainContext
        let attachment = try #require(target.files.records().first).persistentModelID
        let task = try #require(context.fetch(FetchDescriptor<LocalTask>()).first)
        let taskID = task.persistentModelID
        // Study goals are staged for deletion before the sleep identity check runs.
        let goal = try StudyGoalBackup(StudyGoalBackupTests.sample())
        context.insert(goal.makeRecord())
        let night = Night(start: clock.now, end: clock.now.addingTimeInterval(120), snores: nil)
        let local = SleepNightRecord(night)
        local.sourceRaw = "healthKit"
        context.insert(local)
        try context.save()
        try SleepHistoryStore(context: source.mainContext).insert([night])
        try backup.enableEncryption(with: cheapMaterial())
        let incoming = try backup.inspectFile(backup.makeBackupFile().data)
        try #require(incoming.entities.studyGoals == [])
        var reachedReplacement = false
        let service = BackupService(context: context, settings: target.settings, attachments: target.files,
                                    keyStore: .inMemory(), safetyCopyDirectory: folder.appending(path: "safety"),
                                    wakePlansRestorer: { _ in reachedReplacement = true },
                                    afterRestore: { reachedReplacement = true })
        task.title = "Pending edit"
        try lockDirectory(directory)
        let result = BackupSettingsView.performRestore(incoming, service: service)
        #expect(result == .stopped(BackupService.message(for: .restoreNotStarted)))
        #expect(!reachedReplacement)
        #expect(service.safetyCopies().count == 1)
        #expect(!context.hasChanges)
        let reopened = ModelContext(target.container)
        #expect(try reopened.fetch(FetchDescriptor<LocalTask>()).map(\.persistentModelID) == [taskID])
        #expect(try reopened.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Pending edit"])
        #expect(try reopened.fetch(FetchDescriptor<NoteAttachmentRecord>()).map(\.persistentModelID) == [attachment])
        #expect(try Data(contentsOf: target.oldFile) == Data(repeating: 5, count: 64))
        #expect(try StudyGoalBackup.collect(in: reopened) == [goal])
        #expect(try reopened.fetch(FetchDescriptor<SleepNightRecord>()).map(\.sourceRaw) == ["healthKit"])
        #expect(target.settings.goalKilocalories == 1234)
    }

    @Test func invalidSleepPayloadsCannotReachRestore() throws {
        let material = cheapMaterial()
        try backup.enableEncryption(with: material)
        let night = Night(start: clock.now, end: clock.now.addingTimeInterval(120), snores: nil)
        let record = SleepNightRecord(night)
        let value = SleepNightBackup(record)
        record.sourceRaw = "healthKit"
        let foreign = SleepNightBackup(record)
        let invalid = SleepNightBackup(SleepNightRecord(Night(start: night.end, end: night.start, snores: nil)))
        let data = try backup.makeBackupData()
        var envelope = try JSONDecoder().decode(BackupService.Envelope.self, from: data)
        for values in [[value, value], [foreign], [invalid]] {
            envelope.entities.sleepNights = values
            let bytes = try BackupCrypto.encrypt(JSONEncoder().encode(envelope), with: material)
            #expect(throws: BackupService.BackupError.damaged) { try backup.inspectFile(bytes) }
        }
    }

    @Test(arguments: [true, false])
    func failureAfterReplacingSleepRestoresPreviousHistoryEvenWithPlainSafetyCopy(encrypted: Bool) throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        let history = SleepHistoryStore(context: context)
        let previous = Night(start: clock.now, end: clock.now.addingTimeInterval(1000), snores: 2)
        let shorter = try #require(previous.shortened(to: clock.now.addingTimeInterval(900)))
        try history.insert([previous])
        try SleepHistoryStore(context: source.mainContext).insert([shorter])
        try backup.enableEncryption(with: cheapMaterial())
        let incoming = try backup.inspectFile(backup.makeBackupFile().data)
        var reachedAlarmRestore = false
        let service = BackupService(context: context, settings: target.settings, keyStore: .inMemory(),
                                    wakePlansRestorer: { _ in
            reachedAlarmRestore = true
            #expect(try history.nights() == [shorter])
            throw CocoaError(.fileWriteOutOfSpace)
        })
        if encrypted { try service.enableEncryption(with: cheapMaterial()) }
        let safety = try service.makeSafetyCopyData()
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try service.restore(incoming, recoveringFrom: safety)
        }
        #expect(reachedAlarmRestore)
        #expect(try history.nights() == [previous])
    }

    @Test func encryptedBackup_restoresWithDeviceKey() throws {
        try backup.enableEncryption(with: cheapMaterial())
        let file = try backup.makeBackupFile()
        #expect(file.fileName.hasSuffix(".tagwerk") && BackupCrypto.isEncrypted(file.data))
        #expect(file.data.range(of: Data("Quellen sichten".utf8)) == nil)
        let inspection = try backup.inspectFile(file.data)
        #expect(inspection.tasks == backup.currentCounts().tasks)
        let target = try makeTarget()
        try target.service.enableEncryption(with: cheapMaterial())
        try target.service.restore(try target.service.inspectFile(file.data))
        #expect(try entities(of: target.container.mainContext, settings: target.settings, attachments: target.files).localTasks.map(\.title) == ["Quellen sichten"])
    }

    @Test func encryptedBackup_onOtherDevice_needsPassword() throws {
        try backup.enableEncryption(with: cheapMaterial("tagwerk password"))
        let file = try backup.makeBackupFile().data
        let target = try makeTarget()
        #expect(throws: BackupService.BackupError.passwordRequired) { try target.service.inspectFile(file) }
        #expect(throws: BackupService.BackupError.passwordRequired) { try target.service.inspectFile(file, password: "") }
        let inspection = try target.service.inspectFile(file, password: "tagwerk password")
        try target.service.restore(inspection)
        #expect(try entities(of: target.container.mainContext, settings: target.settings, attachments: target.files).localTasks.map(\.title) == ["Quellen sichten"])
        // The target never learned the password: its Keychain stays empty.
        #expect(!target.service.hasKey)
    }

    @Test func wrongPassword_changesNothing() throws {
        try backup.enableEncryption(with: cheapMaterial("tagwerk password"))
        let file = try backup.makeBackupFile().data
        let target = try makeTarget()
        let before = try canonical(entities(of: target.container.mainContext, settings: target.settings))
        #expect(throws: BackupService.BackupError.wrongPassword) { try target.service.inspectFile(file, password: "another password") }
        #expect(try canonical(entities(of: target.container.mainContext, settings: target.settings)) == before)
        #expect(BackupService.message(for: .wrongPassword).contains("nichts geändert"))
        // Corruption has its own message and ends password entry.
        var damaged = file
        damaged[damaged.count - 20] ^= 0x01
        #expect(throws: BackupService.BackupError.damaged) { try target.service.inspectFile(damaged, password: "tagwerk password") }
        #expect(BackupService.message(for: .damaged) != BackupService.message(for: .unreadable))
        #expect(try canonical(entities(of: target.container.mainContext, settings: target.settings)) == before)
    }

    @Test func typedPassword_reportsDamageAfterRetry() async throws {
        try backup.enableEncryption(with: cheapMaterial("tagwerk password"))
        var file = try backup.makeBackupFile().data
        file[file.count - 1] ^= 0x01
        let target = try makeTarget()
        await #expect(throws: BackupService.BackupError.wrongPassword) { try await target.service.inspectFile(file, typedPassword: "wrong password") }
        await #expect(throws: BackupService.BackupError.damaged) { try await target.service.inspectFile(file, typedPassword: "tagwerk password") }
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }

    @Test func typedPassword_retryOnlyInspectsUntilConfirmed() async throws {
        try backup.enableEncryption(with: cheapMaterial("tagwerk password"))
        let file = try backup.makeBackupFile().data
        let target = try makeTarget()
        let before = try canonical(entities(of: target.container.mainContext, settings: target.settings))
        await #expect(throws: BackupService.BackupError.passwordRequired) { try await target.service.inspectFile(file, typedPassword: "") }
        await #expect(throws: BackupService.BackupError.wrongPassword) { try await target.service.inspectFile(file, typedPassword: "wrong password") }
        let inspection = try await target.service.inspectFile(file, typedPassword: "tagwerk password")
        #expect(inspection.tasks == 1)
        #expect(try canonical(entities(of: target.container.mainContext, settings: target.settings)) == before)
        #expect(!target.service.hasKey)
    }

    @Test func plainBackup_stillRestores() throws {
        let file = try backup.makeBackupFile()
        #expect(file.fileName.hasSuffix(".json") && !BackupCrypto.isEncrypted(file.data))
        let target = try makeTarget()
        try target.service.enableEncryption(with: cheapMaterial())
        // Encryption on in the target does not stop it from reading an older plain file.
        let inspection = try target.service.inspectFile(file.data)
        try target.service.restore(inspection)
        #expect(try entities(of: target.container.mainContext, settings: target.settings, attachments: target.files).localTasks.count == 1)
    }

    @Test func autoBackup_withoutKey_writesNothingAndReports() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        sourceSettings.autoBackupEnabled = true
        sourceSettings.backupEncryptionEnabled = true
        #expect(!backup.hasKey)
        #expect(backup.runAutomaticBackup() == .failed(.keyMissing))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        #expect(sourceSettings.lastBackupError == BackupService.message(for: .keyMissing))
        #expect(backup.status == .failed(message: BackupService.message(for: .keyMissing)))
        #expect(throws: BackupService.BackupError.keyMissing) { try backup.makeBackupFile() }
        // Setting the password again clears the message and the next run writes an encrypted file.
        try backup.enableEncryption(with: cheapMaterial())
        #expect(sourceSettings.lastBackupError == nil)
        guard case .written(let name) = backup.runAutomaticBackup() else { Issue.record("expected a written backup"); return }
        #expect(name.hasSuffix(".tagwerk"))
        let written = try Data(contentsOf: folder.appendingPathComponent(name))
        #expect(BackupCrypto.isEncrypted(written))
    }

    @Test func autoBackup_keepsSevenFilesAcrossBothExtensions() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for day in 1...5 { try Data("old".utf8).write(to: folder.appendingPathComponent(String(format: "Tagwerk-Sicherung-2026-10-%02d-0800.json", day))) }
        for day in 6...9 { try Data("old".utf8).write(to: folder.appendingPathComponent(String(format: "Tagwerk-Sicherung-2026-10-%02d-0800.tagwerk", day))) }
        try backup.enableEncryption(with: cheapMaterial())
        try backup.chooseFolder(folder)
        backup.runAutomaticBackup()
        let own = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter(BackupRules.isOwnFile)
        #expect(own.count == BackupRules.keptFiles)
        #expect(own.contains(BackupRules.fileName(for: clock.now, calendar: calendar, encrypted: true)))
    }

    @Test func safetyCopy_isEncryptedWhenEnabled() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try backup.enableEncryption(with: cheapMaterial())
        let url = try backup.writeSafetyCopy(into: directory)
        #expect(url.pathExtension == "tagwerk" && !BackupRules.isOwnFile(url.lastPathComponent))
        let data = try Data(contentsOf: url)
        #expect(BackupCrypto.isEncrypted(data))
        let inspection = try backup.inspectFile(data)
        #expect(inspection.header.includesPrivateNotes && inspection.entities.bibleStudySessions.count == 1)
        // Without the key the copy is not written in plain text either.
        try backup.disableEncryption()
        sourceSettings.backupEncryptionEnabled = true
        #expect(throws: BackupService.BackupError.keyMissing) { try backup.writeSafetyCopy(into: directory) }
    }

    @Test func settingsBackup_doesNotCarryEncryptionSwitch() throws {
        try backup.enableEncryption(with: cheapMaterial())
        sourceSettings.backupPlainHintShown = true
        let file = try backup.makeBackupFile().data
        let target = try makeTarget()
        let inspection = try target.service.inspectFile(file, password: "tagwerk password")
        try target.service.restore(inspection)
        #expect(!target.settings.backupEncryptionEnabled && !target.settings.backupPlainHintShown)
        let json = String(decoding: try backup.makeBackupData(), as: UTF8.self)
        #expect(!json.contains("backupEncryptionEnabled") && !json.contains("backupPlainHintShown"))
    }

    @Test func disableEncryption_removesTheKeyAndWritesPlainAgain() throws {
        try backup.enableEncryption(with: cheapMaterial())
        #expect(backup.hasKey && sourceSettings.backupEncryptionEnabled)
        try backup.disableEncryption()
        #expect(!backup.hasKey && !sourceSettings.backupEncryptionEnabled)
        let file = try backup.makeBackupFile()
        #expect(file.fileName.hasSuffix(".json") && !BackupCrypto.isEncrypted(file.data))
    }

    // MARK: Safety copies in the backup folder

    @Test func safetyCopy_withAFolder_isHiddenInIt_andNoOwnFile() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: sourceSafetyDirectory) }
        try backup.chooseFolder(folder)
        #expect(backup.safetyCopiesAreInBackupFolder)
        let data = try backup.saveSafetyCopy()
        let hidden = folder.appendingPathComponent(SafetyCopyStore.hiddenFolderName)
        let inHidden = try FileManager.default.contentsOfDirectory(atPath: hidden.path)
        #expect(inHidden.count == 1 && BackupRules.isSafetyCopy(inHidden[0]))
        #expect(!FileManager.default.fileExists(atPath: sourceSafetyDirectory.path))
        // The listing of the page and the daily clean-up of the folder see no safety copy among the own files.
        #expect(try #require(backup.folderSummary()).count == 0)
        let copies = backup.safetyCopies()
        #expect(copies.count == 1 && copies[0].isInBackupFolder)
        #expect(try backup.safetyCopyData(copies[0]) == data)
        // What the copy holds is everything, journal and Bible Study included.
        sourceSettings.backupIncludesPrivateNotes = false
        let inspection = try backup.inspectFile(try backup.safetyCopyData(copies[0]))
        #expect(inspection.header.includesPrivateNotes)
        try backup.deleteSafetyCopy(copies[0])
        #expect(backup.safetyCopies().isEmpty)
    }

    @Test func safetyCopy_deleteRetriesAfterReconnectionWithoutAdoptingOrPruning() throws {
        let folder = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: sourceSafetyDirectory)
        }
        try backup.chooseFolder(folder)
        _ = try backup.saveSafetyCopy()
        let selected = try #require(backup.safetyCopies().first)
        backup.clearFolder()
        for _ in 1...4 { _ = try backup.saveSafetyCopy() }
        let offline = backup.safetyCopies()
        #expect(throws: (any Error).self) { try backup.deleteSafetyCopy(selected) }
        #expect(backup.safetyCopies() == offline)

        try backup.chooseFolder(folder)
        try backup.deleteSafetyCopy(selected)
        let hidden = folder.appendingPathComponent(SafetyCopyStore.hiddenFolderName)
        #expect(try FileManager.default.contentsOfDirectory(atPath: hidden.path).isEmpty)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: sourceSafetyDirectory.path)
        #expect(remaining.sorted() == offline.map(\.id).sorted())
    }

    @Test func safetyCopy_twoRestoresInOneMinute_surviveFolderReconnection() throws {
        let folder = try makeFolder()
        let directory = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: sourceDirectory)
        }
        let target = try makeTarget(directory: directory)
        let service = target.service
        target.settings.goalKilocalories = 1800
        try service.chooseFolder(folder)
        let incoming = try service.inspect(backup.makeBackupData(includePrivate: true))
        let first = try service.saveSafetyCopy()
        try service.restore(incoming, recoveringFrom: first)
        #expect(target.settings.goalKilocalories == 2100)

        service.clearFolder()
        let previous = try service.inspectFile(first)
        let second = try service.saveSafetyCopy()
        try service.restore(previous, recoveringFrom: second)
        #expect(target.settings.goalKilocalories == 1800)

        try service.chooseFolder(folder)
        let copies = service.safetyCopies()
        try #require(copies.count == 2)
        #expect(try service.safetyCopyData(copies[0]) == second)
        #expect(try service.safetyCopyData(copies[1]) == first)
        try service.deleteSafetyCopy(copies[0])
        #expect(service.safetyCopies() == [copies[1]])
        #expect(try service.inspectFile(service.safetyCopyData(copies[1])).entities.settings?.goalKilocalories == 1800)
    }

    @Test func safetyCopy_withoutAFolder_staysOnThisPhone() throws {
        defer { try? FileManager.default.removeItem(at: sourceSafetyDirectory) }
        backup.clearFolder()
        #expect(!backup.safetyCopiesAreInBackupFolder)
        _ = try backup.saveSafetyCopy()
        #expect(try FileManager.default.contentsOfDirectory(atPath: sourceSafetyDirectory.path).count == 1)
        #expect(backup.safetyCopies().count == 1 && backup.safetyCopies()[0].isInBackupFolder == false)
    }

    @Test func safetyCopy_oldVisibleCopies_moveIntoTheBackupFolder() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: sourceSafetyDirectory) }
        backup.clearFolder()
        let legacy = BackupRules.safetyCopyName(for: clock.now.addingTimeInterval(-86_400), calendar: calendar)
        try FileManager.default.createDirectory(at: sourceSafetyDirectory, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: sourceSafetyDirectory.appendingPathComponent(legacy))
        #expect(backup.safetyCopies().map(\.id) == [legacy])
        try backup.chooseFolder(folder)
        let moved = backup.safetyCopies()
        #expect(moved.map(\.id) == [legacy] && moved[0].isInBackupFolder)
        #expect(!FileManager.default.fileExists(atPath: sourceSafetyDirectory.path))
    }

    @Test func safetyCopy_withoutAFolder_isNeverDeleted() throws {
        defer { try? FileManager.default.removeItem(at: sourceSafetyDirectory) }
        backup.clearFolder()
        for _ in 1...5 {
            _ = try backup.saveSafetyCopy()
            clock.now = clock.now.addingTimeInterval(3600)
        }
        clock.now = clock.now.addingTimeInterval(90 * 86_400)
        #expect(backup.safetyCopies().count == 5)
    }

    @Test func safetyCopy_keepsTheNewestThree() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.chooseFolder(folder)
        for _ in 1...5 {
            _ = try backup.saveSafetyCopy()
            clock.now = clock.now.addingTimeInterval(3600)
        }
        #expect(backup.safetyCopies().count == BackupRules.keptSafetyCopies)
    }

    // MARK: Default reminder for time blocks (KE3b)

    @Test func backup_keepsTheTimeBlockDefault() throws {
        var defaults = ReminderDefaults.legacy(leadTimeMinutes: 90)
        defaults.set([.before(amount: 15, unit: .minutes)], for: .timeBlock, isAllDay: false)
        sourceSettings.reminderDefaultsData = defaults.encoded()
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        #expect(target.settings.reminderDefaults.offsets(for: .timeBlock, isAllDay: false) == [.before(amount: 15, unit: .minutes)])
        #expect(target.settings.reminderDefaults == defaults)
    }

    @Test func restore_backupWithoutTimeBlock_hasNone() throws {
        // The stored defaults of a backup from before the kind existed have no key "timeBlock".
        let former = Data("""
        {"allDay":{"deadline":[{"at":{"daysBefore":1,"hour":18,"minute":0}}]},\
        "timed":{"deadline":[{"before":{"amount":2,"unit":"hours"}}],"event":[]}}
        """.utf8)
        #expect(!String(decoding: former, as: UTF8.self).contains("timeBlock"))
        sourceSettings.reminderDefaultsData = former
        let target = try makeTarget()
        try target.service.restore(try target.service.inspect(try backup.makeBackupData()))
        #expect(target.settings.reminderDefaults.offsets(for: .timeBlock, isAllDay: false).isEmpty)
        #expect(target.settings.reminderDefaults.offsets(for: .deadline, isAllDay: false) == [.before(amount: 2, unit: .hours)])
    }

    @Test func quietHoursAndTravelSettings_roundTripAndPreserveLegacyRestore() throws {
        sourceSettings.quietHoursEnabled = true
        sourceSettings.quietHoursStartsAtBedtime = false
        sourceSettings.quietStartMinutes = 1320
        sourceSettings.quietEndMinutes = 390
        sourceSettings.travelTimeEnabled = false
        sourceSettings.homeAddress = "Musterstraße 1"
        sourceSettings.homeLatitude = 48.7758
        sourceSettings.homeLongitude = 9.1829
        sourceSettings.travelTransportRaw = "transit"
        sourceSettings.travelShowsReturn = true

        let target = try makeTarget()
        let encoded = try backup.makeBackupData()
        try target.service.restore(try target.service.inspectFile(encoded))
        #expect(target.settings.quietHoursEnabled == true)
        #expect(target.settings.quietHoursStartsAtBedtime == false)
        #expect(target.settings.quietStartMinutes == 1320)
        #expect(target.settings.quietEndMinutes == 390)
        #expect(target.settings.travelTimeEnabled == false)
        #expect(target.settings.homeAddress == "Musterstraße 1")
        #expect(target.settings.homeLatitude == 48.7758)
        #expect(target.settings.homeLongitude == 9.1829)
        #expect(target.settings.travelTransportRaw == "transit")
        #expect(target.settings.travelShowsReturn == true)

        // Older backups without these keys leave the device's address untouched.
        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        var settings = try #require(entities["settings"] as? [String: Any])
        for key in ["quietHoursEnabled", "quietHoursStartsAtBedtime", "quietStartMinutes", "quietEndMinutes",
                    "travelTimeEnabled", "homeAddress", "homeLatitude", "homeLongitude", "travelTransportRaw", "travelShowsReturn"] {
            settings.removeValue(forKey: key)
        }
        entities["settings"] = settings
        object["entities"] = entities
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        try target.service.restore(try target.service.inspectFile(legacyData))
        #expect(target.settings.homeAddress == "Musterstraße 1")
        #expect(target.settings.homeLatitude == 48.7758)

        // Clearing home address on source clears target on restore from a newer backup.
        sourceSettings.homeAddress = nil
        sourceSettings.homeLatitude = nil
        sourceSettings.homeLongitude = nil
        try target.service.restore(try target.service.inspectFile(try backup.makeBackupData()))
        #expect(target.settings.homeAddress == nil)
        #expect(target.settings.homeLatitude == nil)
        #expect(target.settings.homeLongitude == nil)
    }

    @Test func privateSubfolderNotesAndAttachments_excludedFromDefaultBackup_dreamLogKept() throws {
        let context = source.mainContext
        let beforeCounts = backup.currentCounts()
        let folders = try context.fetch(FetchDescriptor<NoteFolderRecord>())
        let journal = try #require(folders.first { $0.role == .journal })
        let dream = try #require(folders.first { $0.role == .dreamLog })
        let subfolder = NoteFolderRecord(name: "Unterordner", parentID: journal.id, now: clock.now)
        context.insert(subfolder)

        let secretSubNote = NoteRecord(text: "Im Unterordner", kind: .free, now: clock.now)
        secretSubNote.folderID = subfolder.id
        context.insert(secretSubNote)
        let secretAttachment = try sourceFiles.addData(Data([1, 2, 3, 4]), fileName: "geheim.png", type: .png, role: .drawing,
                                                       to: secretSubNote.id)
        let dreamNote = try #require(try context.fetch(FetchDescriptor<NoteRecord>()).first { $0.kind == .dream })
        dreamNote.folderID = dream.id
        try context.save()

        sourceSettings.backupIncludesPrivateNotes = false
        let counts = backup.currentCounts()
        #expect(counts.privateNotes == beforeCounts.privateNotes + 1)

        let defaultInspection = try backup.inspectFile(try backup.makeBackupData(includePrivate: false))
        #expect(!defaultInspection.entities.noteFolders.contains { $0.id == subfolder.id })
        #expect(!defaultInspection.entities.notes.contains { $0.id == secretSubNote.id })
        #expect(!defaultInspection.entities.noteAttachments.contains { $0.id == secretAttachment.id })
        #expect(defaultInspection.entities.noteFolders.contains { $0.id == dream.id })
        #expect(defaultInspection.entities.notes.contains { $0.id == dreamNote.id })

        let fullInspection = try backup.inspectFile(try backup.makeBackupData(includePrivate: true))
        #expect(fullInspection.counts.privateNotes == beforeCounts.privateNotes + 1)
        #expect(fullInspection.entities.notes.contains { $0.id == secretSubNote.id })
        #expect(fullInspection.entities.noteAttachments.contains { $0.id == secretAttachment.id })

        // A non-private restore onto source preserves the private subfolder, note, and attachment.
        let emptyTarget = try makeTarget()
        let emptyDefault = try backup.inspectFile(try emptyTarget.service.makeBackupData(includePrivate: false))
        try backup.restore(emptyDefault)
        let remainingFolders = try context.fetch(FetchDescriptor<NoteFolderRecord>())
        let remainingNotes = try context.fetch(FetchDescriptor<NoteRecord>())
        #expect(remainingFolders.contains { $0.id == subfolder.id })
        #expect(remainingNotes.contains { $0.id == secretSubNote.id })
        #expect(sourceFiles.record(id: secretAttachment.id) != nil)
    }

    @Test(arguments: [true, false])
    func unreadableWakeStoreStopsExportsAndRestoreBeforeReplacement(encrypted: Bool) throws {
        let directory = try makeFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "wake-plans.json")
        let system = WakeTestScheduler()
        // A missing file on first launch is a valid empty schedule.
        #expect(try WakeStore(file: file, system: system).plansForBackup().isEmpty)
        let corrupt = Data([0])
        try corrupt.write(to: file)
        let store = WakeStore(file: file, system: system)
        let target = try makeTargetWithAttachment(directory: directory.appending(path: "attachments"))
        let context = target.container.mainContext
        let prior = try target.service.makeSafetyCopyData()
        var reachedReplacement = false
        let service = BackupService(context: context, settings: target.settings, attachments: target.files,
                                    keyStore: .inMemory(), safetyCopyDirectory: directory.appending(path: "safety"),
                                    wakePlansProvider: { try store.plansForBackup() },
                                    wakePlansRestorer: { _ in reachedReplacement = true },
                                    afterRestore: { reachedReplacement = true })
        if encrypted { try service.enableEncryption(with: cheapMaterial()) }
        let incoming = try backup.inspect(backup.makeBackupData())
        let failure = BackupService.BackupError.wakePlansUnavailable
        #expect(throws: failure) { try service.makeBackupData() }
        #expect(throws: failure) { try service.makeBackupFile() }
        #expect(throws: failure) { try service.makeSafetyCopyData() }
        #expect(throws: failure) { try service.restore(incoming) }
        #expect(throws: failure) { try service.restore(incoming, recoveringFrom: prior) }
        #expect(BackupSettingsView.performRestore(incoming, service: service) == .stopped(BackupService.message(for: failure)))
        #expect(!reachedReplacement)
        #expect(service.safetyCopies().isEmpty)
        #expect(try context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Nur auf dem Ziel"])
        #expect(try Data(contentsOf: target.oldFile) == Data(repeating: 5, count: 64))
        #expect(try Data(contentsOf: file) == corrupt)
        #expect(system.writes.isEmpty && system.cancellations.isEmpty)
    }

    @Test func failedAlarmWriteKeepsTheOriginalTicketAndRollsBackOtherDataBeforeRetry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { unlockDirectory(directory); try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "wake-plans.json")
        let system = WakeTestScheduler()
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2027, month: 4, day: 19, hour: 5)))
        let store = WakeStore(file: file, system: system, clock: { now })
        let original = WakePlan(time: 360, date: now)
        let replacement = WakePlan(time: 420, date: now)
        try #require(await store.save(original))
        let ticket = try #require(system.writes.first)
        let originalBytes = try Data(contentsOf: file)
        let target = try makeTarget(directory: directory)
        let context = target.container.mainContext
        var attempts = 0
        let service = BackupService(context: context, settings: target.settings, keyStore: .inMemory(),
                                    safetyCopyDirectory: directory.appending(path: "safety"),
                                    wakePlansProvider: { try store.plansForBackup() },
                                    wakePlansRestorer: { plans in
                                        attempts += 1
                                        try store.restorePlans(plans)
                                    })
        var incoming = try service.inspect(try service.makeBackupData())
        incoming.entities.wakePlans = [replacement]
        context.insert(LocalTask(title: "Only on this device"))
        try context.save()
        target.settings.shoppingItemsLanguage = "en"
        try context.save()
        let originalAnswer = target.settings.voiceAnswerLanguage
        let safetyCopy = try service.makeSafetyCopyData()

        // The atomic replacement needs to create a file next to the still readable original.
        try lockDirectory(directory)
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try service.restore(incoming, recoveringFrom: safetyCopy)
        }
        #expect(attempts == 1)
        #expect(store.error != nil)
        #expect(store.plans == [original])
        #expect(try Data(contentsOf: file) == originalBytes)
        #expect(try context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Only on this device"])
        #expect(system.cancellations.isEmpty)
        #expect(system.writes == [ticket])
        #expect(Set(system.live.keys) == [ticket.id])

        #expect(target.settings.voiceAnswerLanguage == originalAnswer)
        #expect(target.settings.shoppingItemsLanguage == "en")
        unlockDirectory(directory)
        try service.restore(incoming, recoveringFrom: safetyCopy)
        #expect(attempts == 2)
        #expect(try context.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        #expect(store.error == nil)
        #expect(store.plans == [replacement])
        #expect(system.cancellations == [ticket.id])
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while store.lastVerified == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.lastVerified == now)
        let newTicket = try #require(system.writes.last)
        #expect(newTicket.owner == replacement.id)
        #expect(Set(system.live.keys) == [newTicket.id])
        let reopened = WakeStore(file: file, system: system, clock: { now })
        #expect(reopened.plans == [replacement])
        await reopened.restoreSeries()
        #expect(system.writes == [ticket, newTicket])
    }

    @Test func wakePlansRoundTripThroughLocalBackupAndLegacyFilesPreserveAlarms() throws {
        let context = source.mainContext
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let plan = WakePlan(title: "Arbeit", enabled: true, time: 6 * 60 + 45)
        var restoredPlans: [WakePlan]?
        let backup = BackupService(context: context, settings: sourceSettings, attachments: sourceFiles, keyStore: .inMemory(),
                                   safetyCopyDirectory: directory.appending(path: "safety"),
                                   wakePlansProvider: { [plan] },
                                   wakePlansRestorer: { restoredPlans = $0 })
        let data = try backup.makeBackupData(includePrivate: false)
        let inspection = try backup.inspectFile(data)
        #expect(inspection.entities.wakePlans == [plan])

        try backup.restore(inspection)
        #expect(restoredPlans == [plan])

        // Legacy backup JSON without `wakePlans` leaves existing alarms untouched.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entities = try #require(object["entities"] as? [String: Any])
        entities["wakePlans"] = nil
        object["entities"] = entities
        let legacyInspection = try backup.inspectFile(JSONSerialization.data(withJSONObject: object))
        #expect(legacyInspection.entities.wakePlans == nil)
        restoredPlans = nil
        try backup.restore(legacyInspection)
        #expect(restoredPlans == nil)
    }

    @Test func safetyCopyStoreAdoptsLegacyDocumentsFolderIntoApplicationSupport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let legacy = directory.appendingPathComponent("Documents/Sicherungen", isDirectory: true)
        let appSupport = directory.appendingPathComponent("ApplicationSupport/Sicherheitskopien", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let name = BackupRules.safetyCopyName(for: now, calendar: .tagwerk, encrypted: false)
        let payload = Data("{\"test\":true}".utf8)
        try payload.write(to: legacy.appendingPathComponent(name))

        let store = SafetyCopyStore(localDirectory: appSupport, hiddenDirectory: nil, now: { now }, calendar: .tagwerk)
        store.adoptLegacyCopies(from: legacy)

        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        let copies = store.list()
        #expect(copies.map(\.id) == [name])
        #expect(try store.data(of: copies[0]) == payload)
    }
}

extension BackupTests {
    private func samplePlaybook() -> PlaybookTemplate {
        PlaybookTemplate(title: "Synthetic launch", steps: [
            PlaybookStep(title: "Review", offsetDays: -4, movesToPreviousWorkday: true, estimateMinutes: 45,
                         load: .high, priority: .p2, source: .jira, checklist: ["One", "Two"], note: "Synthetic detail"),
            PlaybookStep(title: "Review", offsetDays: 2, source: .github)
        ], holidays: [PlanDay(year: 2028, month: 2, day: 29), PlanDay(year: 2027, month: 1, day: 1)])
    }

    @Test func playbooksTravelOnlyInEncryptedBackupsAndPreserveOrderedSteps() throws {
        let store = PlaybookStore(container: source)
        let template = samplePlaybook()
        try store.save(template)
        let plain = try backup.makeBackupFile().data
        for data in [plain, try backup.makeBackupData(includePrivate: true), try backup.makeSafetyCopyData()] {
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("playbooks") && !text.contains(template.id.uuidString))
            #expect(!text.contains(template.title) && !text.contains("Synthetic detail"))
        }
        let material = cheapMaterial()
        try backup.enableEncryption(with: material)
        let file = try backup.makeBackupFile(includePrivate: false).data
        #expect(BackupCrypto.isEncrypted(file))
        let target = try makeTarget()
        let restored = PlaybookStore(container: target.container)
        let inspection = try target.service.inspectFile(file, password: "tagwerk password")
        #expect(inspection.counts.playbooks == 1 && backup.currentCounts().playbooks == 1)
        let safety = try backup.inspectFile(backup.makeSafetyCopyData())
        #expect(try safety.entities.playbooks?.first?.makeRecord().template() == template)
        try target.service.restore(inspection)
        #expect(try restored.templates() == [template])

        let device = target.service.currentCounts()
        let legacy = try BackupCrypto.encrypt(plain, with: material)
        for data in [legacy, plain] {
            let old = try target.service.inspectFile(data, password: "tagwerk password")
            #expect(old.entities.playbooks == nil)
            #expect(RestoreComparison.rows(device: device, inspection: old).contains {
                $0.title == "Playbooks" && $0.file == nil && $0.device == 1
            })
            #expect(!RestoreComparison.warnsAboutPlaybooks(device: device, inspection: old, encryptionEnabled: false))
            try target.service.restore(old)
            #expect(try restored.templates() == [template])
        }

        try store.delete(template)
        let empty = try backup.inspectFile(backup.makeBackupFile().data)
        #expect(empty.entities.playbooks == [])
        #expect(RestoreComparison.rows(device: device, inspection: empty).contains {
            $0.title == "Playbooks" && $0.file == 0 && $0.hasFewerEntriesInBackup
        })
        #expect(RestoreComparison.warnsAboutPlaybooks(device: device, inspection: empty, encryptionEnabled: false))
        #expect(!RestoreComparison.warnsAboutPlaybooks(device: device, inspection: empty, encryptionEnabled: true))
        try target.service.restore(empty)
        #expect(try restored.templates().isEmpty)
    }

    @Test func playbookTransferIsTypedAndDoesNotTruncateTemplatesWithEqualTitles() throws {
        let templates = (0..<128).map { _ in samplePlaybook() }
        for template in templates {
            var fields = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(template)) as? [String: Any])
            fields["deviceToken"] = "synthetic-device-only"
            fields["accountID"] = "synthetic-device-only"
            fields["targetEvent"] = "synthetic-device-only"
            let payload = try JSONSerialization.data(withJSONObject: fields)
            source.mainContext.insert(PlaybookRecord(id: template.id, payload: payload))
        }
        try source.mainContext.save()
        let material = cheapMaterial()
        try backup.enableEncryption(with: material)
        let file = try backup.makeBackupFile().data
        let decoded = try BackupCrypto.decrypt(file, key: material.key)
        #expect(!String(decoding: decoded, as: UTF8.self).contains("synthetic-device-only"))
        let target = try makeTarget()
        try target.service.restore(backup.inspectFile(file))
        let actual = try PlaybookStore(container: target.container).templates()
        #expect(actual == templates.sorted { $0.id.uuidString < $1.id.uuidString })
    }

    @Test func malformedPlaybooksAndPlainInjectionFailBeforeRestore() throws {
        let material = cheapMaterial()
        let template = samplePlaybook()
        try PlaybookStore(container: source).save(template)
        try backup.enableEncryption(with: material)
        let encrypted = try backup.makeBackupFile().data
        let plain = try BackupCrypto.decrypt(encrypted, key: material.key)
        var file = try #require(try JSONSerialization.jsonObject(with: plain) as? [String: Any])
        var entities = try #require(file["entities"] as? [String: Any])
        entities["sleepNights"] = nil
        file["entities"] = entities
        let injected = try JSONSerialization.data(withJSONObject: file)
        #expect(throws: BackupService.BackupError.damaged) { try backup.inspectFile(injected) }

        let rows = try #require(entities["playbooks"] as? [[String: Any]])
        let row = try #require(rows.first)
        var fields = try #require(row["template"] as? [String: Any])
        var future = row
        future["version"] = 2
        let steps = try #require(fields["steps"] as? [[String: Any]])
        fields["steps"] = steps + steps
        var duplicatedSteps = row
        duplicatedSteps["template"] = fields
        fields["steps"] = steps
        fields["holidays"] = [["year": 2027, "month": 2, "day": 29]]
        var invalidDate = row
        invalidDate["template"] = fields
        let invalid: [Any] = [NSNull(), [row, row], [duplicatedSteps], [invalidDate], [future]]
        for value in invalid {
            entities["playbooks"] = value
            file["entities"] = entities
            let bytes = try BackupCrypto.encrypt(JSONSerialization.data(withJSONObject: file), with: material)
            #expect(throws: BackupService.BackupError.damaged) { try backup.inspectFile(bytes) }
        }
        let target = try makeTarget()
        target.container.mainContext.insert(PlaybookRecord(id: UUID(), payload: try JSONEncoder().encode(template)))
        try target.container.mainContext.save()
        try target.service.enableEncryption(with: material)
        #expect(throws: BackupService.BackupError.playbooksUnavailable) { try target.service.makeBackupFile() }
        #expect(throws: BackupService.BackupError.playbooksUnavailable) { try target.service.makeSafetyCopyData() }
        let incoming = try backup.inspectFile(encrypted)
        #expect(throws: BackupService.BackupError.playbooksUnavailable) { try target.service.restore(incoming) }
        #expect(try target.container.mainContext.fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }

    @Test func suppliedEncryptedCopyComparesPlaybookContentAndRecoversOriginalBytes() throws {
        let target = try makeTarget()
        let context = target.container.mainContext
        let template = samplePlaybook()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let original = try encoder.encode(template)
        let record = PlaybookRecord(id: template.id, payload: original)
        context.insert(record)
        try context.save()
        var attempts = 0
        let service = BackupService(context: context, settings: target.settings, keyStore: .inMemory(),
                                    wakePlansRestorer: { _ in
            attempts += 1
            #expect(try context.fetchCount(FetchDescriptor<PlaybookRecord>()) == 0)
            throw CocoaError(.fileWriteOutOfSpace)
        })
        try service.enableEncryption(with: cheapMaterial())
        let safety = try service.makeSafetyCopyData()
        let decoded = try #require(service.inspectFile(safety).entities.playbooks?.first)
        #expect(decoded.makeRecord().payload != original)
        try backup.enableEncryption(with: cheapMaterial())
        let incoming = try backup.inspectFile(backup.makeBackupFile().data)
        try #require(incoming.entities.playbooks == [])

        var changed = template
        changed.steps.reverse()
        record.payload = try encoder.encode(changed)
        try context.save()
        #expect(throws: BackupService.BackupError.safetyCopyFailed) {
            try service.restore(incoming, recoveringFrom: safety)
        }
        #expect(attempts == 0)
        #expect(try record.template() == changed)
        record.payload = original
        try context.save()
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try service.restore(incoming, recoveringFrom: safety)
        }
        #expect(attempts == 1)
        let reopened = ModelContext(target.container)
        #expect(try reopened.fetch(FetchDescriptor<PlaybookRecord>()).map(\.payload) == [original])
    }

    @Test(arguments: ["plain", "encrypted", "missing", "damaged"])
    func playbooksSurviveRejectedCopiesAndLateAlarmFailures(copy: String) throws {
        let target = try makeTarget()
        let local = PlaybookStore(container: target.container)
        let previous = samplePlaybook()
        var removed = samplePlaybook()
        removed.title = "Temporary"
        try local.save(previous)
        try local.save(removed)
        let before = try local.templates()
        let other = PlaybookStore(container: source)
        var changed = previous
        changed.steps.reverse()
        let added = samplePlaybook()
        try other.save(changed)
        try other.save(added)
        try backup.enableEncryption(with: cheapMaterial())
        let file = try backup.makeBackupFile().data
        var reachedAlarmRestore = false
        let service = BackupService(context: target.container.mainContext, settings: target.settings, keyStore: .inMemory(),
                                    wakePlansRestorer: { _ in
            reachedAlarmRestore = true
            #expect(try local.templates() == other.templates())
            throw CocoaError(.fileWriteOutOfSpace)
        })
        if copy == "encrypted" { try service.enableEncryption(with: cheapMaterial()) }
        let incoming = try service.inspectFile(file, password: "tagwerk password")
        let safety: Data?
        switch copy {
        case "missing": safety = nil
        case "damaged": safety = Data([0])
        default: safety = try service.makeSafetyCopyData()
        }
        let expected: BackupService.BackupError = copy == "damaged" ? .safetyCopyFailed : .wakePlansRestoreFailed
        #expect(throws: expected) { try service.restore(incoming, recoveringFrom: safety) }
        #expect(reachedAlarmRestore == (copy != "damaged"))
        #expect(try local.templates() == before)
    }
}

extension BackupTests {
    @Test func encryptedCounterRestoreRetainsEventsAndPlainArchivesLeaveThemAlone() throws {
        let local = try makeTarget()
        let root = CounterRow(.counter, label: "Example", amount: "3")
        var tap = CounterRow(.tap, owner: root.id, amount: "7")
        tap.corrected = true
        let rows = [root, tap, CounterRow(.snapshot, owner: root.id, label: "Example", amount: "7"),
                    CounterRow(.reset, owner: root.id, amount: "0"), CounterRow(.tap, owner: root.id, amount: "3")]
        for row in rows { local.container.mainContext.insert(row.makeRecord()) }
        try local.container.mainContext.save()
        let plain = try local.service.makeBackupFile().data
        #expect(try local.service.inspectFile(plain).entities.counters == nil)
        try local.service.enableEncryption(with: cheapMaterial())
        let file = try local.service.makeBackupFile().data
        let target = try makeTarget()
        let incoming = try target.service.inspectFile(file, password: "tagwerk password")
        try target.service.restore(incoming)
        try target.service.restore(incoming)
        try target.service.restore(target.service.inspectFile(plain))
        let restored = try target.container.mainContext.fetch(FetchDescriptor<CounterRecord>()).map(CounterRow.init)
        #expect(restored.count == rows.count)
        for row in rows { #expect(restored.contains(row)) }
    }
}
