import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The UI test mode changes the store and the demo data; it must never be on by accident.
struct UITestModeTests {
    @Test func inactiveWithoutArgument() {
        #expect(!ProcessInfo.processInfo.arguments.contains(UITestMode.launchArgument))
        #expect(!UITestMode.isActive)
    }

    @Test func inMemoryStore_opensWithTheFullSchema() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        #expect(container.configurations.first?.isStoredInMemoryOnly == true)
        #expect(container.schema.entities.count == ModelContainerFactory.schema.entities.count)
    }

    // MARK: Direct jump to a screen (-TagwerkUITestScreen)

    @Test func screenArgument_namesTheKnownScreens() {
        let names = ["settings.languages", "settings.ai.voice", "settings.capture", "settings.shopping", "settings.siri",
                     "settings.finance", "github.repositoryPicker", "github.projectPicker"]
        let allNames = UITestScreen.allCases.map(\.rawValue)
        #expect(Set(names).isSubset(of: Set(allNames)))
        let destinations = SettingsDestination.allCases.count + ShareTarget.allCases.count
            + WakeChallenge.allCases.count + UITestLayoutPage.allCases.count
        #expect(Set(allNames).count == destinations + 3)
        for kind in WakeChallenge.allCases {
            let screen = UITestScreen.challenge(kind)
            #expect(screen.isSheet && screen.settingsPath.isEmpty)
        }
        for target in ShareTarget.allCases {
            let screen = UITestScreen.share(target)
            #expect(screen.settingsPath.isEmpty)
            #expect(screen.isSheet)
        }
        for name in allNames {
            let screen = UITestScreen.named(in: ["-TagwerkUITest", UITestMode.screenArgument, name])
            #expect(screen?.rawValue == name)
        }
    }

    @Test func screenArgument_unknownNameMissingValueAndMissingArgumentGiveNoScreen() {
        #expect(UITestScreen.named(in: [UITestMode.screenArgument, "settings.unknown"]) == nil)
        #expect(UITestScreen.named(in: [UITestMode.screenArgument]) == nil)
        #expect(UITestScreen.named(in: ["-TagwerkUITest"]) == nil)
        // The value belongs to the argument that precedes it, not to any other argument.
        #expect(UITestScreen.named(in: ["settings.siri", UITestMode.screenArgument]) == nil)
    }

    @Test func screenArgument_isIgnoredOutsideTheUITestMode() {
        // The unit test host runs without `-TagwerkUITest`: whatever the arguments say, the app must not jump anywhere.
        #expect(UITestMode.screen == nil)
    }

    @Test func pickerScreens_areSheetsWithoutASettingsPage() {
        #expect(UITestScreen.githubRepositoryPicker.isSheet && UITestScreen.githubProjectPicker.isSheet)
        #expect(UITestScreen.githubLabelPicker.isSheet && UITestScreen.githubLabelPicker.settingsPath.isEmpty)
        #expect(UITestScreen.githubRepositoryPicker.settingsPath.isEmpty)
        #expect(!UITestScreen.settings(.siri).isSheet)
    }

    @Test func settingsScreens_openTheirPageOnTheSettingsStack() {
        for page in SettingsDestination.allCases {
            let screen = UITestScreen(rawValue: "settings.\(page.rawValue)")
            #expect(screen?.settingsPath == page.path)
        }
        #expect(UITestScreen.settings(.languages).settingsPath == [.languages])
        // The voice settings sit one level below "KI".
        #expect(UITestScreen.settings(.aiVoice).settingsPath == [.ai, .aiVoice])
        #expect(UITestScreen.settings(.capture).settingsPath == [.capture])
        #expect(UITestScreen.settings(.shopping).settingsPath == [.shopping])
        #expect(UITestScreen.settings(.siri).settingsPath == [.siri])
        #expect(UITestScreen.settings(.finance).settingsPath == [.finance])
    }

    // MARK: Pinned clock (-TagwerkUITestNow)

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    @Test func pinnedClock_timeOnly_keepsTheDateOfToday() {
        let today = berlin.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 15, minute: 45))!
        let pinned = UITestMode.pinnedClock("09:30", today: today, calendar: berlin)
        #expect(pinned == berlin.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 9, minute: 30)))
    }

    @Test func pinnedMorningKeepsItsPlanningDayAcrossMidnightWhileAnUnpinnedClockAdvances() throws {
        let start = try #require(berlin.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 23, minute: 59)))
        let nextDay = start.addingTimeInterval(120)
        let morning = try #require(berlin.date(bySettingHour: 9, minute: 30, second: 0, of: start))
        let arguments = [UITestMode.clockArgument, "09:30"]
        let fixed = UITestMode.LaunchClock(arguments: arguments, launchedAt: start, calendar: berlin)
        #expect(fixed.now(realTime: start) == morning)
        #expect(fixed.now(realTime: nextDay) == morning)

        let live = UITestMode.LaunchClock(arguments: [], launchedAt: start, calendar: berlin)
        #expect(live.now(realTime: start) == start)
        #expect(live.now(realTime: nextDay) == nextDay)
        let relaunched = UITestMode.LaunchClock(arguments: arguments, launchedAt: nextDay, calendar: berlin)
        #expect(berlin.isDate(relaunched.now(realTime: nextDay), inSameDayAs: nextDay))
    }

    @Test func pinnedClock_withDate_pinsTheDayAndTheTime() {
        let today = berlin.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 15, minute: 45))!
        let pinned = UITestMode.pinnedClock("2026-11-21T09:30", today: today, calendar: berlin)
        #expect(pinned == berlin.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 9, minute: 30)))
        // 2026-11-21 is a Saturday.
        #expect(pinned.map { berlin.component(.weekday, from: $0) } == 7)
    }

    @Test func pinnedClock_malformedValues_giveNil() {
        let today = Date()
        for value in ["", "9", "09:30:00", "25:00", "09:61", "T09:30", "2026-11-21T", "2026-13-01T09:30", "2026-02-30T09:30",
                      "2026-11T09:30", "2026-11-21T09:30T10:00", "abc"] {
            #expect(UITestMode.pinnedClock(value, today: today, calendar: berlin) == nil, "\(value)")
        }
    }

    // MARK: Pinned weekday (-TagwerkUITestWeekday)

    @Test func weekday_withoutPin_isTheActualOne() {
        for actual in 1...7 { #expect(UITestMode.weekday(actual: actual, pinned: nil) == actual) }
    }

    @Test func weekday_pinned_replacesTheActualOneOnEveryDay() {
        for actual in 1...7 { #expect(UITestMode.weekday(actual: actual, pinned: 1) == 1) }
        #expect(UITestMode.weekday(actual: 2, pinned: 7) == 7)
    }

    @Test func weekday_pinnedOutsideTheRange_isIgnored() {
        #expect(UITestMode.weekday(actual: 4, pinned: 0) == 4)
        #expect(UITestMode.weekday(actual: 4, pinned: 8) == 4)
        #expect(UITestMode.weekday(actual: 4, pinned: -1) == 4)
    }

    @Test func weekdayOfDay_withoutArgument_followsTheCalendar() {
        // The unit test host runs without `-TagwerkUITest`: the pin is never active there. 2026-11-22 is a Sunday, 2026-11-23 a Monday,
        // in a calendar with a fixed time zone, so the result does not depend on the zone of the machine.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        #expect(UITestMode.weekdayOverride == nil)
        #expect(UITestMode.weekday(of: PlanDay(year: 2026, month: 11, day: 22), calendar: calendar) == 1)
        #expect(UITestMode.weekday(of: PlanDay(year: 2026, month: 11, day: 23), calendar: calendar) == 2)
    }
}
