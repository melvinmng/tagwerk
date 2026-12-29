import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The entries of the context menu on a task hit of the search (mockup SU1b).
struct SearchTaskMenuTests {
    private func issue(url: URL? = URL(string: "https://github.com/o/r/issues/1")) -> TaskItem {
        var item = makeTask("Login", source: .github)
        item.url = url
        return item
    }

    private func entries(_ item: TaskItem, isPlanned: Bool = false, isOffline: Bool = false) -> [SearchTaskMenu.Entry] {
        SearchTaskMenu.entries(for: item, isPlanned: isPlanned, isOffline: isOffline)
    }

    @Test func entries_localTask_hasNoGitHubEntry() {
        #expect(!entries(makeTask("Wäsche", source: .local)).contains(.openOnGitHub))
        #expect(!entries(makeTask("Anruf", source: .reminders)).contains(.openOnGitHub))
    }

    @Test func entries_issue_offersOpenOnGitHub() {
        #expect(entries(issue()).contains(.openOnGitHub))
    }

    @Test func remoteMenusSharePlanningFocusAndWaitingButUseTheRightLinkAndPermissions() {
        var jira = makeTask("Login", source: .jira)
        jira.url = URL(string: "https://team.example.invalid/browse/APP-1")
        for offline in [false, true] {
            for planned in [false, true] {
                for state: WaitingState in [.none, .dormant, .followUpDue, .dueReached] {
                    let git = SearchTaskMenu.entries(for: issue(), isPlanned: planned, isOffline: offline, waitingState: state)
                    let actual = SearchTaskMenu.entries(for: jira, isPlanned: planned, isOffline: offline, waitingState: state)
                    let expected: [SearchTaskMenu.Entry] = git.map { $0 == .openOnGitHub ? .openInJira : $0 }
                    #expect(actual == expected)
                    #expect(actual.contains(.complete) == !offline)
                    #expect(actual.contains(.startFocus))
                    #expect(actual.contains(.planTomorrow) == (state != .dormant))
                    #expect(actual.contains(state == .none ? .waitFor : .editWaiting))
                }
            }
        }
        jira.canToggleCompletion = false
        #expect(!entries(jira).contains(.complete))
        #expect(entries(issue()).contains(.complete))
    }

    @Test func entries_issueWithoutURL_hasNoGitHubEntry() {
        #expect(!entries(issue(url: nil)).contains(.openOnGitHub))
    }

    @Test func entries_plannedTask_offersShowInPlan() {
        let planned = entries(makeTask("Wäsche", source: .local), isPlanned: true)
        #expect(planned.contains(.showInPlan))
        #expect(!planned.contains(.showInTasks))
        let unplanned = entries(makeTask("Wäsche", source: .local), isPlanned: false)
        #expect(unplanned.contains(.showInTasks))
        #expect(!unplanned.contains(.showInPlan))
    }

    @Test func entries_offline_hasNoComplete_butPlanning() {
        let offline = entries(issue(), isOffline: true)
        #expect(!offline.contains(.complete))
        #expect(offline.contains(.planToday) && offline.contains(.planTomorrow) && offline.contains(.planOnDate))
        #expect(entries(issue(), isOffline: false).contains(.complete))
    }

    @Test func entries_completedTask_hasNoFocusStart() {
        var done = makeTask("Wäsche", source: .local)
        done.isCompleted = true
        #expect(!entries(done).contains(.startFocus))
        #expect(entries(makeTask("Wäsche", source: .local)).contains(.startFocus))
    }

    @Test func entries_orderMatchesTheMockup() {
        #expect(entries(issue(), isPlanned: false) == [
            .open, .showInTasks, .planToday, .planTomorrow, .planOnDate, .startFocus, .openOnGitHub, .complete,
        ])
        #expect(entries(makeTask("Wäsche", source: .local), isPlanned: true, isOffline: false) == [
            .open, .showInPlan, .planToday, .planTomorrow, .planOnDate, .startFocus, .complete,
        ])
    }

    @Test func searchTaskMenu_containsOnlySupportedActions() {
        let allowed: Set<SearchTaskMenu.Entry> = [
            .open, .showInTasks, .showInPlan, .planToday, .planTomorrow, .planOnDate, .startFocus, .openOnGitHub, .complete,
            .waitFor, .editWaiting, .openInJira,
        ]
        #expect(Set(SearchTaskMenu.Entry.allCases) == allowed)
        let items = [makeTask("Wäsche", source: .local), makeTask("Anruf", source: .reminders), issue()]
        let waitingStates: [WaitingState?] = [nil, WaitingState.none, .dormant, .followUpDue, .dueReached]
        for item in items {
            for planned in [true, false] {
                for offline in [true, false] {
                    for waitingState in waitingStates {
                        let actions = SearchTaskMenu.entries(for: item, isPlanned: planned, isOffline: offline, waitingState: waitingState)
                        #expect(Set(actions).isSubset(of: allowed))
                    }
                }
            }
        }
    }

    @Test func plannedAnnouncement_namesTodayTomorrowAndOtherDays() {
        let calendar = testCalendar()
        let today = PlanDay(year: 2026, month: 11, day: 18)
        #expect(SearchTaskMenu.plannedAnnouncement(day: today, today: today, calendar: calendar) == "Für heute eingeplant")
        #expect(SearchTaskMenu.plannedAnnouncement(day: PlanDay(year: 2026, month: 11, day: 19), today: today, calendar: calendar)
                == "Für morgen eingeplant")
        let other = SearchTaskMenu.plannedAnnouncement(day: PlanDay(year: 2026, month: 11, day: 21), today: today, calendar: calendar)
        #expect(other.hasPrefix("Eingeplant für "))
        #expect(other.contains("21"))
    }

    @Test func openHitWithoutMark_offersWaitFor() {
        let list = SearchTaskMenu.entries(for: makeTask("Wäsche", source: .local), isPlanned: false, isOffline: false, waitingState: WaitingState.none)
        #expect(list.contains(.waitFor) && !list.contains(.editWaiting))
        // Between planning and the focus start, so the entries before it keep their order.
        #expect(list == [.open, .showInTasks, .planToday, .planTomorrow, .planOnDate, .waitFor, .startFocus, .complete])
    }

    @Test func dormantHit_keepsNavigationAndEditingWithoutPlanning() {
        let task = makeTask("Wäsche", source: .local)
        for planned in [false, true] {
            let list = SearchTaskMenu.entries(for: task, isPlanned: planned, isOffline: false, waitingState: .dormant)
            #expect(list == [.open, planned ? .showInPlan : .showInTasks, .editWaiting, .startFocus, .complete])
        }
    }

    @Test func reachedFollowUpOrDueDate_restoresAllPlanningActions() {
        for state in [WaitingState.followUpDue, .dueReached] {
            let list = SearchTaskMenu.entries(for: makeTask("Wäsche", source: .local), isPlanned: false, isOffline: false, waitingState: state)
            #expect(list == [.open, .showInTasks, .planToday, .planTomorrow, .planOnDate, .editWaiting, .startFocus, .complete])
        }
    }

    @Test func externalDependencyWithFutureFollowUp_staysPlannableOffline() {
        var task = issue()
        task.blockerLogins = ["mira"]
        task.openBlockerReferences = ["o/r#2"]
        let today = PlanDay(year: 2026, month: 12, day: 30)
        let mark = WaitingInfo(personName: "Mira", note: "", followUp: PlanDay(year: 2026, month: 12, day: 31),
                               since: today, isGitHubFollowUp: true)
        let state = WaitingRule.state(of: mark, due: task.due, today: today)
        let list = SearchTaskMenu.entries(for: task, isPlanned: false, isOffline: true, waitingState: state)
        #expect(list.contains(.planToday) && list.contains(.planTomorrow) && list.contains(.planOnDate))
    }

    @Test func recurringOrCompletedHit_offersNeither() {
        let recurring = SearchTaskMenu.entries(for: makeTask("Wäsche", source: .local), isPlanned: false, isOffline: false,
                                               waitingState: WaitingState.none, isRecurring: true)
        #expect(!recurring.contains(.waitFor) && !recurring.contains(.editWaiting))
        var done = makeTask("Wäsche", source: .local)
        done.isCompleted = true
        let completed = SearchTaskMenu.entries(for: done, isPlanned: false, isOffline: false, waitingState: WaitingState.none)
        #expect(!completed.contains(.waitFor) && !completed.contains(.editWaiting))
    }

    @Test func offline_stillOffersWaitFor() {
        let list = SearchTaskMenu.entries(for: issue(), isPlanned: false, isOffline: true, waitingState: WaitingState.none)
        #expect(list.contains(.waitFor))
    }
}
