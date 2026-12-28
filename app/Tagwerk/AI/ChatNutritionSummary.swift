import Foundation
import TagwerkCore

extension ChatMetric {
    func value(in meal: MealValue) -> Double? {
        guard !meal.items.isEmpty else { return nil }
        let value: Double
        switch self {
        case .protein: value = meal.protein
        case .calories: value = meal.kcal
        case .fat: value = meal.fat
        case .carbs: value = meal.carbs
        case .water: return nil
        }
        return value.isFinite && value >= 0 ? value : nil
    }
}

/// A missing meal or drink is unknown. A recorded zero is valid, including for a protein comparison.
struct ChatNutritionSummary {
    struct Sample {
        let day: PlanDay
        let value: Double?
        let estimated: Bool
    }

    let metric: ChatMetric
    let samples: [Sample]

    init(period: ChatPeriod, metric: ChatMetric, meals: [MealValue], drinks: [DrinkValue], calendar: Calendar) {
        self.metric = metric
        if metric == .water {
            let grouped = Dictionary(grouping: drinks) { PlanDay(date: $0.date, calendar: calendar) }
            samples = period.days.map { day in
                let amounts = (grouped[day] ?? []).filter { $0.milliliters >= 0 }
                return Sample(day: day, value: amounts.isEmpty ? nil : amounts.reduce(0.0) { $0 + Double($1.milliliters) },
                              estimated: false)
            }
        } else {
            let grouped = Dictionary(grouping: meals) { PlanDay(date: $0.date, calendar: calendar) }
            samples = period.days.map { day in
                let entries = grouped[day] ?? []
                let values = entries.compactMap { metric.value(in: $0) }
                let total = values.reduce(0, +)
                let valid = !values.isEmpty && values.count == entries.count && total.isFinite
                return Sample(day: day, value: valid ? total : nil, estimated: valid && entries.contains(where: \.hasEstimate))
            }
        }
    }

    @MainActor
    func report(_ mode: ChatPeriodReport, storedPlan: (PlanDay) -> GoalPlan?) -> String {
        let known = samples.compactMap(\.value)
        var result: [String: Any] = [
            "metric": metric.rawValue, "basis": "logged entries only",
            "recorded_days": known.count, "missing_days": samples.count - known.count,
            "estimated_days": samples.filter(\.estimated).count
        ]
        switch mode {
        case .sum:
            let sum = known.reduce(0, +)
            if !known.isEmpty, sum.isFinite { result["sum"] = sum }
        case .trend:
            result["days"] = samples.map { sample -> [String: Any] in
                var row: [String: Any] = ["date": AIPlanner.dayString(sample.day)]
                if let value = sample.value {
                    row["value"] = value
                    row["estimated"] = sample.estimated
                } else {
                    row["value"] = NSNull()
                }
                return row
            }
        case .proteinGoal:
            guard metric == .protein else { return AppTools.error("Only protein has a minimum goal comparison.") }
            var reached = 0, below = 0
            for sample in samples {
                guard let amount = sample.value, let plan = storedPlan(sample.day), plan.validFrom <= sample.day,
                      let grams = plan.proteinGrams, grams > 0 else { continue }
                if amount >= Double(grams) { reached += 1 } else { below += 1 }
            }
            result["goal_basis"] = "stored plans effective on each day, not a record of past settings"
            result["missing_goal_days_with_entries"] = known.count - reached - below
            if reached + below > 0 {
                result["days_at_or_above_target"] = reached
                result["days_below_target"] = below
            }
        }
        return AppTools.json(result)
    }

    @MainActor
    static func topMeals(_ meals: [MealValue], metric: ChatMetric, limit: Int, calendar: Calendar) -> String {
        guard metric != .water, (1...5).contains(limit) else { return AppTools.error("Invalid meal query.") }
        let rows = meals.compactMap { meal -> (meal: MealValue, value: Double)? in
            guard let amount = metric.value(in: meal) else { return nil }
            return (meal, amount)
        }.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            if lhs.meal.date != rhs.meal.date { return lhs.meal.date < rhs.meal.date }
            return lhs.meal.id.uuidString < rhs.meal.id.uuidString
        }
        let selected = rows.prefix(limit).map { row -> [String: Any] in
            let day = PlanDay(date: row.meal.date, calendar: calendar)
            return ["date": AIPlanner.dayString(day), "kind": row.meal.kind.rawValue,
                    "value": row.value, "estimated": row.meal.hasEstimate]
        }
        return AppTools.json(["metric": metric.rawValue, "meals": selected, "basis": "logged entries only"])
    }
}

extension ChatDayData {
    func nutritionSummary(_ period: ChatPeriod, metric: ChatMetric, mode: ChatPeriodReport, calendar: Calendar) -> String {
        let meals = metric == .water ? [] : intake.meals(in: period.interval)
        let drinks = metric == .water ? intake.drinks(in: period.interval) : []
        return ChatNutritionSummary(period: period, metric: metric, meals: meals, drinks: drinks, calendar: calendar)
            .report(mode, storedPlan: storedPlan)
    }
}
