import Foundation

/// The meal slot of an entry, guessed from the time and changeable by the user (phase 3 design §5.1).
public enum MealKind: String, Sendable, Codable, CaseIterable, Hashable {
    case breakfast, lunch, dinner, snack

    public var displayName: String {
        switch self {
        case .breakfast: String(localized: "Frühstück", bundle: .module)
        case .lunch: String(localized: "Mittagessen", bundle: .module)
        case .dinner: String(localized: "Abendessen", bundle: .module)
        case .snack: String(localized: "Snack", bundle: .module)
        }
    }

    /// 05:00–10:29 breakfast, 11:30–14:29 lunch, 17:30–21:29 dinner, otherwise snack.
    public static func forTime(_ date: Date, calendar: Calendar) -> MealKind {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        switch minutes {
        case 300..<630: return .breakfast
        case 690..<870: return .lunch
        case 1050..<1290: return .dinner
        default: return .snack
        }
    }
}

/// Whether the values of a meal came from an AI estimate or were typed in.
public enum MealOrigin: String, Sendable, Codable, Hashable {
    case estimated, manual
}

/// One part of a meal. Values are per portion; `factor` scales them (quantity stepper).
public struct MealItem: Sendable, Hashable, Codable, Identifiable {
    /// Stable identity for lists; items stored before it existed get a new one when decoded.
    public var id: UUID
    public var name: String
    public var amount: String
    public var factor: Double
    public var kcalMin: Double
    public var kcal: Double
    public var kcalMax: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    /// Further nutrients per portion in grams; `nil` is unknown, never 0. Items stored before they existed decode as unknown.
    public var fiber: Double?
    public var sugar: Double?
    public var saturatedFat: Double?
    public var salt: Double?
    /// `true` while the values come from the AI; typing over them makes the item exact (shown without "~").
    public var isEstimated: Bool

    public init(name: String, amount: String, factor: Double = 1, kcalMin: Double, kcal: Double, kcalMax: Double,
                protein: Double, carbs: Double, fat: Double, fiber: Double? = nil, sugar: Double? = nil,
                saturatedFat: Double? = nil, salt: Double? = nil, isEstimated: Bool = false, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.amount = amount
        self.factor = factor
        self.kcalMin = kcalMin
        self.kcal = kcal
        self.kcalMax = kcalMax
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.saturatedFat = saturatedFat
        self.salt = salt
        self.isEstimated = isEstimated
    }

    /// The item with typed values: exact, so min, value and max are equal. The further nutrients stay as they are.
    public func overridden(kcal: Double, protein: Double, carbs: Double, fat: Double) -> MealItem {
        MealItem(name: name, amount: amount, factor: factor, kcalMin: kcal, kcal: kcal, kcalMax: kcal,
                 protein: protein, carbs: carbs, fat: fat, fiber: fiber, sugar: sugar, saturatedFat: saturatedFat, salt: salt,
                 isEstimated: false, id: id)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, amount, factor, kcalMin, kcal, kcalMax, protein, carbs, fat, fiber, sugar, saturatedFat, salt, isEstimated
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        amount = try container.decode(String.self, forKey: .amount)
        factor = try container.decodeIfPresent(Double.self, forKey: .factor) ?? 1
        kcalMin = try container.decode(Double.self, forKey: .kcalMin)
        kcal = try container.decode(Double.self, forKey: .kcal)
        kcalMax = try container.decode(Double.self, forKey: .kcalMax)
        protein = try container.decode(Double.self, forKey: .protein)
        carbs = try container.decode(Double.self, forKey: .carbs)
        fat = try container.decode(Double.self, forKey: .fat)
        fiber = try container.decodeIfPresent(Double.self, forKey: .fiber)
        sugar = try container.decodeIfPresent(Double.self, forKey: .sugar)
        saturatedFat = try container.decodeIfPresent(Double.self, forKey: .saturatedFat)
        salt = try container.decodeIfPresent(Double.self, forKey: .salt)
        isEstimated = try container.decodeIfPresent(Bool.self, forKey: .isEstimated) ?? false
    }

    /// The further nutrients of one portion.
    public var nutrients: NutrientValues {
        get { NutrientValues(fiber: fiber, sugar: sugar, saturatedFat: saturatedFat, salt: salt) }
        set {
            fiber = newValue.fiber
            sugar = newValue.sugar
            saturatedFat = newValue.saturatedFat
            salt = newValue.salt
        }
    }

    /// Value of a further nutrient scaled by the quantity factor; `nil` when unknown.
    public func totalNutrient(_ nutrient: Nutrient) -> Double? { nutrients[nutrient].map { $0 * factor } }

    public var totalKcal: Double { kcal * factor }
    public var totalKcalMin: Double { kcalMin * factor }
    public var totalKcalMax: Double { kcalMax * factor }
    public var totalProtein: Double { protein * factor }
    public var totalCarbs: Double { carbs * factor }
    public var totalFat: Double { fat * factor }

    /// Allowed quantity factors of the stepper.
    public static let factorRange: ClosedRange<Double> = 0.25...5
    public static let factorStep: Double = 0.25
}

/// A meal as the rules see it, independent of storage.
public struct MealValue: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var date: Date
    public var kind: MealKind
    public var title: String
    public var items: [MealItem]
    public var origin: MealOrigin

    public init(id: UUID, date: Date, kind: MealKind, title: String, items: [MealItem], origin: MealOrigin) {
        self.id = id
        self.date = date
        self.kind = kind
        self.title = title
        self.items = items
        self.origin = origin
    }

    public var kcal: Double { items.reduce(0) { $0 + $1.totalKcal } }
    public var kcalMin: Double { items.reduce(0) { $0 + $1.totalKcalMin } }
    public var kcalMax: Double { items.reduce(0) { $0 + $1.totalKcalMax } }
    public var protein: Double { items.reduce(0) { $0 + $1.totalProtein } }
    public var carbs: Double { items.reduce(0) { $0 + $1.totalCarbs } }
    public var fat: Double { items.reduce(0) { $0 + $1.totalFat } }
    /// Any item still carries AI values; totals are then shown with "~".
    public var hasEstimate: Bool { items.contains(where: \.isEstimated) }

    /// A further nutrient of the whole meal: the sum of the items that know it, `nil` when none does (not 0).
    public func nutrient(_ nutrient: Nutrient) -> Double? {
        let values = items.compactMap { $0.totalNutrient(nutrient) }
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    /// Every item of the meal has a value for the nutrient, so `nutrient(_:)` is the exact total.
    public func knowsNutrient(_ nutrient: Nutrient) -> Bool {
        !items.isEmpty && items.allSatisfy { $0.nutrients[nutrient] != nil }
    }
}

/// One water entry.
public struct DrinkValue: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var date: Date
    public var milliliters: Int

    public init(id: UUID, date: Date, milliliters: Int) {
        self.id = id
        self.date = date
        self.milliliters = milliliters
    }
}

/// The three portions of the quick buttons in the tab (mockup E4a), adjustable in Einstellungen › Erfassen.
///
/// The user's order is kept: the settings rows map one to one to the buttons, so sorting would swap rows while a value
/// is typed. Two equal portions are allowed.
public enum DrinkPresets {
    /// The portions before the user changes them.
    public static let defaults = [250, 330, 500]
    /// Same bounds as the amount fields of the drink sheet.
    public static let range = 50...2000
    /// Increment of the portion buttons in settings.
    public static let step = 10

    public static func clamped(_ milliliters: Int) -> Int {
        min(max(milliliters, range.lowerBound), range.upperBound)
    }

    /// Exactly `defaults.count` portions, each inside `range`: missing slots take the default, surplus values are dropped.
    public static func resolved(_ stored: [Int]) -> [Int] {
        defaults.indices.map { index in index < stored.count ? clamped(stored[index]) : defaults[index] }
    }
}

/// Workout types offered for manual entries (mockup E5a).
public enum WorkoutActivity: String, Sendable, Codable, CaseIterable, Hashable {
    case strength, running, cycling, walking, hiking, swimming, yoga, hiit, other

    public var displayName: String {
        switch self {
        case .strength: String(localized: "Krafttraining", bundle: .module)
        case .running: String(localized: "Laufen", bundle: .module)
        case .cycling: String(localized: "Radfahren", bundle: .module)
        case .walking: String(localized: "Gehen", bundle: .module)
        case .hiking: String(localized: "Wandern", bundle: .module)
        case .swimming: String(localized: "Schwimmen", bundle: .module)
        case .yoga: String(localized: "Yoga", bundle: .module)
        case .hiit: String(localized: "HIIT", bundle: .module)
        case .other: String(localized: "Sonstiges", bundle: .module)
        }
    }

    public var symbolName: String {
        switch self {
        case .strength: "dumbbell"
        case .running: "figure.run"
        case .cycling: "figure.outdoor.cycle"
        case .walking: "figure.walk"
        case .hiking: "figure.hiking"
        case .swimming: "figure.pool.swim"
        case .yoga: "figure.yoga"
        case .hiit: "figure.highintensity.intervaltraining"
        case .other: "figure.mixed.cardio"
        }
    }
}

/// A workout, either entered in Tagwerk (`isOwn`) or read from Health.
public struct WorkoutValue: Sendable, Hashable, Identifiable {
    public var id: String
    public var activity: WorkoutActivity
    public var start: Date
    public var minutes: Int
    public var kilocalories: Double?
    /// Name of the Health source ("Apple Watch"); `nil` for own entries.
    public var sourceName: String?
    public var isOwn: Bool
    /// Name of a Health workout type without a Tagwerk activity ("Rudern"); `nil` uses the activity name.
    public var customName: String?

    public init(id: String, activity: WorkoutActivity, start: Date, minutes: Int, kilocalories: Double?,
                sourceName: String?, isOwn: Bool, customName: String? = nil) {
        self.id = id
        self.activity = activity
        self.start = start
        self.minutes = minutes
        self.kilocalories = kilocalories
        self.sourceName = sourceName
        self.isOwn = isOwn
        self.customName = customName
    }

    public var displayName: String { customName ?? activity.displayName }
    public var end: Date { start.addingTimeInterval(TimeInterval(minutes * 60)) }
    public var interval: DateInterval { DateInterval(start: start, end: end) }
}

/// Totals of one day (own entries only, design E11).
public struct DayIntake: Sendable, Hashable {
    public var kcal: Double
    public var kcalMin: Double
    public var kcalMax: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    public var waterMilliliters: Int
    /// At least one meal value is an estimate; totals are shown with "~".
    public var hasEstimate: Bool
    /// Totals of the further nutrients with the number of meals that know them.
    public var fiber: NutrientSum
    public var sugar: NutrientSum
    public var saturatedFat: NutrientSum
    public var salt: NutrientSum

    public init(kcal: Double, kcalMin: Double, kcalMax: Double, protein: Double, carbs: Double, fat: Double,
                waterMilliliters: Int, hasEstimate: Bool, fiber: NutrientSum = .empty, sugar: NutrientSum = .empty,
                saturatedFat: NutrientSum = .empty, salt: NutrientSum = .empty) {
        self.kcal = kcal
        self.kcalMin = kcalMin
        self.kcalMax = kcalMax
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.waterMilliliters = waterMilliliters
        self.hasEstimate = hasEstimate
        self.fiber = fiber
        self.sugar = sugar
        self.saturatedFat = saturatedFat
        self.salt = salt
    }

    public subscript(nutrient: Nutrient) -> NutrientSum {
        switch nutrient {
        case .fiber: fiber
        case .sugar: sugar
        case .saturatedFat: saturatedFat
        case .salt: salt
        }
    }

    public static let empty = DayIntake(kcal: 0, kcalMin: 0, kcalMax: 0, protein: 0, carbs: 0, fat: 0, waterMilliliters: 0,
                                        hasEstimate: false)
}

/// Pure rules of the "Erfassen" tab (phase 3 design §5).
public enum IntakeRules {
    /// Workouts shorter than this do not count as a workout in the weekly review's count; minutes always count.
    public static let minimumWorkoutMinutes = 10
    /// Meals older than this are not offered for repeating.
    public static let repeatWindowDays = 30
    public static let repeatLimit = 8

    public static func dayIntake(meals: [MealValue], drinks: [DrinkValue]) -> DayIntake {
        DayIntake(kcal: meals.reduce(0) { $0 + $1.kcal },
                  kcalMin: meals.reduce(0) { $0 + $1.kcalMin },
                  kcalMax: meals.reduce(0) { $0 + $1.kcalMax },
                  protein: meals.reduce(0) { $0 + $1.protein },
                  carbs: meals.reduce(0) { $0 + $1.carbs },
                  fat: meals.reduce(0) { $0 + $1.fat },
                  waterMilliliters: drinks.reduce(0) { $0 + $1.milliliters },
                  hasEstimate: meals.contains { $0.hasEstimate },
                  fiber: nutrientSum(.fiber, of: meals), sugar: nutrientSum(.sugar, of: meals),
                  saturatedFat: nutrientSum(.saturatedFat, of: meals), salt: nutrientSum(.salt, of: meals))
    }

    /// Sum of one further nutrient over the meals: unknown values are skipped, and the result says how many meals knew it.
    public static func nutrientSum(_ nutrient: Nutrient, of meals: [MealValue]) -> NutrientSum {
        NutrientSum.combine(meals.map { NutrientSum.Part(value: $0.nutrient(nutrient), isComplete: $0.knowsNutrient(nutrient)) })
    }

    /// Start of the Monday-to-Sunday week containing `date`, regardless of the calendar's first weekday.
    public static func weekStart(containing date: Date, calendar: Calendar) -> Date {
        let day = PlanDay(date: date, calendar: calendar)
        let daysSinceMonday = (day.weekday(in: calendar) + 5) % 7
        return day.adding(days: -daysSinceMonday, calendar: calendar).startDate(in: calendar)
    }

    /// Training time of all workouts starting in `interval` (end exclusive), own and from Health, short ones included,
    /// so the day's list and its sum agree.
    public static func workoutMinutes(_ workouts: [WorkoutValue], in interval: DateInterval) -> Int {
        workouts.filter { $0.start >= interval.start && $0.start < interval.end }.reduce(0) { $0 + $1.minutes }
    }

    /// The first overlapping workout other than the one being edited. Touching endpoints do not overlap.
    public static func overlappingWorkout(_ interval: DateInterval, in workouts: [WorkoutValue],
                                          excluding editedID: String? = nil) -> WorkoutValue? {
        workouts.first { $0.id != editedID && $0.start < interval.end && interval.start < $0.end }
    }

    /// Lower-cased title without surrounding white space; groups repeated meals.
    public static func normalizedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// "Zuletzt und häufig": the latest meal of each title from the last 30 days, ranked by count, then recency.
    public static func repeatSuggestions(meals: [MealValue], hidden: Set<String>, filter: String, now: Date,
                                         calendar: Calendar, limit: Int = repeatLimit) -> [MealValue] {
        let cutoff = calendar.date(byAdding: .day, value: -repeatWindowDays, to: now) ?? now
        let query = normalizedTitle(filter)
        var groups: [String: (latest: MealValue, count: Int)] = [:]
        for meal in meals where meal.date >= cutoff && meal.date <= now {
            let key = normalizedTitle(meal.title)
            guard !key.isEmpty, !hidden.contains(key) else { continue }
            if let existing = groups[key] {
                groups[key] = (meal.date > existing.latest.date ? meal : existing.latest, existing.count + 1)
            } else {
                groups[key] = (meal, 1)
            }
        }
        // Count every occurrence, but search only the variant offered for repeating.
        return groups.values
            .filter { group in
                query.isEmpty || normalizedTitle(group.latest.title).contains(query)
                    || group.latest.items.contains { $0.name.lowercased().contains(query) }
            }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                if lhs.latest.date != rhs.latest.date { return lhs.latest.date > rhs.latest.date }
                return lhs.latest.title < rhs.latest.title
            }
            .prefix(limit)
            .map(\.latest)
    }
}

/// The AI answer for a meal estimate (JSON schema `meal_estimate`).
public struct MealEstimateOutput: Sendable, Hashable, Decodable {
    public struct Item: Sendable, Hashable, Decodable {
        public var name: String
        public var amount: String
        public var kcalMin: Double
        public var kcal: Double
        public var kcalMax: Double
        public var proteinG: Double
        public var carbsG: Double
        public var fatG: Double
        /// Fiber, sugar, saturated fat and salt in grams; `nil` when the model does not know the value (never 0).
        public var fiberG: Double?
        public var sugarG: Double?
        public var saturatedFatG: Double?
        public var saltG: Double?

        enum CodingKeys: String, CodingKey {
            case name, amount, kcal
            case kcalMin = "kcal_min"
            case kcalMax = "kcal_max"
            case proteinG = "protein_g"
            case carbsG = "carbs_g"
            case fatG = "fat_g"
            case fiberG = "fiber_g"
            case sugarG = "sugar_g"
            case saturatedFatG = "saturated_fat_g"
            case saltG = "salt_g"
        }

        /// The answer format is strict: every field must be present. The four further nutrients may be `null`; a missing key is an
        /// invalid answer (`decode` on an optional type throws for a missing key, `decodeIfPresent` would not).
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            amount = try container.decode(String.self, forKey: .amount)
            kcalMin = try container.decode(Double.self, forKey: .kcalMin)
            kcal = try container.decode(Double.self, forKey: .kcal)
            kcalMax = try container.decode(Double.self, forKey: .kcalMax)
            proteinG = try container.decode(Double.self, forKey: .proteinG)
            carbsG = try container.decode(Double.self, forKey: .carbsG)
            fatG = try container.decode(Double.self, forKey: .fatG)
            fiberG = try container.decode(Double?.self, forKey: .fiberG)
            sugarG = try container.decode(Double?.self, forKey: .sugarG)
            saturatedFatG = try container.decode(Double?.self, forKey: .saturatedFatG)
            saltG = try container.decode(Double?.self, forKey: .saltG)
        }
    }

    public var title: String
    public var items: [Item]

    /// Items above this value are treated as nonsense and dropped.
    public static let maximumItemKcal: Double = 5000
    public static let maximumItems = 20

    public static func decode(_ data: Data) throws -> MealEstimateOutput {
        try JSONDecoder().decode(MealEstimateOutput.self, from: data)
    }

    /// Clamps negative values, orders min ≤ value ≤ max, drops absurd items and caps the item count.
    /// `nil` when nothing usable is left ("Darin war kein Essen zu erkennen.").
    public func normalized() -> NormalizedMealEstimate? {
        let cleaned: [MealItem] = items.compactMap { item in
            let values = [item.kcalMin, item.kcal, item.kcalMax].map { max(0, $0) }
            guard let highest = values.max(), highest <= Self.maximumItemKcal else { return nil }
            let kcal = values[1]
            return MealItem(name: item.name.trimmingCharacters(in: .whitespacesAndNewlines),
                            amount: item.amount.trimmingCharacters(in: .whitespacesAndNewlines),
                            kcalMin: min(values[0], values[2], kcal), kcal: kcal, kcalMax: max(values[0], values[2], kcal),
                            protein: max(0, item.proteinG), carbs: max(0, item.carbsG), fat: max(0, item.fatG),
                            fiber: item.fiberG.map { max(0, $0) }, sugar: item.sugarG.map { max(0, $0) },
                            saturatedFat: item.saturatedFatG.map { max(0, $0) }, salt: item.saltG.map { max(0, $0) },
                            isEstimated: true)
        }
        guard !cleaned.isEmpty else { return nil }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return NormalizedMealEstimate(title: trimmedTitle.isEmpty ? cleaned[0].name : trimmedTitle,
                                      items: Array(cleaned.prefix(Self.maximumItems)))
    }
}

/// A checked AI estimate, ready for the editable preview.
public struct NormalizedMealEstimate: Sendable, Hashable {
    public var title: String
    public var items: [MealItem]

    public init(title: String, items: [MealItem]) {
        self.title = title
        self.items = items
    }
}
