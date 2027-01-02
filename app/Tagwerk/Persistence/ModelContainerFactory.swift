import Foundation
import SwiftData

/// Initial released schema baseline (1.0.0) for Tagwerk.
///
/// Additive columns (with defaults or optional types) and new tables migrate via SwiftData's automatic lightweight
/// migration from pre-versioned TestFlight / Build 18 stores. Before any future breaking schema change in 2.0.0+,
/// freeze the modified 1.0.0 `@Model` types as nested snapshots inside `TagwerkSchemaV1` and introduce a
/// `TagwerkSchemaV2` + `SchemaMigrationPlan` stage.
enum TagwerkSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        ModelContainerFactory.modelTypes
    }
}

/// Builds the app's SwiftData container.
enum ModelContainerFactory {
    /// The models that exist since before the finance area; a test rebuilds the old schema from them.
    static var baseModelTypes: [any PersistentModel.Type] { [LocalTask.self, LocalOccurrenceCompletion.self, AppSettings.self, CachedGitHubIssue.self, GitHubSyncState.self, CachedGitHubCatalog.self, CachedProjectProgress.self,
                                     DayAssignment.self, DayOverrideRecord.self, ReminderEstimateRecord.self, EventTaskLink.self,
                                     RecurringEffortValue.self, RecurringEffortOverride.self, RecurringOccurrenceDone.self,
                                     DayLunchRecord.self, EventAvailabilityMark.self, EventMergeDecision.self,
                                     PlanSuggestionRecord.self, ChatThreadRecord.self,
                                     ReminderOverrideRecord.self,
                                     EventDeadlineMark.self, DeadlineEventLink.self, DeadlineSuggestionDismissal.self,
                                     MealRecord.self, DrinkRecord.self, WorkoutRecord.self, WeightRecord.self, PendingHealthDeletion.self,
                                     ShoppingCategory.self, ShoppingAssignment.self, NoteRecord.self, NoteFolderRecord.self, BibleStudySessionRecord.self, BibleReadingPlanRecord.self,
                                     FriendRecord.self, FriendContactRecord.self, FriendSuggestionDismissal.self,
                                     WaitingMark.self,
                                     HabitRecord.self, HabitCheckRecord.self,
                                     RoutineDayRecord.self, EveningChecklistItemRecord.self, FocusMarkRecord.self,
                                     WeekReflectionRecord.self,
                                     FocusSessionRecord.self, EffortSampleRecord.self, NoteAttachmentRecord.self,
                                     EventTravelOverride.self, GoalPlanRecord.self, DayHealthRecord.self, FoodRecord.self,
                                     TaskActivityRecord.self, CalendarAlarmRecord.self] }

    /// The six models of the finance area.
    static var financeModelTypes: [any PersistentModel.Type] {
        [FinanceAccountRecord.self, FinanceBalanceRecord.self, FinanceRecurringRecord.self,
         FinancePlannedItemRecord.self, FinanceGoalRecord.self, FinanceCalculationRecord.self]
    }

    /// The complete versioned schema immediately before sleep history was stored in SwiftData.
    static var preSleepModelTypes: [any PersistentModel.Type] {
        baseModelTypes + financeModelTypes + [PersonalIssuePlanRecord.self, TaskLoadRecord.self, AppliedDayPlanRecord.self, ExperimentRecord.self, ExperimentDayRecord.self]
    }

    /// New tables and defaulted settings use lightweight migration, including unversioned stores.
    static var modelTypes: [any PersistentModel.Type] {
        preSleepModelTypes + [SleepNightRecord.self, PlaybookRecord.self, DecisionRecord.self,
                              RecallDeckRecord.self, RecallCardRecord.self,
                              StudyGoalRecord.self, MeetingFollowUpRecord.self, CounterRecord.self]
    }

    static let schema = Schema(versionedSchema: TagwerkSchemaV1.self)

    static func make(inMemory: Bool) throws -> ModelContainer {
        if inMemory {
            return try ModelContainer(for: schema,
                                      configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        }
        return try ModelContainer(for: schema, configurations: persistentConfiguration())
    }

    static func make(url: URL) throws -> ModelContainer {
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: config)
    }

    /// The store at its place before phase 4. `groupContainer: .none` is required: with the App Group entitlement the
    /// default (`.automatic`) would open a new, empty store in the group container and the old data would seem lost.
    static func persistentConfiguration() -> ModelConfiguration {
        ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, groupContainer: .none, cloudKitDatabase: .none)
    }
}
