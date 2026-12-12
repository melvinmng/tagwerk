import Foundation
import Testing
@testable import TagwerkCore

struct DayPlannerRulesTests {
    @Test func defaults_matchTheDecision() {
        let rules = DayPlannerRules()
        #expect(rules.variety == .light)
        #expect(rules.focusMinutes == 90)
        #expect(rules.recoveryMinutes == 0)
        #expect(rules.movement.isEnabled == false)
        #expect(rules == DayPlannerRules.standard)
    }

    @Test func varietyWeights_areZeroTwoSix() {
        #expect(Variety.off.weight == 0)
        #expect(Variety.light.weight == 2)
        #expect(Variety.strong.weight == 6)
    }

    @Test func constants_stayInOnePlace() {
        #expect(DayPlannerConstants.gridMinutes == 5)
        #expect(DayPlannerConstants.minimumBlockMinutes == 15)
        #expect(DayPlannerConstants.exhaustiveLimit == 7)
        #expect(DayPlannerConstants.defaultSeparationMinutes == 15)
    }

    @Test func movementDefaults_areWeekdaysFromThreeToFive() {
        let movement = MovementRule()
        #expect(movement.durationMinutes == 30)
        #expect(movement.windowStartMinutes == 15 * 60)
        #expect(movement.windowEndMinutes == 17 * 60)
        #expect(movement.weekdays == [2, 3, 4, 5, 6])
    }

    @Test func emptyJSON_givesTheDefaults() throws {
        let rules = try JSONDecoder().decode(DayPlannerRules.self, from: Data("{}".utf8))
        #expect(rules == DayPlannerRules.standard)
    }

    @Test func missingFields_keepTheirDefaults() throws {
        let json = #"{"variety":"strong"}"#
        let rules = try JSONDecoder().decode(DayPlannerRules.self, from: Data(json.utf8))
        #expect(rules.variety == .strong)
        #expect(rules.focusMinutes == 90)
        #expect(rules.movement == MovementRule())
    }

    @Test func unknownFields_areIgnored() throws {
        let json = #"{"variety":"off","focusMinutes":60,"futureField":{"a":1},"movement":{"isEnabled":true,"other":2}}"#
        let rules = try JSONDecoder().decode(DayPlannerRules.self, from: Data(json.utf8))
        #expect(rules.variety == .off)
        #expect(rules.focusMinutes == 60)
        #expect(rules.movement.isEnabled)
        #expect(rules.movement.durationMinutes == 30)
    }

    @Test func rules_roundTripThroughJSON() throws {
        var rules = DayPlannerRules()
        rules.variety = .strong
        rules.focusMinutes = 120
        rules.recoveryMinutes = 20
        rules.movement = MovementRule(isEnabled: true, durationMinutes: 45, windowStartMinutes: 14 * 60,
                                      windowEndMinutes: 18 * 60, weekdays: [2, 4])
        let data = try JSONEncoder().encode(rules)
        #expect(try JSONDecoder().decode(DayPlannerRules.self, from: data) == rules)
    }
}
