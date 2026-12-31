import Foundation
import HealthBridge
import TagwerkCore

/// A nutrition sample in the fake Health database: own samples come from Tagwerk's mirror, the others from "other apps".
struct FakeNutritionSample: Sendable {
    var day: Date
    var kilocalories: Double
    var isOwn: Bool
    var sourceName: String
}

/// Records Health writes in memory. Saves suspend once, so concurrent runs can interleave in tests.
final class FakeHealthStore: HealthStoring, @unchecked Sendable {
    @MainActor var sleepPermissions: [SleepPermission] = []
    @MainActor var sleepAccess: HealthWriteAccess = .notAsked
    @MainActor var sleepChecks = 0
    @MainActor var sleepReads: [DateInterval] = []
    @MainActor var sleepSamples: [HealthSleepInterval] = []
    @MainActor var sleepWrites: [(id: UUID, start: Date, end: Date, version: Int)] = []
    @MainActor var sleepDeletes: [UUID] = []
    @MainActor var sleepReadGate: Gate?
    @MainActor var sleepAccessGate: Gate?
    @MainActor var failSleepRead = false

    private let lock = NSLock()
    private var _access: HealthAccess
    private var _stepsAccess: StepsAccess
    private var _meals: [HealthMeal] = []
    private var _drinks: [HealthDrink] = []
    private var _workouts: [HealthWorkout] = []
    private var _deleted: [UUID] = []
    private var _foreign: [ForeignWorkout] = []
    private var _steps: [DailySteps] = []
    private var _bodyProfile = HealthBodyProfile.empty
    private var _nutritionSamples: [FakeNutritionSample] = []
    private var _weights: [HealthWeight] = []
    private var _heights: [HealthHeight] = []
    private var _foreignWeights: [ForeignWeight] = []
    private var _activeEnergy: [DailyActiveEnergy] = []
    private var _activeEnergyReads: [DateInterval] = []
    private var _groupAccess: [HealthAccessGroup: HealthGroupAccess] = [:]
    private var _groupRequests: [HealthAccessGroup: Int] = [:]
    private var _authorizationRequests = 0
    private var _stepsAuthorizationRequests = 0
    private var _sheetsOpened = 0
    private var _holdsSheets = false
    private var _heldSheets: [CheckedContinuation<Void, Never>] = []
    private var _foreignReads: [DateInterval] = []
    private var _stepsReads: [DateInterval] = []
    private var _nutritionReads: [DateInterval] = []
    var failWrites = false
    var incompleteWrites = false
    /// The system sheet throws, like HealthKit when the request fails.
    var failRequests = false
    /// Write permissions per type; "not asked" until a sheet covered the type (see `requestAuthorization()`).
    private var _writeAccess: [HealthWriteTarget: HealthWriteAccess] = [:]

    var failForeignWorkoutReads = false
    /// Step reads throw, like HealthKit while the device is locked.
    var failStepReads = false
    /// Active energy and foreign nutrition reads throw, like HealthKit while the device is locked.
    var failActiveEnergyReads = false
    var failNutritionReads = false
    /// Runs inside a step read before it returns, e.g. to navigate while the query is still running.
    var onStepsRead: (@MainActor @Sendable (DateInterval) async -> Void)?
    /// Runs after the caller has read its own weights but before Health returns.
    var onForeignWeightsRead: (@MainActor @Sendable () async -> Void)?
    /// Runs after the status was captured, so another reload can finish before this answer arrives.
    var onStepsAccessRead: (@MainActor @Sendable () async -> Void)?

    init(access: HealthAccess = .authorized, stepsAccess: StepsAccess = .asked) {
        _access = access
        _stepsAccess = stepsAccess
    }

    var currentAccess: HealthAccess {
        get { lock.withLock { _access } }
        set { lock.withLock { _access = newValue } }
    }
    var currentStepsAccess: StepsAccess {
        get { lock.withLock { _stepsAccess } }
        set { lock.withLock { _stepsAccess = newValue } }
    }
    var meals: [HealthMeal] { lock.withLock { _meals } }
    var drinks: [HealthDrink] { lock.withLock { _drinks } }
    var workouts: [HealthWorkout] { lock.withLock { _workouts } }
    var deleted: [UUID] { lock.withLock { _deleted } }
    var weights: [HealthWeight] { lock.withLock { _weights } }
    /// Nutrition samples of other apps; own samples come in through `save(_ meal:)`.
    func addForeignNutrition(day: Date, kilocalories: Double, source: String) {
        lock.withLock { _nutritionSamples.append(FakeNutritionSample(day: day, kilocalories: kilocalories, isOwn: false, sourceName: source)) }
    }
    var foreignWeights: [ForeignWeight] {
        get { lock.withLock { _foreignWeights } }
        set { lock.withLock { _foreignWeights = newValue } }
    }
    var authorizationRequests: Int { lock.withLock { _authorizationRequests } }
    /// How many Health sheets were opened in total (consent, group and steps requests), counted when the sheet opens.
    var sheetsOpened: Int { lock.withLock { _sheetsOpened } }
    var stepsAuthorizationRequests: Int { lock.withLock { _stepsAuthorizationRequests } }
    var foreignReads: [DateInterval] { lock.withLock { _foreignReads } }
    var stepsReads: [DateInterval] { lock.withLock { _stepsReads } }
    var nutritionReads: [DateInterval] { lock.withLock { _nutritionReads } }
    var foreign: [ForeignWorkout] {
        get { lock.withLock { _foreign } }
        set { lock.withLock { _foreign = newValue } }
    }
    var steps: [DailySteps] {
        get { lock.withLock { _steps } }
        set { lock.withLock { _steps = newValue } }
    }

    func access() async -> HealthAccess { currentAccess }

    /// While set, an opened sheet stays open until `releaseHeldSheets()`, so a test decides when the first request ends instead of
    /// relying on the scheduler (a single `Task.yield()` is not a guarantee that concurrent callers have started).
    var holdsSheets: Bool {
        get { lock.withLock { _holdsSheets } }
        set { lock.withLock { _holdsSheets = newValue } }
    }

    /// Closes every held sheet and stops holding new ones.
    func releaseHeldSheets() {
        let held = lock.withLock {
            _holdsSheets = false
            defer { _heldSheets = [] }
            return _heldSheets
        }
        for continuation in held { continuation.resume() }
    }

    /// The suspension of an open sheet: held until released, otherwise one yield so concurrent callers can interleave.
    private func suspendWhileSheetIsOpen() async {
        lock.withLock { _sheetsOpened += 1 }
        guard lock.withLock({ _holdsSheets }) else {
            await Task.yield()
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow = lock.withLock { () -> Bool in
                guard _holdsSheets else { return true }
                _heldSheets.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    /// Like the real store, the one consent sheet covers the core group, steps, the active energy, the weight and the height.
    /// It suspends once, so concurrent callers can interleave in tests.
    func requestAuthorization() async throws {
        lock.withLock { _authorizationRequests += 1 }
        await suspendWhileSheetIsOpen()
        if failRequests { throw NSError(domain: "FakeHealth", code: 5) }
        lock.withLock {
            if _access == .notDetermined { _access = .authorized }
            if _stepsAccess == .notAsked { _stepsAccess = .asked }
            for group in [HealthAccessGroup.activeEnergy, .body, .height] where (_groupAccess[group] ?? .notAsked) == .notAsked {
                _groupAccess[group] = .asked
            }
            for target in HealthWriteTarget.allCases where (_writeAccess[target] ?? .notAsked) == .notAsked {
                _writeAccess[target] = .allowed
            }
        }
    }

    func writeAccess(for target: HealthWriteTarget) async -> HealthWriteAccess { lock.withLock { _writeAccess[target] ?? .notAsked } }

    func setWriteAccess(_ access: HealthWriteAccess, for target: HealthWriteTarget) {
        lock.withLock { _writeAccess[target] = access }
    }

    private func write(_ apply: () -> Void) async throws -> Bool {
        await Task.yield()
        if failWrites { throw NSError(domain: "FakeHealth", code: 1) }
        lock.withLock(apply)
        return !incompleteWrites
    }

    /// A mirrored meal is a sample of Tagwerk itself, like in Health: it must never come back as a foreign entry.
    func save(_ meal: HealthMeal) async throws -> Bool {
        try await write {
            _meals.append(meal)
            _nutritionSamples.append(FakeNutritionSample(day: meal.date, kilocalories: meal.kcal, isOwn: true, sourceName: "Tagwerk"))
        }
    }
    func save(_ drink: HealthDrink) async throws -> Bool { try await write { _drinks.append(drink) } }
    func save(_ workout: HealthWorkout) async throws -> Bool { try await write { _workouts.append(workout) } }
    /// The height replaces the one written before, like the fixed sync identifier in Health; without the permission nothing is written.
    func saveHeight(_ height: HealthHeight) async throws -> Bool {
        guard await writeAccess(for: .height) == .allowed else { return false }
        return try await write { _heights = [height] }
    }
    /// The one height sample Tagwerk keeps in Health.
    var heights: [HealthHeight] { lock.withLock { _heights } }
    /// A weight is written only into the group `body`; without its sheet shown the fake reports "not complete", like the real store.
    func save(_ weight: HealthWeight) async throws -> Bool {
        guard await groupAccess(.body) == .asked else { return false }
        return try await write { _weights.append(weight) }
    }
    func deleteEntry(id: UUID, kind: HealthEntryKind) async throws -> Bool {
        try await write {
            _deleted.append(id)
            _weights.removeAll { $0.id == id }
        }
    }

    func foreignWorkouts(in interval: DateInterval) async throws -> [ForeignWorkout] {
        let result = lock.withLock {
            _foreignReads.append(interval)
            return _foreign.filter { $0.start >= interval.start && $0.start < interval.end }
        }
        if failForeignWorkoutReads { throw NSError(domain: "FakeHealth", code: 6) }
        return result
    }

    func stepsAccess() async -> StepsAccess {
        let result = currentStepsAccess
        await onStepsAccessRead?()
        return result
    }

    var bodyProfileValue: HealthBodyProfile {
        get { lock.withLock { _bodyProfile } }
        set { lock.withLock { _bodyProfile = newValue } }
    }

    /// Without the group asked the fake gives nothing, as characteristic reads do before the sheet was shown.
    func bodyProfile() async -> HealthBodyProfile {
        lock.withLock { (_groupAccess[.bodyProfile] ?? .notAsked) == .asked ? _bodyProfile : .empty }
    }

    func dailyForeignNutrition(in interval: DateInterval, calendar: Calendar) async throws -> [DailyForeignNutrition] {
        lock.withLock { _nutritionReads.append(interval) }
        if failNutritionReads { throw NSError(domain: "FakeHealth", code: 3) }
        return lock.withLock {
            guard (_groupAccess[.foreignNutrition] ?? .notAsked) == .asked else { return [] }
            let foreign = _nutritionSamples.filter { !$0.isOwn && $0.day >= interval.start && $0.day < interval.end }
            let byDay = Dictionary(grouping: foreign) { calendar.startOfDay(for: $0.day) }
            return byDay.keys.sorted().map { start in
                let samples = byDay[start] ?? []
                return DailyForeignNutrition(start: start, intake: ForeignIntake(kcal: samples.reduce(0) { $0 + $1.kilocalories },
                                                                                  sources: Set(samples.map(\.sourceName)).sorted()))
            }
        }
    }

    /// Delay just the next snapshot, so a later read can finish first.
    func holdNextWeightRead(at gate: Gate) {
        onForeignWeightsRead = { [weak self] in
            self?.onForeignWeightsRead = nil
            await gate.wait()
        }
    }

    func foreignWeights(in interval: DateInterval) async throws -> [ForeignWeight] {
        let weights = lock.withLock { () -> [ForeignWeight] in
            guard _groupAccess[.body] == .asked else { return [] }
            return _foreignWeights.filter { $0.date >= interval.start && $0.date < interval.end }
        }
        if let onForeignWeightsRead { await onForeignWeightsRead() }
        return weights
    }

    var activeEnergy: [DailyActiveEnergy] {
        get { lock.withLock { _activeEnergy } }
        set { lock.withLock { _activeEnergy = newValue } }
    }
    var activeEnergyReads: [DateInterval] { lock.withLock { _activeEnergyReads } }

    /// Like HealthKit, a group that was not asked (or denied) gives no data instead of an error.
    func dailyActiveEnergy(in interval: DateInterval, calendar: Calendar) async throws -> [DailyActiveEnergy] {
        if failActiveEnergyReads { throw NSError(domain: "FakeHealth", code: 4) }
        return lock.withLock {
            _activeEnergyReads.append(interval)
            guard (_groupAccess[.activeEnergy] ?? .notAsked) == .asked else { return [] }
            return _activeEnergy.filter { $0.start >= interval.start && $0.start < interval.end }
        }
    }

    /// Groups start as not asked, like on a device that has never shown their sheet.
    func groupAccess(_ group: HealthAccessGroup) async -> HealthGroupAccess { lock.withLock { _groupAccess[group] ?? .notAsked } }

    func setGroupAccess(_ access: HealthGroupAccess, for group: HealthAccessGroup) {
        lock.withLock { _groupAccess[group] = access }
    }

    func groupRequests(_ group: HealthAccessGroup) -> Int { lock.withLock { _groupRequests[group] ?? 0 } }

    func requestAuthorization(for group: HealthAccessGroup) async throws {
        await suspendWhileSheetIsOpen()
        if failRequests { throw NSError(domain: "FakeHealth", code: 5) }
        lock.withLock {
            _groupRequests[group, default: 0] += 1
            if (_groupAccess[group] ?? .notAsked) == .notAsked { _groupAccess[group] = .asked }
            switch group {
            case .body: if (_writeAccess[.weight] ?? .notAsked) == .notAsked { _writeAccess[.weight] = .allowed }
            case .height: if (_writeAccess[.height] ?? .notAsked) == .notAsked { _writeAccess[.height] = .allowed }
            default: break
            }
        }
    }

    func requestStepsAuthorization() async throws {
        await suspendWhileSheetIsOpen()
        if failRequests { throw NSError(domain: "FakeHealth", code: 5) }
        lock.withLock {
            _stepsAuthorizationRequests += 1
            if _stepsAccess == .notAsked { _stepsAccess = .asked }
        }
    }

    func dailySteps(in interval: DateInterval, calendar: Calendar) async throws -> [DailySteps] {
        let result = lock.withLock {
            _stepsReads.append(interval)
            return _steps.filter { $0.start >= interval.start && $0.start < interval.end }
        }
        if let onStepsRead { await onStepsRead(interval) }
        if failStepReads { throw NSError(domain: "FakeHealth", code: 2) }
        return result
    }
}

@MainActor
extension FakeHealthStore: SleepHealthStoring {
    func requestSleepPermission(_ permission: SleepPermission) async throws {
        sleepPermissions.append(permission)
        if failRequests { throw CocoaError(.fileReadNoPermission) }
    }

    func sleepWriteAccess() async -> HealthWriteAccess {
        sleepChecks += 1
        let result = sleepAccess
        await sleepAccessGate?.wait()
        return result
    }

    func foreignSleep(in interval: DateInterval) async throws -> [HealthSleepInterval] {
        sleepReads.append(interval)
        let result = sleepSamples.filter { $0.start < interval.end && $0.end > interval.start }
        await sleepReadGate?.wait()
        if failSleepRead { throw CocoaError(.fileReadNoPermission) }
        return result
    }

    func saveTimeInBed(id: UUID, start: Date, end: Date, timeZoneID: String?, version: Int) async throws -> Bool {
        guard sleepAccess == .allowed else { return false }
        sleepWrites.append((id, start, end, version))
        if failWrites { throw CocoaError(.fileWriteUnknown) }
        return true
    }

    func deleteTimeInBed(id: UUID) async throws -> Bool {
        guard sleepAccess == .allowed else { return false }
        sleepDeletes.append(id)
        return true
    }
}
