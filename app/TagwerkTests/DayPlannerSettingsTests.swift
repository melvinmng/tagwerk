import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The settings of the day planner in `AppSettings`: defaults, storing, the list defaults and the backup of the field.
@MainActor
struct DayPlannerSettingsTests {
    let container: ModelContainer
    let settings: AppSettings

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
    }

    @Test func withoutStoredData_theRulesAreTheStandardRules() {
        #expect(settings.dayPlannerSettingsData == nil)
        #expect(settings.dayPlannerRules == .standard)
        #expect(settings.dayPlannerRules.variety == .light)
        #expect(settings.dayPlannerRules.focusMinutes == 90)
        #expect(settings.dayPlannerRules.recoveryMinutes == 0)
        #expect(settings.loadDefaults.isEmpty)
        #expect(!settings.aiLoadRatingEnabled, "AI rating is off by default (DT11a)")
    }

    @Test func rules_areStoredAndReadBack() {
        var rules = DayPlannerRules.standard
        rules.variety = .strong
        rules.focusMinutes = 120
        rules.recoveryMinutes = 15
        rules.movement = MovementRule(isEnabled: true, durationMinutes: 45, windowStartMinutes: 720,
                                      windowEndMinutes: 840, weekdays: [1, 4, 7])
        settings.dayPlannerRules = rules
        #expect(settings.dayPlannerSettingsData != nil)
        #expect(settings.dayPlannerRules == rules)
    }

    @Test func listDefaults_areStoredPerContainerID() {
        settings.setLoadDefault(.high, forContainer: "work")
        settings.setLoadDefault(.low, forContainer: "home")
        #expect(settings.loadDefaults == ["work": .high, "home": .low])
        #expect(settings.loadDefault(forContainer: "work") == .high)
        #expect(settings.loadDefault(forContainer: "other") == nil)
    }

    @Test func listDefault_nilRemovesTheEntry() {
        settings.setLoadDefault(.high, forContainer: "work")
        settings.setLoadDefault(nil, forContainer: "work")
        #expect(settings.loadDefaults.isEmpty)
        #expect(settings.loadDefault(forContainer: "work") == nil)
    }

    @Test func changingTheRules_keepsTheListDefaultsAndTheAISwitch() {
        settings.setLoadDefault(.medium, forContainer: "work")
        settings.aiLoadRatingEnabled = true
        var rules = settings.dayPlannerRules
        rules.variety = .off
        settings.dayPlannerRules = rules
        #expect(settings.loadDefault(forContainer: "work") == .medium)
        #expect(settings.aiLoadRatingEnabled)
        #expect(settings.dayPlannerRules.variety == .off)
    }

    @Test func storedJSON_withMissingFieldsTakesTheDefaults() throws {
        settings.dayPlannerSettingsData = Data(#"{"rules":{"variety":"strong"}}"#.utf8)
        #expect(settings.dayPlannerRules.variety == .strong)
        #expect(settings.dayPlannerRules.focusMinutes == 90)
        #expect(settings.loadDefaults.isEmpty && !settings.aiLoadRatingEnabled)
    }

    @Test func storedJSON_ignoresUnknownFieldsAndUnknownLevels() {
        settings.dayPlannerSettingsData = Data(#"{"future":1,"loadDefaults":{"work":"high","home":"extreme"}}"#.utf8)
        #expect(settings.loadDefaults == ["work": .high], "a level this version does not know counts as no default")
    }

    @Test func storedJSON_thatIsDamagedReadsAsTheStandard() {
        settings.dayPlannerSettingsData = Data("not json".utf8)
        #expect(settings.dayPlannerRules == .standard)
        #expect(settings.loadDefaults.isEmpty)
    }

    // MARK: Backup

    @Test func backup_carriesTheSettingsOfThePlanner() throws {
        var rules = DayPlannerRules.standard
        rules.variety = .strong
        rules.focusMinutes = 60
        settings.dayPlannerRules = rules
        settings.setLoadDefault(.high, forContainer: "work")
        let data = try JSONEncoder().encode(AppSettingsBackup(settings))
        let target = try ModelContainerFactory.make(inMemory: true)
        let targetSettings = try AppSettings.current(in: target.mainContext)
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: targetSettings)
        #expect(targetSettings.dayPlannerRules == rules)
        #expect(targetSettings.loadDefaults == ["work": .high])
    }

    @Test func backup_ofDefaultSettings_restoresTheDefaultsOverCustomOnes() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(settings))
        let target = try ModelContainerFactory.make(inMemory: true)
        let targetSettings = try AppSettings.current(in: target.mainContext)
        targetSettings.setLoadDefault(.high, forContainer: "work")
        try JSONDecoder().decode(AppSettingsBackup.self, from: data).apply(to: targetSettings)
        #expect(targetSettings.loadDefaults.isEmpty)
    }

    @Test func backup_withoutTheField_keepsTheSettingsOfTheDevice() throws {
        let data = try JSONEncoder().encode(AppSettingsBackup(settings))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["dayPlannerSettingsData"] = nil
        let older = try JSONDecoder().decode(AppSettingsBackup.self, from: JSONSerialization.data(withJSONObject: object))
        let target = try ModelContainerFactory.make(inMemory: true)
        let targetSettings = try AppSettings.current(in: target.mainContext)
        targetSettings.setLoadDefault(.low, forContainer: "home")
        older.apply(to: targetSettings)
        #expect(targetSettings.loadDefaults == ["home": .low])
    }
}
