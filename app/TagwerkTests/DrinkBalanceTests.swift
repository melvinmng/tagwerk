import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct DrinkBalanceTests {
    private let container: ModelContainer
    private let model: CaptureModel
    private let earlierDay: PlanDay

    init() throws {
        let calendar = Calendar.tagwerk
        let today = PlanDay(year: 2026, month: 11, day: 18)
        let earlierDay = today.adding(days: -1, calendar: calendar)
        let now = today.date(wallMinutes: 12 * 60, calendar: calendar)
        self.earlierDay = earlierDay

        container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.countsForeignNutrition = true
        let intake = IntakeStore(context: context)
        intake.addDrink(DrinkValue(id: UUID(), date: earlierDay.date(wallMinutes: 10 * 60, calendar: calendar), milliliters: 750))

        let goals = GoalStore(context: context, settings: settings, calendar: calendar, now: { now })
        for (day, waterGoal) in [(earlierDay, 1800), (today, 2400)] {
            goals.adopt(GoalPlan(validFrom: day, kcal: 2000, waterMilliliters: waterGoal, stepsPerDay: 8000, workoutMinutesPerWeek: 150))
        }

        let dayHealth = DayHealthStore(context: context, now: { now })
        dayHealth.record(DayHealth(day: earlierDay, activeKcal: nil, creditPercent: 50,
                                   foreign: ForeignIntake(waterMilliliters: 499.6, sources: ["Test source"])), isToday: false)
        let health = FakeHealthStore()
        let budgets = DayBudgets(intake: intake, goals: goals, dayHealth: dayHealth, health: health, settings: settings,
                                 calendar: calendar, now: { now })
        let mirror = HealthMirror(store: intake, health: health, now: { now })
        model = CaptureModel(store: intake, mirror: mirror, health: health, settings: settings, budgets: budgets,
                             calendar: calendar, now: { now }, waitsForHealth: true)
    }

    @Test func earlierDayUsesItsGoalAndOnlyTheHealthWaterCountedByTheDayView() async {
        #expect(DrinkBalance(figures: model.figures, adding: 250).goalMilliliters == 2400)
        #expect(model.show(earlierDay))

        let counted = DrinkBalance(figures: model.figures, adding: 250)
        #expect(counted.currentMilliliters == 1250)
        #expect(counted.countedHealthMilliliters == 500)
        #expect(counted.goalMilliliters == 1800)
        #expect(counted.projectedMilliliters == 1500)
        #expect(counted.goalStatus == .remaining(300))
        #expect(model.drinks.map(\.milliliters) == [750])

        model.settings.countsForeignNutrition = false
        await model.reload()
        let ownOnly = DrinkBalance(figures: model.figures, adding: 250)
        #expect(model.figures.health?.foreign.waterMilliliters == 499.6)
        #expect(ownOnly.currentMilliliters == 750)
        #expect(ownOnly.countedHealthMilliliters == nil)
        #expect(ownOnly.goalMilliliters == 1800)
        #expect(ownOnly.projectedMilliliters == 1000)
        #expect(ownOnly.goalStatus == .remaining(800))
    }

    @Test func projectionDistinguishesBelowAtAndAboveTheGoal() {
        #expect(model.show(earlierDay))
        let figures = model.figures
        #expect(DrinkBalance(figures: figures, adding: 500).goalStatus == .remaining(50))
        #expect(DrinkBalance(figures: figures, adding: 550).goalStatus == .reached)
        #expect(DrinkBalance(figures: figures, adding: 600).goalStatus == .exceeded)
    }
}
