import SwiftData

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

    /// Every model of the app.
    static var modelTypes: [any PersistentModel.Type] {
        baseModelTypes + financeModelTypes + [PersonalIssuePlanRecord.self, TaskLoadRecord.self, AppliedDayPlanRecord.self, ExperimentRecord.self, ExperimentDayRecord.self]
    }

    static let schema = Schema(modelTypes)

    static func make(inMemory: Bool) throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: inMemory ? ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
                                                                 : persistentConfiguration())
    }

    /// The store at its place before phase 4. `groupContainer: .none` is required: with the App Group entitlement the
    /// default (`.automatic`) would open a new, empty store in the group container and the old data would seem lost.
    static func persistentConfiguration() -> ModelConfiguration {
        ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, groupContainer: .none, cloudKitDatabase: .none)
    }
}
