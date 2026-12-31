import Foundation
import GitHubKit
import RemindersKit
import SwiftUI
import TagwerkCore

/// Simulator-only mode for the UI tests, enabled with the launch argument `-TagwerkUITest`.
/// It opens an in-memory SwiftData store (every launch starts fresh), creates the demo data including a
/// demo shopping list, never writes into the App Group container and turns animations off.
/// The argument is only read in debug builds for the simulator; everywhere else `isActive` is `false`,
/// so the mode can never be active on a device.
///
/// Two more arguments serve the accessibility audit: `-TagwerkUITestTextSize <size>` forces a Dynamic Type size
/// (e.g. `accessibility5`) and `-TagwerkUITestDark` forces dark mode, both only for the app, not for the simulator.
/// `-TagwerkUITestScreen <name>` opens a screen directly at launch (see `UITestScreen`).
/// `-TagwerkUITestNow HH:mm` pins the time on the day the app starts; `-TagwerkUITestNow yyyy-MM-ddTHH:mm` pins the
/// date as well, for the tests whose result depends on the weekday of the shown days. `-TagwerkUITestWeekday <1...7>` (1 = Sunday)
/// is the weekday that the parts of the app that offer something only on one weekday ("Tagesabschluss" offers the weekly planning
/// on Sundays) take for the day they show, so they look the same on every day of the run. The date itself does not move: models that
/// count with the real date (the task list) would otherwise show other tasks.
enum UITestMode {
    static let launchArgument = "-TagwerkUITest"
    static let textSizeArgument = "-TagwerkUITestTextSize"
    static let darkArgument = "-TagwerkUITestDark"
    static let clockArgument = "-TagwerkUITestNow"
    static let lockAuthenticationArgument = "-TagwerkUITestLockAuthentication"
    static let screenArgument = "-TagwerkUITestScreen"
    static let weekdayArgument = "-TagwerkUITestWeekday"
    /// `-TagwerkUITestRoute <path>`: the app handles the `tagwerk://` route (e.g. `plan/unplanned`) once at launch, as if a link or a
    /// widget had opened it, so a UI test reaches a route target without leaving the app.
    static let routeArgument = "-TagwerkUITestRoute"
    /// `-TagwerkUITestScan <pages>`: "Dokument scannen" delivers that many test pages instead of opening the document camera.
    static let scanArgument = "-TagwerkUITestScan"
    /// `-TagwerkUITestGitHubCatalog`: the search finds invented repositories and projects, as if GitHub were connected.
    static let githubCatalogArgument = "-TagwerkUITestGitHubCatalog"
    /// `-TagwerkUITestGitHubTasks`: a GitHub task source with the invented issues of "Beispiel-Projekt" is registered in the task list
    /// (in memory), so the cards of the board open in the editor, complete and reopen like the issues of a connected account. Without
    /// it there is no GitHub source in UI tests, which the other tests rely on (the sign-in, the catalog, the empty states).
    static let githubTasksArgument = "-TagwerkUITestGitHubTasks"
    static let jiraTasksArgument = "-TagwerkUITestJiraTasks"
    /// `-TagwerkUITestReadOnlyCalendar <title>`: the events of the calendar with that title count as read-only (the app cannot
    /// create a read-only calendar, but the page for subscribed calendars and invitations needs one to be tested).
    static let readOnlyCalendarArgument = "-TagwerkUITestReadOnlyCalendar"
    /// `-TagwerkUITestAdvice`: the daily advice is switched on in the demo data. Without it the advice is off in UI tests, so the
    /// extra row in "Planen" and the extra section in the morning sheet do not move the layout the other tests rely on.
    static let adviceArgument = "-TagwerkUITestAdvice"
    /// `-TagwerkUITestAdviceCard <number>`: the daily advice shows this card instead of the card of the real date, so the screens, the
    /// screenshots and the accepted audit findings of the advice do not change from day to day.
    static let adviceCardArgument = "-TagwerkUITestAdviceCard"
    /// `-TagwerkUITestReadingPlan`: the demo data holds a running Bible reading plan (Romans, 3 of 16 sections read, one reading day
    /// behind). Without it there is no plan, so the start sheet and the rows of the other Bible Study tests stay as they are.
    static let readingPlanArgument = "-TagwerkUITestReadingPlan"
    /// `-TagwerkUITestFriends`: the demo data holds ten invented friends with their contact history, and "Aus Kontakten auswählen …"
    /// hands over three fixed people instead of opening the picker of the system (which runs outside of the app and cannot be driven).
    /// Without it there are no friends, so the rows of "Aufgaben" keep their places for the other tests (the row "Freunde" itself is
    /// always there).
    static let friendsArgument = "-TagwerkUITestFriends"
    /// Adds the past meeting for the calendar suggestion tests.
    static let friendsCalendarArgument = "-TagwerkUITestFriendsCalendar"
    /// Adds older entries for the contact history search tests.
    static let friendsHistorySearchArgument = "-TagwerkUITestFriendsHistorySearch"
    /// `-TagwerkUITestProbe <name>`: "Planen" opens the sheet "Terminprobe" at launch with the draft or the state that the name stands
    /// for (see `EventProbeScenario`).
    static let probeArgument = "-TagwerkUITestProbe"
    /// `-TagwerkUITestFinance`: the demo data holds four invented accounts with balances, the module is switched on and its lock is
    /// off (the simulator has no Face ID prompt; `-TagwerkUITestLockAuthentication` turns the lock on with fixed answers). Without it
    /// the module is off and has no data, so the rows of "Aufgaben" and the settings stay as the other tests expect them.
    static let financeArgument = "-TagwerkUITestFinance"
    /// `-TagwerkUITestFinanceOff`: with `-TagwerkUITestFinance` the data exist but the module stays switched off (data present, module
    /// off: nothing of it may show).
    static let financeOffArgument = "-TagwerkUITestFinanceOff"
    /// `-TagwerkUITestFinanceStale`: the balances of the demo accounts date from 40 days ago (the notice about old balances).
    static let financeStaleArgument = "-TagwerkUITestFinanceStale"
    /// `-TagwerkUITestWaiting`: the demo data holds six local tasks with a waiting mark and two marks whose task is gone (one of them
    /// only shows with `-TagwerkUITestGitHubTasks`). Without it there are no marks, so every list looks like it did before "Warte auf"
    /// and the other UI tests keep their rows.
    static let waitingArgument = "-TagwerkUITestWaiting"
    /// `-TagwerkUITestPlannerDay`: today holds the day of the day planner mockups and nothing else: six open tasks planned for today
    /// (the demo events and reminders of today are left out) and two appointments, "Team-Jour-fixe" 10:00 to 10:30 in the calendar
    /// "Demo Gesperrt" (pass that title with `-TagwerkUITestReadOnlyCalendar`, so the appointment counts as locked) and "Zahnarzt" 16:00
    /// to 17:00. Use it with `-TagwerkUITestNow 08:30`. Without it the demo data stays as it is, so the other tests keep their screens.
    static let plannerDayArgument = "-TagwerkUITestPlannerDay"

    #if DEBUG && targetEnvironment(simulator)
    static var isActive: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }

    /// A week with one completed task and Health steps but no food, drinks or workouts.
    static var isSparseLogRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestSparseLog") }

    /// Show the ready preview without starting a real sensor or microphone.
    static var isChallengeReady: Bool { isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestChallengeReady") }

    /// Whether the daily advice stays on in this UI test run (`-TagwerkUITestAdvice`).
    static var isAdviceRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(adviceArgument) }

    /// Whether the demo data holds a reading plan (`-TagwerkUITestReadingPlan`).
    static var isReadingPlanRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(readingPlanArgument) }

    /// Whether the demo data holds friends and the contact picker is replaced (`-TagwerkUITestFriends`).
    static var isFriendsRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(friendsArgument) }
    static var isFriendsCalendarRequested: Bool { isFriendsRequested && ProcessInfo.processInfo.arguments.contains(friendsCalendarArgument) }
    static var isFriendsHistorySearchRequested: Bool {
        isFriendsRequested && ProcessInfo.processInfo.arguments.contains(friendsHistorySearchArgument)
    }

    /// The name of the scenario of `-TagwerkUITestProbe`, `nil` without the argument.
    static var probeScenario: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard isActive, let index = arguments.firstIndex(of: probeArgument), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Whether the demo data holds finance accounts (`-TagwerkUITestFinance`).
    static var isFinanceRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(financeArgument) }

    /// Whether the finance module stays switched off although it has data (`-TagwerkUITestFinanceOff`).
    static var isFinanceOffRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(financeOffArgument) }

    /// Whether the balances of the finance demo data are old (`-TagwerkUITestFinanceStale`).
    static var isFinanceStaleRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(financeStaleArgument) }

    /// Whether the demo data holds waiting marks (`-TagwerkUITestWaiting`).
    static var isWaitingRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(waitingArgument) }
    /// Whether today holds the day of the day planner mockups (`-TagwerkUITestPlannerDay`).
    static var isPlannerDayRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(plannerDayArgument) }

    /// Whether this UI test run has the in-memory GitHub task source (`-TagwerkUITestGitHubTasks`).
    static var isGitHubTasksRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(githubTasksArgument) }
    static var isJiraTasksRequested: Bool { isActive && ProcessInfo.processInfo.arguments.contains(jiraTasksArgument) }

    /// The card number that `-TagwerkUITestAdviceCard` names, `nil` without the argument.
    static var adviceCardOverride: Int? {
        let arguments = ProcessInfo.processInfo.arguments
        guard isActive, let index = arguments.firstIndex(of: adviceCardArgument), index + 1 < arguments.count else { return nil }
        return Int(arguments[index + 1])
    }

    // Resolve a time-only argument once. Crossing midnight must not separate the demo data from its planning day.
    private static let clock = LaunchClock(arguments: isActive ? ProcessInfo.processInfo.arguments : [],
                                           launchedAt: Date(), calendar: .tagwerk)

    static func now() -> Date { clock.now(realTime: Date()) }

    /// The weekday that `-TagwerkUITestWeekday` names, `nil` without the argument.
    static var weekdayOverride: Int? {
        let arguments = ProcessInfo.processInfo.arguments
        guard isActive, let index = arguments.firstIndex(of: weekdayArgument), index + 1 < arguments.count else { return nil }
        return Int(arguments[index + 1])
    }

    /// The fixed answers of the device check for the note lock: a comma separated list of `succeed` and `fail` ("succeed,fail":
    /// the first check passes, every later one fails); the last answer repeats. `nil` uses the system check.
    static var lockAuthentication: [Bool]? {
        let arguments = ProcessInfo.processInfo.arguments
        guard isActive, let index = arguments.firstIndex(of: lockAuthenticationArgument), index + 1 < arguments.count else { return nil }
        let answers = arguments[index + 1].split(separator: ",").compactMap { answer -> Bool? in
            switch answer {
            case "succeed": true
            case "fail": false
            default: nil
            }
        }
        return answers.isEmpty ? nil : answers
    }

    static var dynamicTypeSize: DynamicTypeSize? {
        let arguments = ProcessInfo.processInfo.arguments
        guard isActive, let index = arguments.firstIndex(of: textSizeArgument), index + 1 < arguments.count else { return nil }
        let sizes: [String: DynamicTypeSize] = ["xxxLarge": .xxxLarge, "accessibility1": .accessibility1, "accessibility2": .accessibility2,
                                                "accessibility3": .accessibility3, "accessibility4": .accessibility4,
                                                "accessibility5": .accessibility5]
        return sizes[arguments[index + 1]]
    }

    static var colorScheme: ColorScheme? {
        isActive && ProcessInfo.processInfo.arguments.contains(darkArgument) ? .dark : nil
    }

    /// The screen to open at launch; `nil` without the argument or with a name that is not known.
    static var screen: UITestScreen? {
        isActive ? UITestScreen.named(in: ProcessInfo.processInfo.arguments) : nil
    }

    /// The route of `-TagwerkUITestRoute`; `nil` without the argument and for a path that is no route.
    static var route: AppRoute? {
        let arguments = ProcessInfo.processInfo.arguments
        guard isActive, let index = arguments.firstIndex(of: routeArgument), index + 1 < arguments.count else { return nil }
        return AppRoute(rawValue: arguments[index + 1])
    }

    /// The number of test pages that stand in for the document camera, or `nil` for the real camera.
    static var scanPageCount: Int? {
        let arguments = ProcessInfo.processInfo.arguments
        guard isActive, let index = arguments.firstIndex(of: scanArgument), index + 1 < arguments.count else { return nil }
        return Int(arguments[index + 1]).map { min(max($0, 1), 10) }
    }

    /// The calendar store the planning model reads: the real one, or with `-TagwerkUITestReadOnlyCalendar` one that reports the
    /// events of the named calendar as read-only.
    @MainActor
    static func calendarStore(wrapping store: CalendarStore) -> CalendarStore {
        let arguments = ProcessInfo.processInfo.arguments
        guard isActive, let index = arguments.firstIndex(of: readOnlyCalendarArgument), index + 1 < arguments.count else { return store }
        return ReadOnlyCalendarStore(wrapping: store, calendarTitle: arguments[index + 1])
    }

    /// The invented repositories and projects of `-TagwerkUITestGitHubCatalog` (UI tests have no GitHub account), `nil` without it.
    static var githubCatalog: GitHubCatalog? {
        guard isActive, ProcessInfo.processInfo.arguments.contains(githubCatalogArgument) else { return nil }
        let status = ProjectField(id: "F", name: "Status", orderedOptions: ["Backlog", "Ready", "In progress", "Done"].map { ProjectFieldOption(id: $0, name: $0) })
        return GitHubCatalog(
            repositories: ["beispiel/app", "beispiel/studium"],
            projects: [ProjectInfo(id: "PVT_1", number: 1, title: "App", fields: [status], repositories: ["beispiel/app"]),
                       ProjectInfo(id: "PVT_2", number: 2, title: "Studium und Klausuren", fields: [], repositories: ["beispiel/studium"])],
            fetchedAt: Date())
    }
    #else
    static var isActive: Bool { false }
    static var isChallengeReady: Bool { false }
    static var isAdviceRequested: Bool { false }
    static var isReadingPlanRequested: Bool { false }
    static var isFriendsRequested: Bool { false }
    static var isFriendsCalendarRequested: Bool { false }
    static var isFriendsHistorySearchRequested: Bool { false }
    static var isFinanceRequested: Bool { false }
    static var isFinanceOffRequested: Bool { false }
    static var isFinanceStaleRequested: Bool { false }
    static var isWaitingRequested: Bool { false }
    static var isPlannerDayRequested: Bool { false }
    static var probeScenario: String? { nil }
    static var isGitHubTasksRequested: Bool { false }
    static var isJiraTasksRequested: Bool { false }
    static var adviceCardOverride: Int? { nil }
    static func now() -> Date { Date() }
    static var weekdayOverride: Int? { nil }
    static var lockAuthentication: [Bool]? { nil }
    static var dynamicTypeSize: DynamicTypeSize? { nil }
    static var colorScheme: ColorScheme? { nil }
    static var screen: UITestScreen? { nil }
    static var route: AppRoute? { nil }
    static var scanPageCount: Int? { nil }
    static var githubCatalog: GitHubCatalog? { nil }
    @MainActor
    static func calendarStore(wrapping store: CalendarStore) -> CalendarStore { store }
    #endif

    /// Prints a progress line of the app start in the UI test mode (and nowhere else). The console output of the app is part of the
    /// diagnostics of a CI run, so a start that stalls shows how far it got.
    static func trace(_ message: @autoclosure () -> String) {
        guard isActive else { return }
        print("UITestMode: \(message())")
    }

    struct LaunchClock {
        private let pinned: Date?

        init(arguments: [String], launchedAt: Date, calendar: Calendar) {
            guard let index = arguments.firstIndex(of: UITestMode.clockArgument), index + 1 < arguments.count else {
                pinned = nil
                return
            }
            pinned = UITestMode.pinnedClock(arguments[index + 1], today: launchedAt, calendar: calendar)
        }

        func now(realTime: @autoclosure () -> Date) -> Date { pinned ?? realTime() }
    }

    /// The date that a value of `-TagwerkUITestNow` names: "HH:mm" is that time on `today`, "yyyy-MM-ddTHH:mm" is that time on that date.
    /// `nil` for a value in any other form.
    static func pinnedClock(_ value: String, today: Date, calendar: Calendar) -> Date? {
        let halves = value.split(separator: "T", omittingEmptySubsequences: false).map(String.init)
        guard let timeText = halves.last, halves.count <= 2 else { return nil }
        let time = timeText.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard time.count == 2, let hour = time[0], let minute = time[1], (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var day = today
        if halves.count == 2 {
            let date = halves[0].split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
            guard date.count == 3, let year = date[0], let month = date[1], let dayOfMonth = date[2],
                  let parsed = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth)),
                  calendar.dateComponents([.year, .month, .day], from: parsed) == DateComponents(year: year, month: month, day: dayOfMonth)
            else { return nil }
            day = parsed
        }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }

    /// The weekday (1 = Sunday ... 7 = Saturday) a part of the app takes for a day: the pinned weekday of the UI test mode when it is
    /// a valid weekday, else the real one.
    static func weekday(actual: Int, pinned: Int?) -> Int {
        if let pinned, (1...7).contains(pinned) { return pinned }
        return actual
    }

    /// The weekday of a day for the parts of the app that offer something on one weekday only.
    static func weekday(of day: PlanDay, calendar: Calendar) -> Int {
        weekday(actual: day.weekday(in: calendar), pinned: weekdayOverride)
    }
}

/// Applies the text size and color scheme of the UI test mode; changes nothing without those launch arguments.
struct UITestAppearance: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        let narrow = UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestNarrow")
        let width402 = UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestWidth402")
        let sized = content.frame(width: narrow ? 320 : width402 ? 402 : nil).transformEnvironment(\.dynamicTypeSize) { size in
            if let forced = UITestMode.dynamicTypeSize { size = forced }
        }
        // A nil preference on a cover would clear the screen's own scheme, e.g. the night background of an alarm.
        if let scheme = UITestMode.colorScheme {
            sized.preferredColorScheme(scheme)
        } else {
            sized
        }
    }
}
