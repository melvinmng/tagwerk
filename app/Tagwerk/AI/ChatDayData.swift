import AIKit
import Foundation
import TagwerkCore

/// Only user-entered records. DayBudgets.plan reads goals, never the HealthKit-adjusted budget.
@MainActor
struct ChatDayData {
    let intake: IntakeStore
    let plan: (PlanDay) -> GoalPlan?
    let storedPlan: (PlanDay) -> GoalPlan?
    let habits: HabitsModel
    let routines: RoutineStore
    let focus: FocusStore
    let foods: FoodStore

    static let definitions: [ToolDefinition] = {
        let day = AppTools.string("YYYY-MM-DD, null for today", nullable: true)
        return [
            AppTools.tool("read_nutrition", "Local daily nutrient totals and water, nutrition targets, or both for a comparison. No Apple Health imports.", [
                "day": day, "scope": AppTools.enumeration(["totals", "goals", "comparison"])
            ]),
            AppTools.tool("find_food", "Nutrition facts of matching saved foods.", ["query": AppTools.string()]),
            AppTools.tool("read_training", "Local workouts and activity targets for a day, no Apple Health imports.", ["day": day]),
            AppTools.tool("read_weight", "Manually recorded weights in kg for a day.", ["day": day]),
            AppTools.tool("read_habits", "Manual habits and completion for a day.", ["day": day]),
            AppTools.tool("read_routines", "Morning and evening completion and checklist count for a day.", ["day": day]),
            AppTools.tool("read_focus", "Completed focus sessions and total focused time for a day.", ["day": day])
        ]
    }()

    func read(_ name: String, args: AppTools.Arguments, day: PlanDay, calendar: Calendar) -> String {
        let interval = DateInterval(start: day.startDate(in: calendar), end: day.adding(days: 1, calendar: calendar).startDate(in: calendar))
        var result: [String: Any] = ["day": AIPlanner.dayString(day), "source": "Tagwerk only"]
        switch name {
        case "read_nutrition":
            guard let scope = args.string("scope"), ["goals", "totals", "comparison"].contains(scope) else {
                return AppTools.error("Specify goals, totals or comparison.")
            }
            if scope != "totals", let goal = plan(day), goal.validFrom <= day {
                let targets: [String: Int?] = ["base_kcal": goal.kcal, "protein_g": goal.proteinGrams,
                    "carbs_g": goal.carbsGrams, "fat_g": goal.fatGrams, "fiber_g": goal.fiberGrams,
                    "sugar_limit_g": goal.sugarLimitGrams, "water_ml": goal.waterMilliliters]
                result["goals"] = targets.compactMapValues { $0 }
            } else if scope != "totals" {
                result["goals"] = NSNull()
            }
            if scope != "goals" {
                let meals = intake.meals(on: day, calendar: calendar).filter { !$0.items.isEmpty }
                let drinks = intake.drinks(on: day, calendar: calendar)
                let totals = IntakeRules.dayIntake(meals: meals, drinks: drinks)
                var values: [String: Any] = ["meal_count": meals.count]
                if !meals.isEmpty {
                    values["kcal"] = totals.kcal
                    values["protein_g"] = totals.protein
                    values["carbs_g"] = totals.carbs
                    values["fat_g"] = totals.fat
                    values["estimated"] = totals.hasEstimate
                }
                if !drinks.isEmpty { values["water_ml"] = totals.waterMilliliters }
                for (key, sum) in [("fiber_g", totals.fiber), ("sugar_g", totals.sugar), ("salt_g", totals.salt),
                                   ("saturated_fat_g", totals.saturatedFat)] {
                    if let value = sum.value { values[key] = ["value": value, "meals_known": sum.known] }
                }
                result["totals"] = values
            }
        case "find_food":
            guard let query = args.string("query"), query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else {
                return AppTools.error("Enter at least two characters of a food name.")
            }
            let matches = foods.search(query).prefix(10).map { food -> [String: Any] in
                var row: [String: Any] = ["name": food.name, "kcal": food.kcal, "reference": String(describing: food.reference)]
                row["protein_g"] = food.protein
                row["fat_g"] = food.fat
                row["carbs_g"] = food.carbs
                return row
            }
            return AppTools.json(["foods": matches])
        case "read_training":
            if let goal = plan(day), goal.validFrom <= day {
                result["targets"] = ["steps_per_day": goal.stepsPerDay, "minutes_per_week": goal.workoutMinutesPerWeek,
                                     "active_kcal_per_day": goal.activeKcalPerDay]
            }
            result["workouts"] = intake.workouts(in: interval).filter(\.isOwn).map { workout -> [String: Any] in
                var row: [String: Any] = ["activity": workout.activity.rawValue, "minutes": workout.minutes]
                row["kcal"] = workout.kilocalories
                return row
            }
        case "read_weight": result["kg"] = intake.weights(in: interval).map(\.kilograms)
        case "read_habits":
            result["manual_habits"] = habits.rows(for: day).filter { $0.habit.source == .manual }.map {
                ["name": $0.habit.name, "done": $0.isFulfilled] as [String: Any]
            }
        case "read_routines":
            let value = routines.day(day)
            result["morning_done"] = value.startCompletedAt != nil
            result["evening_done"] = value.closeCompletedAt != nil
            result["checked"] = value.checkedItemIDs.count
        case "read_focus":
            let sessions = focus.finishedSessions(in: interval)
            result["sessions"] = sessions.count
            result["focused_seconds"] = sessions.reduce(0) { $0 + $1.focusedSeconds }
        default: return AppTools.error("Unsupported day query.")
        }
        return AppTools.json(result)
    }
}
