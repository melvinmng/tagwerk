import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct WorkoutEnergyTests {
    private let german = Locale(identifier: "de_DE")
    private let english = Locale(identifier: "en_US")

    @Test(arguments: ["", " \t\n "])
    func blankInputCanBeSavedWithoutCalories(text: String) {
        let input = WorkoutEnergyInput(text, locale: german)
        #expect(input == .empty)
        #expect(input.error == nil)
        #expect(input.kilocalories == nil)
    }

    @Test func localizedNumbersKeepTheirValue() {
        #expect(WorkoutEnergyInput(" 240 ", locale: german).kilocalories == 240)
        #expect(WorkoutEnergyInput("240,25", locale: german).kilocalories == 240.25)
        #expect(WorkoutEnergyInput("240.25", locale: german).kilocalories == 240.25)
        #expect(WorkoutEnergyInput("240.25", locale: english).kilocalories == 240.25)
        #expect(WorkoutEnergyInput("240,25", locale: english).kilocalories == 240.25)
        #expect(WorkoutEnergyInput("1.234", locale: german).kilocalories == 1234)
        #expect(WorkoutEnergyInput("1,234", locale: english).kilocalories == 1234)
        #expect(WorkoutEnergyInput("1.234,5", locale: german).kilocalories == 1234.5)
        #expect(WorkoutEnergyInput("1,234.5", locale: english).kilocalories == 1234.5)
        #expect(WorkoutEnergyInput("0,25", locale: german).kilocalories == 0.25)
    }

    @Test(arguments: ["broken", "120 kcal", "1.23.4,5", "1,23,4.5", "0x1p5", "0", "-1", "nan", "inf", "1e-500"])
    func invalidInputHasAnError(text: String) {
        for locale in [german, english] {
            let input = WorkoutEnergyInput(text, locale: locale)
            #expect(input == .invalid)
            #expect(input.error != nil)
        }
    }

    @Test(arguments: ["1e309", "1e100", "999999999999999999999999999", String(Double(Int.max))])
    func outOfRangeInputHasAnError(text: String) {
        let input = WorkoutEnergyInput(text, locale: english)
        #expect(input == .outOfRange)
        #expect(input.error != nil)
    }

    @Test func existingCaloriesRoundTripWithoutLosingPrecision() {
        #expect(WorkoutEnergyInput.editingText(nil, locale: german).isEmpty)
        #expect(WorkoutEnergyInput.editingText(240, locale: german) == "240")
        #expect(WorkoutEnergyInput.editingText(239.006, locale: german) == "239,006")
        #expect(WorkoutEnergyInput.editingText(239.006, locale: english) == "239.006")
        for locale in [german, english] {
            for value in [1.234, 239.006, 0.25, Double.leastNonzeroMagnitude, Double(Int.max).nextDown] {
                let input = WorkoutEnergyInput(WorkoutEnergyInput.editingText(value, locale: locale), locale: locale)
                #expect(input.kilocalories == value)
                #expect(input.error == nil)
            }
        }
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude, Double(Int.max), 0, -4])
    func invalidExistingCaloriesStayVisibleForCorrection(value: Double) {
        let text = WorkoutEnergyInput.editingText(value, locale: german)
        #expect(!text.isEmpty)
        #expect(WorkoutEnergyInput(text, locale: german).error != nil)
        #expect(WorkoutEnergy.roundedKilocalories(value) == nil)
    }

    @Test func workoutDisplayAndBudgetUseTheirOwnRounding() {
        let plan = GoalPlan(validFrom: PlanDay(year: 2026, month: 12, day: 29), kcal: 2300,
                            waterMilliliters: 2000, stepsPerDay: 0, workoutMinutesPerWeek: 0)
        #expect(WorkoutEnergy.roundedKilocalories(0.25) == 0)
        #expect(WorkoutEnergy.roundedKilocalories(14.5) == 15)
        let active = ActiveEnergy.make(healthKcal: nil, ownWorkouts: [
            OwnWorkoutEnergy(kilocalories: 14.5, energyInHealth: false),
            OwnWorkoutEnergy(kilocalories: -.infinity, energyInHealth: false),
            OwnWorkoutEnergy(kilocalories: Double(Int.max), energyInHealth: false)
        ])
        #expect(active.unsyncedOwnKcal == 14.5)
        #expect(EnergyBudget.make(plan: plan, active: active, creditPercent: 100, eatenKcal: 0).credited == 10)
        let roundedUp = EnergyBudget.make(plan: plan, active: ActiveEnergy(healthKcal: 15), creditPercent: 100, eatenKcal: 0)
        #expect(roundedUp.credited == 20)
    }

    @Test func multipleLargeWorkoutsKeepTheDailyBudgetRepresentable() {
        let plan = GoalPlan(validFrom: PlanDay(year: 2026, month: 12, day: 29), kcal: 2300, carbsGrams: 250, fatGrams: 70,
                            waterMilliliters: 2000, stepsPerDay: 0, workoutMinutesPerWeek: 0)
        let energy = OwnWorkoutEnergy(kilocalories: Double(Int.max).nextDown, energyInHealth: false)
        let active = ActiveEnergy.make(healthKcal: nil, ownWorkouts: [energy, energy])
        #expect(active.total > Double(Int.max))
        let budget = EnergyBudget.make(plan: plan, active: active, creditPercent: 100, eatenKcal: 400, eatenIsEstimated: true)
        #expect(budget.credited > 0)
        #expect(budget.credited.isMultiple(of: 10))
        #expect(Int(exactly: Double(budget.budget)) != nil)
        #expect(!IntakeFormat.budgetEquation(budget, locale: english).remaining.isEmpty)
        #expect(IntakeFormat.kcalNumber(active.total, estimated: false, locale: english) != "–")
        #expect(EnergyBudget.make(plan: plan, active: active, creditPercent: 0, eatenKcal: 0).credited == 0)
    }
}
