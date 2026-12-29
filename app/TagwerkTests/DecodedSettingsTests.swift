import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct DecodedSettingsTests {
    @Test func equalBytesDecodeOnceIncludingMissingAndInvalidValues() {
        let cache = CachedSetting<Data?, String?>()
        var calls = 0
        func read(_ bytes: Data?) -> String? {
            cache.value(for: bytes) { data in
                calls += 1
                return data.flatMap { try? JSONDecoder().decode(String.self, from: $0) }
            }
        }
        for _ in 0..<4 { #expect(read(nil) == nil) }
        for _ in 0..<4 { #expect(read(Data("invalid".utf8)) == nil) }
        for _ in 0..<4 { #expect(read(Data("\"value\"".utf8)) == "value") }
        #expect(calls == 3)
        #expect(read(nil) == nil)
        #expect(calls == 4)
    }

    @Test func restoredBytesReplaceCachedSettingsAndLegacyDefaultsFollowLeadTime() throws {
        let settings = AppSettings()
        settings.leadTimeMinutes = 60
        #expect(settings.reminderDefaults == .legacy(leadTimeMinutes: 60))
        settings.leadTimeMinutes = 45
        #expect(settings.reminderDefaults == .legacy(leadTimeMinutes: 45))
        settings.reminderDefaultsData = ReminderDefaults().encoded()
        #expect(settings.reminderDefaults == ReminderDefaults())
        settings.reminderDefaultsData = Data([0xff])
        #expect(settings.reminderDefaults == .legacy(leadTimeMinutes: 45))

        #expect(settings.weekSchedule == .standard)
        var schedule = WeekSchedule.standard
        schedule.hoursByWeekday[7] = WorkHours(startMinutes: 480, endMinutes: 600)
        settings.weekScheduleData = try JSONEncoder().encode(schedule)
        #expect(settings.weekSchedule == schedule)
        settings.weekScheduleData = nil
        #expect(settings.weekSchedule == .standard)
        #expect(!settings.dayPlannerSettings.aiRatingEnabled)
        settings.dayPlannerSettingsData = DayPlannerSettings(aiRatingEnabled: true).encoded
        #expect(settings.dayPlannerSettings.aiRatingEnabled)
        settings.dayPlannerSettingsData = Data([0xff])
        #expect(settings.dayPlannerSettings == DayPlannerSettings())

        let time = BibleStudyReminderTime(minutes: 540, weekdays: [2, 4])
        settings.bibleStudyReminderTimes = [time]
        #expect(settings.bibleStudyReminderTimes == [time])
        settings.bibleStudyReminderTimesData = nil
        #expect(settings.bibleStudyReminderTimes.isEmpty)
        settings.aiPlanningRules = ["A", "B", "C", "D", "E", "F"]
        #expect(settings.aiPlanningRules == ["A", "B", "C", "D", "E"])
        settings.aiPlanningRulesData = try JSONEncoder().encode(["G"])
        #expect(settings.aiPlanningRules == ["G"])
    }

    @Test func contactMigrationJiraAndLanguagesFollowTheirBackingValues() throws {
        let settings = AppSettings()
        let id = UUID()
        settings.gitHubContactLinksData = try JSONEncoder().encode(["sample": id])
        #expect(settings.remoteContactLinks == ["sample": .friend(id)])
        settings.remoteContactLinks = ["other": .addressBook(identifier: "test", name: "Example")]
        #expect(settings.remoteContactLinks == ["other": .addressBook(identifier: "test", name: "Example")])
        settings.gitHubContactLinksData = nil
        #expect(settings.remoteContactLinks.isEmpty)
        settings.jiraSelections = ["site": ["1"]]
        #expect(settings.jiraSelections == ["site": ["1"]])
        settings.jiraSelectionsData = try JSONEncoder().encode(["site": ["2"]])
        #expect(settings.jiraSelections == ["site": ["2"]])
        settings.voiceRecognitionLanguage = "de-DE"
        settings.dictationPlaceLanguagesData = ContentLanguages.encodePlaces(["notes": "en-US"])
        #expect(settings.dictationLanguage(at: .notes) == .english)
        settings.dictationPlaceLanguagesData = nil
        #expect(settings.dictationLanguage(at: .notes) == .german)
        settings.voiceRecognitionLanguage = "en-US"
        #expect(settings.dictationLanguage(at: .notes) == .english)
    }

    @Test func transientCacheIsLocalToEachFetchedModel() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let original = try AppSettings.current(in: container.mainContext)
        original.aiPlanningRules = ["A"]
        #expect(original.aiPlanningRules == ["A"])
        try container.mainContext.save()
        let otherContext = ModelContext(container)
        let fetched = try AppSettings.current(in: otherContext)
        #expect(fetched.decodedSettings.planningRules !== original.decodedSettings.planningRules)
        #expect(fetched.aiPlanningRules == ["A"])
        #expect(!otherContext.hasChanges)
        fetched.aiPlanningRules = ["B"]
        #expect(fetched.aiPlanningRules == ["B"])
        #expect(original.aiPlanningRules == ["A"])
    }
}
