import Foundation
import HealthBridge
import SwiftData
import TagwerkCore

/// One own entry of the "Erfassen" tab.
enum IntakeEntry: Sendable, Hashable {
    case meal(MealValue)
    case drink(DrinkValue)
    case workout(WorkoutValue)
    case weight(WeightValue)

    var id: UUID {
        switch self {
        case .meal(let meal): meal.id
        case .drink(let drink): drink.id
        case .workout(let workout): UUID(uuidString: workout.id) ?? UUID()
        case .weight(let weight): weight.id
        }
    }
}

/// An entry whose current version is not in Health yet.
struct UnsyncedEntry: Sendable, Hashable {
    var entry: IntakeEntry
    var version: Int
}

/// Stores meals, water, workouts and body weights in SwiftData. Every change marks the entry for the Health mirror.
@MainActor
final class IntakeStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    // MARK: Reading

    func meals(on day: PlanDay, calendar: Calendar) -> [MealValue] {
        let (start, end) = bounds(day, calendar)
        let descriptor = FetchDescriptor<MealRecord>(predicate: #Predicate { $0.date >= start && $0.date < end },
                                                     sortBy: [SortDescriptor(\.date)])
        return ((try? context.fetch(descriptor)) ?? []).map(\.value)
    }

    /// Meals that start in `interval` (end exclusive), oldest first; one query for a whole period.
    func meals(in interval: DateInterval) -> [MealValue] {
        let start = interval.start
        let end = interval.end
        let descriptor = FetchDescriptor<MealRecord>(predicate: #Predicate { $0.date >= start && $0.date < end },
                                                     sortBy: [SortDescriptor(\.date)])
        return ((try? context.fetch(descriptor)) ?? []).map(\.value)
    }

    func drinks(on day: PlanDay, calendar: Calendar) -> [DrinkValue] {
        let (start, end) = bounds(day, calendar)
        let descriptor = FetchDescriptor<DrinkRecord>(predicate: #Predicate { $0.date >= start && $0.date < end },
                                                      sortBy: [SortDescriptor(\.date)])
        return ((try? context.fetch(descriptor)) ?? []).map(\.value)
    }

    /// Drinks that start in `interval` (end exclusive), oldest first; one query for a whole period.
    func drinks(in interval: DateInterval) -> [DrinkValue] {
        let start = interval.start
        let end = interval.end
        let descriptor = FetchDescriptor<DrinkRecord>(predicate: #Predicate { $0.date >= start && $0.date < end },
                                                      sortBy: [SortDescriptor(\.date)])
        return ((try? context.fetch(descriptor)) ?? []).map(\.value)
    }

    func workouts(in interval: DateInterval) -> [WorkoutValue] {
        let start = interval.start
        let end = interval.end
        let descriptor = FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.start >= start && $0.start < end },
                                                        sortBy: [SortDescriptor(\.start)])
        return ((try? context.fetch(descriptor)) ?? []).map(\.value)
    }

    /// Include workouts already in progress, even across midnight. Siri accepts up to 600 minutes.
    /// Longer restored records remain candidates regardless of their start.
    func overlappingWorkout(_ interval: DateInterval, excluding editedID: String?) -> WorkoutValue? {
        let lookbackMinutes = 600
        let earliest = interval.start.addingTimeInterval(-TimeInterval(lookbackMinutes) * 60)
        let end = interval.end
        let descriptor = FetchDescriptor<WorkoutRecord>(predicate: #Predicate {
            $0.start < end && ($0.start > earliest || $0.minutes > lookbackMinutes)
        }, sortBy: [SortDescriptor(\.start)])
        let candidates = ((try? context.fetch(descriptor)) ?? []).map(\.value)
        return IntakeRules.overlappingWorkout(interval, in: candidates, excluding: editedID)
    }

    /// Meals since `date`, newest first ("Zuletzt und häufig").
    func meals(since date: Date) -> [MealValue] {
        let descriptor = FetchDescriptor<MealRecord>(predicate: #Predicate { $0.date >= date },
                                                     sortBy: [SortDescriptor(\.date, order: .reverse)])
        return ((try? context.fetch(descriptor)) ?? []).map(\.value)
    }

    /// The own workouts that start on `day`, as the active energy needs them. A workout counts as inside the Health sum when it
    /// was mirrored with its calories; for one mirrored before that was recorded (`energyInHealth == nil`) the current permission
    /// decides (`mayWriteEnergy`).
    func ownWorkoutEnergy(on day: PlanDay, calendar: Calendar, mayWriteEnergy: Bool) -> [OwnWorkoutEnergy] {
        let (start, end) = bounds(day, calendar)
        let descriptor = FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.start >= start && $0.start < end })
        return ((try? context.fetch(descriptor)) ?? []).map {
            OwnWorkoutEnergy(kilocalories: $0.kilocalories, energyInHealth: $0.healthSynced && ($0.energyInHealth ?? mayWriteEnergy))
        }
    }

    /// Own weights that were taken in `interval` (end exclusive), oldest first.
    func weights(in interval: DateInterval) -> [WeightValue] {
        let start = interval.start
        let end = interval.end
        let descriptor = FetchDescriptor<WeightRecord>(predicate: #Predicate { $0.date >= start && $0.date < end },
                                                       sortBy: [SortDescriptor(\.date)])
        return ((try? context.fetch(descriptor)) ?? []).map(\.value)
    }

    /// The newest own weight, for the default of a new one.
    func latestWeight() -> WeightValue? {
        var descriptor = FetchDescriptor<WeightRecord>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first?.value
    }

    /// The oldest own weight; the trends page needs it to know how far back the history reaches.
    func earliestWeightDate() -> Date? {
        var descriptor = FetchDescriptor<WeightRecord>(sortBy: [SortDescriptor(\.date)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first?.date
    }

    func weight(_ id: UUID) -> WeightValue? { weightRecord(id)?.value }

    /// The most recent own workout, for the defaults of a new one.
    func latestWorkout() -> WorkoutValue? {
        var descriptor = FetchDescriptor<WorkoutRecord>(sortBy: [SortDescriptor(\.start, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first?.value
    }

    func estimatedAt(meal id: UUID) -> Date? { mealRecord(id)?.estimatedAt }

    func healthSynced(_ id: UUID) -> Bool {
        mealRecord(id)?.healthSynced ?? drinkRecord(id)?.healthSynced ?? workoutRecord(id)?.healthSynced
            ?? weightRecord(id)?.healthSynced ?? false
    }

    /// Whether an entry of any kind has this id. The Health mirror asks before it executes a queued deletion: an entry that came
    /// back ("Widerrufen") must keep its samples.
    func exists(_ id: UUID) -> Bool {
        mealRecord(id) != nil || drinkRecord(id) != nil || workoutRecord(id) != nil || weightRecord(id) != nil
    }

    // MARK: Writing

    func addMeal(_ meal: MealValue, estimatedAt: Date?) {
        context.insert(MealRecord(meal, estimatedAt: estimatedAt))
        save()
    }

    /// Edits preserve the estimate timestamp. Check both the editing context and the persisted meal.
    func updateMeal(_ meal: MealValue, original: MealValue, estimatedAt: Date?) -> Bool {
        guard meal.id == original.id, let record = mealRecord(original.id),
              record.matches(original, estimatedAt: estimatedAt) else { return false }
        let reader = IntakeStore(context: ModelContext(context.container))
        guard let persisted = reader.mealRecord(original.id),
              persisted.matches(original, estimatedAt: estimatedAt) else { return false }
        record.apply(meal)
        record.healthVersion += 1
        record.healthSynced = false
        save()
        return true
    }

    func addDrink(_ drink: DrinkValue) {
        context.insert(DrinkRecord(drink))
        save()
    }

    enum DrinkEditResult: Equatable {
        case saved, unchanged, conflict, failed
    }

    func updateDrink(_ drink: DrinkValue, original: DrinkValue,
                     persist: (ModelContext) throws -> Void = { try $0.save() }) -> DrinkEditResult {
        let id = original.id
        guard drink.id == id else { return .conflict }
        let descriptor = FetchDescriptor<DrinkRecord>(predicate: #Predicate { $0.id == id })
        do {
            // The editing context may still cache a drink changed or deleted elsewhere.
            let reader = ModelContext(context.container)
            guard let record = try context.fetch(descriptor).first, record.value == original,
                  let persisted = try reader.fetch(descriptor).first,
                  persisted.value == original, persisted.healthVersion == record.healthVersion else { return .conflict }
            guard drink != original else { return .unchanged }

            let version = record.healthVersion
            let synced = record.healthSynced
            record.date = drink.date
            record.milliliters = drink.milliliters
            record.healthVersion += 1
            record.healthSynced = false
            do {
                try persist(context)
                return .saved
            } catch {
                // Leave unrelated pending changes in the shared context intact.
                record.date = original.date
                record.milliliters = original.milliliters
                record.healthVersion = version
                record.healthSynced = synced
                return .failed
            }
        } catch {
            return .failed
        }
    }

    func addWorkout(_ workout: WorkoutValue) {
        guard let id = UUID(uuidString: workout.id) else { return }
        context.insert(WorkoutRecord(id: id, activity: workout.activity, start: workout.start, minutes: workout.minutes,
                                     kilocalories: workout.kilocalories))
        save()
    }

    /// Compare the opening snapshot before touching either the workout or its Health state.
    func updateWorkout(_ workout: WorkoutValue, original: WorkoutValue) -> Bool {
        guard workout.id == original.id, let id = UUID(uuidString: original.id),
              let record = workoutRecord(id), record.value == original else { return false }
        // The editing context may still hold a record changed or deleted in another context.
        let reader = IntakeStore(context: ModelContext(context.container))
        guard reader.workoutRecord(id)?.value == original else { return false }
        record.activityRaw = workout.activity.rawValue
        record.start = workout.start
        record.minutes = workout.minutes
        record.kilocalories = workout.kilocalories
        record.healthVersion += 1
        record.healthSynced = false
        save()
        return true
    }

    var saveWeightContext: (ModelContext) throws -> Void = { try $0.save() }

    @discardableResult
    func addWeight(_ weight: WeightValue) -> WeightWriteResult {
        saveWeight(weight, original: nil)
    }

    func saveWeight(_ weight: WeightValue, original: WeightValue?) -> WeightWriteResult {
        writeWeight(id: weight.id, original: original) { record in
            if let record {
                record.date = weight.date
                record.kilograms = weight.kilograms
                record.bodyFatPercent = weight.bodyFatPercent
                record.healthVersion += 1
                record.healthSynced = false
            } else {
                context.insert(WeightRecord(weight))
            }
        }
    }

    func deleteWeight(_ original: WeightValue, healthNotBefore: Date) -> (WeightWriteResult, Deleted?) {
        var deleted: Deleted?
        let result = writeWeight(id: original.id, original: original) { record in
            guard let record else { return }
            deleted = Deleted(entry: .weight(original), estimatedAt: nil, version: record.healthVersion)
            context.delete(record)
            context.insert(PendingHealthDeletion(entryID: original.id, notBefore: healthNotBefore, kind: .weight))
        }
        return (result, result == .saved ? deleted : nil)
    }

    private func writeWeight(id: UUID, original: WeightValue?, apply: (WeightRecord?) -> Void) -> WeightWriteResult {
        do {
            let query = FetchDescriptor<WeightRecord>(predicate: #Predicate { $0.id == id })
            let local = try context.fetch(query).first
            let reader = ModelContext(context.container)
            let persisted = try reader.fetch(query).first
            guard WeightWriteResult.matches(id: id, original: original, local: local?.value, persisted: persisted?.value),
                  local?.healthVersion == persisted?.healthVersion else { return .conflict }
            // Establish a clean rollback boundary without discarding unrelated edits on failure.
            if context.hasChanges { try context.save() }
            apply(local)
            do {
                try saveWeightContext(context)
                return .saved
            } catch {
                context.rollback()
                return .failed
            }
        } catch {
            return .failed
        }
    }

    /// A deleted entry and what is needed to bring it back.
    struct Deleted: Sendable {
        var entry: IntakeEntry
        var estimatedAt: Date?
        var version: Int
    }

    /// Deletes locally at once and queues the Health deletion after `notBefore` (undo window).
    @discardableResult
    func delete(_ id: UUID, healthNotBefore notBefore: Date) -> Deleted? {
        var deleted: Deleted?
        var kind = HealthEntryKind.meal
        if let record = mealRecord(id) {
            deleted = Deleted(entry: .meal(record.value), estimatedAt: record.estimatedAt, version: record.healthVersion)
            context.delete(record)
        } else if let record = drinkRecord(id) {
            deleted = Deleted(entry: .drink(record.value), estimatedAt: nil, version: record.healthVersion)
            kind = .drink
            context.delete(record)
        } else if let record = workoutRecord(id) {
            deleted = Deleted(entry: .workout(record.value), estimatedAt: nil, version: record.healthVersion)
            kind = .workout
            context.delete(record)
        } else if let record = weightRecord(id) {
            return deleteWeight(record.value, healthNotBefore: notBefore).1
        }
        guard deleted != nil else { return nil }
        if let pending = pendingDeletion(id) {
            pending.notBefore = notBefore
            pending.kindRaw = kind.rawValue
        } else {
            context.insert(PendingHealthDeletion(entryID: id, notBefore: notBefore, kind: kind))
        }
        save()
        return deleted
    }

    /// "Widerrufen" after deleting: the entry returns with a higher version, and its Health deletion is dropped.
    func restore(_ deleted: Deleted) {
        if let pending = pendingDeletion(deleted.entry.id) { context.delete(pending) }
        let version = deleted.version + 1
        switch deleted.entry {
        case .meal(let meal):
            context.insert(MealRecord(meal, estimatedAt: deleted.estimatedAt, healthVersion: version))
        case .drink(let drink):
            context.insert(DrinkRecord(drink, healthVersion: version))
        case .workout(let workout):
            guard let id = UUID(uuidString: workout.id) else { return }
            context.insert(WorkoutRecord(id: id, activity: workout.activity, start: workout.start, minutes: workout.minutes,
                                         kilocalories: workout.kilocalories, healthVersion: version))
        case .weight(let weight):
            context.insert(WeightRecord(weight, healthVersion: version))
        }
        save()
    }

    // MARK: Health mirror bookkeeping

    func unsyncedEntries() -> [UnsyncedEntry] {
        let meals = (try? context.fetch(FetchDescriptor<MealRecord>(predicate: #Predicate { !$0.healthSynced }))) ?? []
        let drinks = (try? context.fetch(FetchDescriptor<DrinkRecord>(predicate: #Predicate { !$0.healthSynced }))) ?? []
        let workouts = (try? context.fetch(FetchDescriptor<WorkoutRecord>(predicate: #Predicate { !$0.healthSynced }))) ?? []
        let weights = (try? context.fetch(FetchDescriptor<WeightRecord>(predicate: #Predicate { !$0.healthSynced }))) ?? []
        return meals.map { UnsyncedEntry(entry: .meal($0.value), version: $0.healthVersion) }
            + drinks.map { UnsyncedEntry(entry: .drink($0.value), version: $0.healthVersion) }
            + workouts.map { UnsyncedEntry(entry: .workout($0.value), version: $0.healthVersion) }
            + weights.map { UnsyncedEntry(entry: .weight($0.value), version: $0.healthVersion) }
    }

    /// After the group "weitere Nährwerte" was allowed: meals with a value for one of its nutrients are written again, with a
    /// higher version so Health replaces the samples already there. Returns how many meals were marked.
    @discardableResult
    func markMealsWithFurtherNutrientsUnsynced() -> Int {
        var count = 0
        for record in (try? context.fetch(FetchDescriptor<MealRecord>())) ?? [] {
            let meal = record.value
            guard Nutrient.allCases.contains(where: { meal.nutrient($0) != nil }) else { continue }
            record.healthVersion += 1
            record.healthSynced = false
            count += 1
        }
        if count > 0 { save() }
        return count
    }

    /// Marks the entry as mirrored, unless it was edited (higher version) or deleted meanwhile. `energyInHealth` is the state of
    /// the calories permission at the time of the write; it only matters for workouts.
    func markSynced(_ id: UUID, version: Int, energyInHealth: Bool? = nil) {
        if let record = mealRecord(id), record.healthVersion == version { record.healthSynced = true }
        if let record = drinkRecord(id), record.healthVersion == version { record.healthSynced = true }
        if let record = workoutRecord(id), record.healthVersion == version {
            record.healthSynced = true
            record.energyInHealth = energyInHealth
        }
        if let record = weightRecord(id), record.healthVersion == version { record.healthSynced = true }
        save()
    }

    /// Queued deletions whose undo window is over.
    func dueDeletions(now: Date) -> [UUID] {
        dueDeletionEntries(now: now).map(\.id)
    }

    func dueDeletionEntries(now: Date) -> [(id: UUID, kind: HealthEntryKind)] {
        let descriptor = FetchDescriptor<PendingHealthDeletion>(predicate: #Predicate { $0.notBefore <= now })
        return ((try? context.fetch(descriptor)) ?? []).map { ($0.entryID, HealthEntryKind(rawValue: $0.kindRaw) ?? .meal) }
    }

    func removeDeletion(_ id: UUID) {
        if let pending = pendingDeletion(id) {
            context.delete(pending)
            save()
        }
    }

    // MARK: Private

    private func bounds(_ day: PlanDay, _ calendar: Calendar) -> (Date, Date) {
        (day.startDate(in: calendar), day.adding(days: 1, calendar: calendar).startDate(in: calendar))
    }

    private func mealRecord(_ id: UUID) -> MealRecord? {
        try? context.fetch(FetchDescriptor<MealRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func drinkRecord(_ id: UUID) -> DrinkRecord? {
        try? context.fetch(FetchDescriptor<DrinkRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func workoutRecord(_ id: UUID) -> WorkoutRecord? {
        try? context.fetch(FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func weightRecord(_ id: UUID) -> WeightRecord? {
        try? context.fetch(FetchDescriptor<WeightRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func pendingDeletion(_ id: UUID) -> PendingHealthDeletion? {
        try? context.fetch(FetchDescriptor<PendingHealthDeletion>(predicate: #Predicate { $0.entryID == id })).first
    }

    private func save() {
        try? context.save()
    }
}

extension IntakeEntry {
    /// The Health copy of this entry at `version`.
    func healthValue(version: Int) -> HealthValue {
        switch self {
        case .meal(let meal):
            // A further nutrient goes to Health only when every item knows it: a partial sum would look like the whole meal.
            .meal(HealthMeal(id: meal.id, date: meal.date, version: version, kcal: meal.kcal, protein: meal.protein,
                             carbs: meal.carbs, fat: meal.fat,
                             fiber: meal.knowsNutrient(.fiber) ? meal.nutrient(.fiber) : nil,
                             sugar: meal.knowsNutrient(.sugar) ? meal.nutrient(.sugar) : nil,
                             saturatedFat: meal.knowsNutrient(.saturatedFat) ? meal.nutrient(.saturatedFat) : nil,
                             salt: meal.knowsNutrient(.salt) ? meal.nutrient(.salt) : nil, estimated: meal.hasEstimate))
        case .drink(let drink):
            .drink(HealthDrink(id: drink.id, date: drink.date, version: version, milliliters: drink.milliliters))
        case .workout(let workout):
            .workout(HealthWorkout(id: id, version: version, activity: workout.activity, start: workout.start,
                                   end: workout.end, kilocalories: workout.kilocalories))
        case .weight(let weight):
            .weight(HealthWeight(id: weight.id, date: weight.date, version: version, kilograms: weight.kilograms,
                                 bodyFatPercent: weight.bodyFatPercent))
        }
    }

    enum HealthValue {
        case meal(HealthMeal)
        case drink(HealthDrink)
        case workout(HealthWorkout)
        case weight(HealthWeight)
    }
}

private extension MealRecord {
    func matches(_ original: MealValue, estimatedAt: Date?) -> Bool {
        guard self.estimatedAt == estimatedAt else { return false }
        var current = value
        if current == original { return true }

        // Legacy items without an ID receive a fresh UUID on each decode. Only those IDs are transient.
        struct StoredIdentity: Decodable { let id: UUID? }
        guard current.items.count == original.items.count,
              let identities = try? JSONDecoder().decode([StoredIdentity].self, from: itemsData),
              identities.count == current.items.count else { return false }
        for index in identities.indices where identities[index].id == nil {
            current.items[index].id = original.items[index].id
        }
        return current == original
    }
}
