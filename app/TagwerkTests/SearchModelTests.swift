import Foundation
import Observation
import Testing
import GitHubKit
import TagwerkCore
@testable import Tagwerk

/// Stand-in for everything the search reads; records calls so tests can count them.
@MainActor
final class SearchProbe {
    var tasks: [TaskItem] = [makeTask("Statistik lernen", source: .local), makeTask("Mathe Übung", source: .local)]
    var events: [CalendarEvent]? = []
    var eventsByCall: [[CalendarEvent]] = []
    var calendarTitle = "Uni"
    var planned: Set<TaskID> = []
    var marked: Set<String> = []
    var selectedCalendars: Set<String>?
    private(set) var nameReads = 0
    private(set) var planReads = 0
    private(set) var deadlineBatches: [[String]] = []
    var completed: [CompletedTask] = []
    var books: [BookSearchItem] = []
    var notes: [NoteSearchItem] = []
    var shopping: [ShoppingSearchItem] = []
    /// What the settings index answers for a text; the texts asked are recorded.
    var settingsHits: [SettingsSearchItem] = []
    private(set) var settingsTexts: [String] = []
    /// The repositories and projects of the GitHub account; `nil` = GitHub not connected. The reads are counted.
    var githubTargets: [GitHubTargetSearchItem]?
    var githubTargetLoadFails = false
    var githubTargetsEnabled = true
    var githubTargetGate: Gate?
    private(set) var githubTargetReads = 0
    var gate: Gate?
    /// `nil` = GitHub not connected.
    var online: Result<[OnlineIssue], IssueSearchError>?
    var onlineGate: Gate?
    /// `nil` = no shopping list set up.
    var checkedOff: [String]?
    private(set) var onlineTexts: [String] = []
    private(set) var eventIntervals: [DateInterval] = []
    private(set) var completedCalls = 0
    private(set) var sleeps: [Duration] = []

    func sources() -> SearchSources {
        var sources = SearchSources(
            openTasks: { self.tasks },
            events: { interval in
                self.eventIntervals.append(interval)
                if let gate = self.gate { await gate.wait() }
                if !self.eventsByCall.isEmpty { return self.eventsByCall.removeFirst() }
                return self.events
            },
            calendarNames: {
                self.nameReads += 1
                return ["cal": self.calendarTitle]
            },
            completedTasks: {
                self.completedCalls += 1
                return self.completed
            },
            deadlineEventIDs: { events in
                let ids = events.map(\.id)
                self.deadlineBatches.append(ids)
                return self.marked.intersection(ids)
            },
            plannedTaskIDs: {
                self.planReads += 1
                return self.planned
            },
            notes: { self.notes },
            shopping: { self.shopping },
            settings: { text in
                self.settingsTexts.append(text)
                return self.settingsHits
            })
        sources.selectedCalendars = { self.selectedCalendars }
        if githubTargets != nil {
            sources.githubTargetsEnabled = { self.githubTargetsEnabled }
            sources.githubTargets = {
                self.githubTargetReads += 1
                let response = self.githubTargetLoadFails ? nil : self.githubTargets
                await self.githubTargetGate?.wait()
                return response
            }
        }
        if checkedOff != nil {
            sources.checkOffShopping = { id in
                self.checkedOff?.append(id)
                self.shopping.removeAll { $0.id == id }
            }
        }
        if online != nil {
            sources.searchOnline = { text in
                self.onlineTexts.append(text)
                if let gate = self.onlineGate { await gate.wait() }
                return try self.online!.get()
            }
        }
        return sources
    }

    func model() -> SearchModel {
        SearchModel(sources: sources(), now: testNow, calendar: testCalendar(), sleep: { self.sleeps.append($0) })
    }
}

func searchEvent(_ title: String, id: String? = nil, start: Date, recurring: Bool = false) -> CalendarEvent {
    var event = CalendarEvent(id: id ?? title, externalID: nil, calendarID: "cal", title: title, start: start,
                              end: start.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
    event.isRecurring = recurring
    return event
}

@MainActor
struct SearchModelTests {
    let probe = SearchProbe()
    let calendar = testCalendar()

    private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int, _ hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth, hour: hour))!
    }

    private func titles(_ results: SearchResults) -> [String] {
        results.sections.flatMap(\.rows).compactMap { row in
            switch row {
            case .event(let row, _): row.event.title
            case .task(let item, _): item.title
            case .completed(let group, _): group.latest.item.title
            case .online(let issue): issue.title
            case .note(let note, _): note.text.split(separator: "\n").first.map(String.init) ?? note.text
            case .book(let item, _): item.title
            case .friend(let item, _): item.name
            case .shopping(let item, _): item.name
            case .setting(let item): item.title
            case .githubTarget(let item): item.title
            }
        }
    }

    @Test func removedBookMetadataCannotReturnFromABackgroundMatch() async {
        let gate = Gate()
        var sources = probe.sources()
        sources.books = { probe.books }
        let model = SearchModel(sources: sources, now: testNow, calendar: calendar, sleep: { delay in
            if delay != SearchModel.debounce { await gate.wait() }
        })
        model.text = "warm"
        await model.settle()
        probe.books = (0..<120).map { BookSearchItem(bookID: String($0), bookTitle: "Nordlicht", pages: 1...8) }
        model.text = "Nordlicht"
        await gate.waitUntilEntered()
        probe.books = []
        gate.open()
        await model.settle()
        #expect(model.results.isEmpty)
        #expect(probe.onlineTexts.isEmpty)
    }

    @Test func delayedMatchPublishesOnlyTheLatestQueryAndDiscardsClosedWork() async {
        let gate = Gate()
        let model = SearchModel(sources: probe.sources(), now: testNow, calendar: calendar, sleep: { delay in
            if delay != SearchModel.debounce { await gate.wait() }
        })
        model.text = "statistik"
        await model.settle()
        #expect(titles(model.results) == ["Statistik lernen"])
        probe.tasks += (0..<120).map { makeTask("Planning \($0)", source: .local) }
        model.text = "Planning"
        await gate.waitUntilEntered()
        #expect(model.isMatching && model.results.isEmpty)
        model.text = "Planning 11"
        model.text = "Mathe"
        gate.open()
        await model.settle()
        #expect(titles(model.results) == ["Mathe Übung"])
        #expect(!model.isMatching)
        model.text = "Planning"
        model.text = "x"
        #expect(!model.isMatching && model.results.isEmpty)
        model.text = "Planning"
        model.close()
        await model.settle()
        #expect(model.isClosed && model.results.isEmpty && !model.isMatching)
        #expect(probe.onlineTexts.isEmpty)
    }

    @Test func sourceRevisionChangeDiscardsAConcealedPassageBeforePublication() async {
        let gate = Gate()
        let id = UUID()
        let timestamp = testNow()
        var sources = probe.sources()
        sources.snapshotValidator = {
            let snapshot = probe.notes
            return { snapshot == probe.notes }
        }
        let model = SearchModel(sources: sources, now: testNow, calendar: calendar, sleep: { delay in
            if delay != SearchModel.debounce { await gate.wait() }
        })
        model.text = "warm"
        await model.settle()
        probe.tasks = (0..<100).map { makeTask("Plan \($0)", source: .local) }
        probe.notes = [NoteSearchItem(id: id, text: "Log\nSynthetic passage", kindLabel: "Diary", updatedAt: timestamp,
                                      scanText: "Synthetic attachment")]
        model.text = "synthetic"
        await gate.waitUntilEntered()
        probe.notes = [NoteSearchItem(id: id, text: "Log", kindLabel: "Diary", updatedAt: timestamp, isConcealed: true)]
        gate.open()
        await model.settle()
        #expect(model.results.isEmpty)
        model.text = "Log"
        await model.settle()
        #expect(titles(model.results) == ["Log"])
        #expect(!String(describing: model.results).contains("Synthetic"))
    }

    @Test func loadedCalendarAndReminderRecordsDisappearWhenAccessIsRevoked() async {
        let access = SearchProbe()
        probe.events = [searchEvent("Event sample", start: day(2026, 11, 25))]
        probe.tasks = [makeTask("Reminder sample", source: .reminders), makeTask("Local sample", source: .local)]
        probe.shopping = [ShoppingSearchItem(id: "shopping", name: "Shopping sample", quantity: "1")]
        var sources = probe.sources()
        sources.calendarAccess = { access.events != nil }
        sources.remindersAccess = { access.events != nil }
        let model = SearchModel(sources: sources, now: testNow, calendar: calendar, sleep: { _ in })
        model.text = "sample"
        await model.settle()
        #expect(Set(titles(model.results)) == ["Event sample", "Reminder sample", "Local sample", "Shopping sample"])
        access.events = nil
        model.refreshAccess()
        #expect(model.eventState == .noAccess)
        #expect(titles(model.results) == ["Local sample"])
    }

    @Test(arguments: [false, true])
    func changingSelectedCalendarsDuringAnExtensionReloadsBothWindows(expand: Bool) async {
        await verifySelectionChange(extending: true, expand: expand)
    }

    @Test(arguments: [false, true])
    func changingSelectedCalendarsDuringARefetchReloadsBothWindows(expand: Bool) async {
        await verifySelectionChange(extending: false, expand: expand)
    }

    private func verifySelectionChange(extending: Bool, expand: Bool) async {
        let gate = Gate()
        let recent = day(2026, 11, 25), earlier = day(2025, 11, 15)
        var events: [CalendarEvent] = []
        for id in ["a", "b"] {
            for (period, start) in [("new", recent), ("old", earlier)] {
                var event = searchEvent("Meeting \(id) \(period)", start: start)
                event.calendarID = id
                events.append(event)
            }
        }
        let records = events
        probe.selectedCalendars = ["a"]
        probe.marked = Set(records.map(\.id))
        var sources = probe.sources()
        var calls: [(DateInterval, Set<String>?)] = []
        sources.events = { interval in
            // The store only returns what was selected at the start of this particular fetch.
            let ids = probe.selectedCalendars
            calls.append((interval, ids))
            let visible = records.filter { interval.contains($0.start) && (ids?.contains($0.calendarID) ?? true) }
            if calls.count == (extending ? 2 : 4) { await gate.wait() }
            return visible
        }
        let model = SearchModel(sources: sources, now: testNow, calendar: calendar, sleep: { _ in })
        model.text = "meeting"
        await model.settle()
        #expect(titles(model.results) == ["Meeting a new"])
        if !extending { await model.extendWindow() }
        let pending = Task {
            if extending { await model.extendWindow() } else { await model.refresh() }
        }
        await gate.waitUntilEntered()
        let updated: Set<String> = expand ? ["a", "b"] : ["b"]
        probe.selectedCalendars = updated
        let batches = probe.deadlineBatches.count
        gate.open()
        await pending.value
        await model.settle()
        let expected = Set(records.filter { updated.contains($0.calendarID) }.map(\.id))
        #expect(Set(titles(model.results)) == expected)
        #expect(model.deadlineEventIDs == expected)
        #expect(probe.deadlineBatches.dropFirst(batches).map { Set($0) } == [expected])
        #expect(calls.count == (extending ? 4 : 6))
        #expect(calls.suffix(2).allSatisfy { $0.1 == updated })
        #expect(calls.suffix(2).map(\.0) == calls.prefix(2).map(\.0))
        probe.selectedCalendars = ["a"]
        model.evaluate()
        await model.settle()
        #expect(Set(titles(model.results)) == ["Meeting a new", "Meeting a old"])
    }

    @Test func lostPermissionDuringAWindowExtensionDiscardsBothCalendarResults() async {
        probe.events = [searchEvent("Meeting now", start: day(2026, 11, 25))]
        let access = SearchProbe()
        var sources = probe.sources()
        sources.calendarAccess = { access.events != nil }
        let model = SearchModel(sources: sources, now: testNow, calendar: calendar, sleep: { _ in })
        model.text = "meeting"
        await model.settle()
        #expect(titles(model.results) == ["Meeting now"])
        let gate = Gate()
        probe.gate = gate
        probe.events = [searchEvent("Meeting earlier", start: day(2025, 11, 15))]
        let pending = Task { await model.extendWindow() }
        await gate.waitUntilEntered()
        access.events = nil
        gate.open()
        await pending.value
        await model.settle()
        #expect(model.eventState == .noAccess)
        #expect(model.results.isEmpty && model.deadlineEventIDs.isEmpty)
    }

    @Test func resultMetadataIsBatchedAcrossRowsAndPagesAndRefreshedAfterChanges() async throws {
        let events = (0...SearchModel.pageSize).map { searchEvent("Studium \($0)", start: testNow()) }
        let task = makeTask("Studium planen", source: .local)
        probe.tasks = [task]
        probe.events = events
        probe.marked = [events[0].id]
        probe.planned = [task.id]
        let model = probe.model()
        model.text = "Studium"
        await model.settle()
        let section = try #require(model.results.sections.first { $0.rows.count == events.count })
        #expect(probe.planReads == 1)
        for _ in 0..<3 {
            for event in events { #expect(model.calendarName(of: event) == "Uni") }
            #expect(model.deadlineEventIDs == [events[0].id])
            #expect(model.plannedTaskIDs.contains(task.id))
            model.showMore(section.kind)
        }
        #expect(probe.nameReads == 1)
        #expect(probe.deadlineBatches == [events.map(\.id)])
        model.text = "Stud"
        #expect(probe.planReads == 1)
        #expect(probe.nameReads == 1 && probe.deadlineBatches.count == 1)
        probe.calendarTitle = "Kurs"
        probe.marked = [events[1].id]
        probe.planned = []
        await model.refresh()
        #expect(model.calendarName(of: events[1]) == "Kurs")
        #expect(model.deadlineEventIDs == [events[1].id])
        #expect(probe.nameReads == 2 && probe.deadlineBatches.count == 2)
        #expect(probe.planReads == 2)
        #expect(model.plannedTaskIDs.isEmpty)
        probe.events = nil
        await model.refresh()
        #expect(model.calendarName(of: events[0]) == nil)
        #expect(model.deadlineEventIDs.isEmpty)
    }

    @Test func settingsHitsComeFromTheSourceWithTheTypedText() async {
        probe.settingsHits = [SettingsSearchItem(id: "capture.kilocalories", title: "Kalorien (Grundziel)", pathText: "Erfassen")]
        let model = probe.model()
        defer { model.close() }
        model.text = "kalorien"
        await model.settle()
        #expect(model.results.sections.map(\.kind) == [.settings])
        #expect(probe.settingsTexts.last == "kalorien")
        #expect(titles(model.results) == ["Kalorien (Grundziel)"])
    }

    private func rankedSettings(_ count: Int) -> [SettingsSearchItem] {
        (1...count).reversed().map { SettingsSearchItem(id: "s\($0)", title: "Setting \($0)", pathText: "") }
    }

    @Test func allEightSettingsHitsAreVisibleInSourceOrder() async throws {
        let hits = rankedSettings(8)
        probe.settingsHits = hits
        let model = probe.model()
        defer { model.close() }
        model.text = "kalorien"
        await model.settle()
        let section = try #require(model.results.sections.first { $0.kind == .settings })
        #expect(model.visibleRows(in: section).map(\.id) == hits.map { "setting-\($0.id)" })
        #expect(model.hiddenCount(in: section) == 0)
    }

    @Test func settingsUseTheSharedPagingAndNotifyTheView() async throws {
        let hits = rankedSettings(53)
        probe.settingsHits = hits
        let model = probe.model()
        defer { model.close() }
        model.text = "kalorien"
        await model.settle()
        let section = try #require(model.results.sections.first { $0.kind == .settings })
        let ids = hits.map { "setting-\($0.id)" }

        #expect(model.visibleRows(in: section).map(\.id) == Array(ids.prefix(25)))
        #expect(model.hiddenCount(in: section) == 28)
        let flag = ChangeFlag()
        withObservationTracking { _ = model.visibleRows(in: section) } onChange: { flag.fire() }

        model.showMore(.settings)
        #expect(flag.fired)
        #expect(model.visibleRows(in: section).map(\.id) == Array(ids.prefix(50)))
        #expect(model.hiddenCount(in: section) == 3)

        model.showMore(.settings)
        #expect(model.visibleRows(in: section).map(\.id) == ids)
        #expect(model.hiddenCount(in: section) == 0)

        model.text = "kalorien grundziel"
        await model.settle()
        let nextSection = try #require(model.results.sections.first { $0.kind == .settings })
        #expect(model.visibleRows(in: nextSection).map(\.id) == Array(ids.prefix(25)))
    }

    @Test func settingsAreNotAskedBelowTwoCharactersNorUnderAFilter() async {
        probe.settingsHits = [SettingsSearchItem(id: "x", title: "Fokus-Timer", pathText: "")]
        probe.tasks = [makeTask("Fokus-Aufgabe", source: .local)]
        probe.events = [searchEvent("Fokus-Termin", start: day(2026, 11, 30))]
        let model = probe.model()
        defer { model.close() }
        model.text = "f"
        #expect(probe.settingsTexts.isEmpty)
        model.text = "fo"
        await model.settle()
        #expect(model.results.sections.map(\.kind) == [.upcomingEvents, .openTasks, .settings])
        let settingsTexts = probe.settingsTexts
        let eventsRead = probe.eventIntervals.count

        model.filter = .tasks
        #expect(model.results.sections.map(\.kind) == [.openTasks])
        model.filter = .events
        #expect(model.results.sections.map(\.kind) == [.upcomingEvents])
        #expect(probe.settingsTexts == settingsTexts)
        #expect(probe.eventIntervals.count == eventsRead)
    }

    private func repository(_ fullName: String) -> GitHubTargetSearchItem {
        let parts = fullName.split(separator: "/").map(String.init)
        return GitHubTargetSearchItem(kind: .repository, targetID: fullName, title: parts[1], ownerText: parts[0])
    }

    @Test func githubTargetsAreReadOnceNoMatterHowOftenTheTextChanges() async {
        probe.githubTargets = [repository("octo/statistik-app"), repository("octo/notizen")]
        let model = probe.model()
        for text in ["st", "sta", "stat", "stati", "statistik"] {
            model.text = text
            await model.settle()
        }
        #expect(probe.githubTargetReads == 1)
        // "statistik" starts the name of the repository, so its section leads the list (#348).
        #expect(model.results.sections.map(\.kind) == [.githubTargets, .openTasks])
        #expect(titles(model.results).prefix(1) == ["statistik-app"])
    }

    @Test func githubTargetsAreNotReadBeforeTheFirstSearchText() async {
        probe.githubTargets = [repository("octo/statistik-app")]
        let model = probe.model()
        model.text = "s"
        await model.settle()
        #expect(probe.githubTargetReads == 0)
        model.text = "st"
        await model.settle()
        #expect(probe.githubTargetReads == 1)
    }

    @Test func withoutGitHubThereIsNoSourceAndNoSection() async {
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        #expect(probe.githubTargetReads == 0)
        #expect(!model.showsGitHubTargetRetry)
        #expect(!model.results.sections.map(\.kind).contains(.githubTargets))
    }

    @Test func githubTargetsAppearOnlyUnderTheFilterAll() async {
        probe.githubTargets = [repository("octo/statistik-app")]
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        #expect(model.results.sections.map(\.kind).contains(.githubTargets))
        model.filter = .tasks
        #expect(!model.results.sections.map(\.kind).contains(.githubTargets))
        model.filter = .all
        #expect(model.results.sections.map(\.kind).contains(.githubTargets))
        #expect(probe.githubTargetReads == 1)
    }

    @Test func aSourceWithoutCandidatesLeavesNoSectionAndNoMessage() async {
        probe.githubTargets = []
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        #expect(!model.results.sections.map(\.kind).contains(.githubTargets))
        #expect(model.onlineState == .idle)
        #expect(!model.showsGitHubTargetRetry)
    }

    @Test func failedCatalogRetriesOnlyOnRequestAndMatchesTheLatestText() async {
        probe.githubTargets = []
        probe.githubTargetLoadFails = true
        let model = probe.model()
        model.text = "stat"
        await model.settle()
        #expect(model.showsGitHubTargetRetry)
        #expect(titles(model.results) == ["Statistik lernen"])
        model.filter = .tasks
        #expect(!model.showsGitHubTargetRetry)
        model.retryGitHubTargets()
        model.filter = .all
        model.text = "stati"
        await model.settle()
        #expect(probe.githubTargetReads == 1)
        model.retryGitHubTargets()
        await model.settle()
        #expect(model.showsGitHubTargetRetry)
        let gate = Gate()
        probe.githubTargetGate = gate
        probe.githubTargetLoadFails = false
        probe.githubTargets = [repository("octo/statistik-app"), repository("octo/mathe-app")]
        model.retryGitHubTargets()
        await gate.waitUntilEntered()
        #expect(model.isLoadingGitHubTargets)
        #expect(!model.showsGitHubTargetRetry)
        #expect(titles(model.results) == ["Statistik lernen"])
        model.retryGitHubTargets()
        model.text = "mathe"
        gate.open()
        await model.settle()
        #expect(probe.githubTargetReads == 3)
        #expect(!model.showsGitHubTargetRetry)
        #expect(titles(model.results) == ["mathe-app", "Mathe Übung"])
        #expect(probe.onlineTexts.isEmpty)
    }

    @Test func disabledModuleAndSignOutSuppressCatalogRetry() async {
        probe.githubTargets = []
        probe.githubTargetLoadFails = true
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        #expect(model.showsGitHubTargetRetry)
        probe.githubTargetsEnabled = false
        #expect(!model.showsGitHubTargetRetry)
        model.retryGitHubTargets()
        #expect(!model.isLoadingGitHubTargets)
        probe.githubTargetsEnabled = true
        let gate = Gate()
        probe.githubTargetGate = gate
        model.retryGitHubTargets()
        await gate.waitUntilEntered()
        model.gitHubSignedOut()
        gate.open()
        await model.settle()
        #expect(!model.showsGitHubTargetRetry)
        #expect(!model.isLoadingGitHubTargets)
        #expect(titles(model.results) == ["Statistik lernen"])
    }

    @Test func githubTargetsAreForgottenWhenTheSheetCloses() async {
        probe.githubTargets = [repository("octo/statistik-app")]
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        model.close()
        model.evaluate()
        #expect(model.results.isEmpty)
    }

    @Test func belowTwoCharactersNothingLoads() async {
        let model = probe.model()
        model.text = "a"
        await model.settle()
        #expect(model.eventState == .idle)
        #expect(probe.eventIntervals.isEmpty)
        #expect(model.results.isEmpty)
    }

    @Test func tasksFilterAtOnceEventsAfter250Milliseconds() async {
        probe.events = [searchEvent("Statistik Klausur", start: day(2026, 11, 25))]
        let model = probe.model()
        model.text = "st"
        #expect(model.results.sections.map(\.kind) == [.openTasks])     // before the debounce ends
        await model.settle()
        #expect(probe.sleeps == [.milliseconds(250)])
        #expect(model.results.sections.map(\.kind) == [.upcomingEvents, .openTasks])
    }

    @Test func eventsLoadOncePerSheet() async {
        let model = probe.model()
        model.text = "st"
        model.text = "sta"
        await model.settle()
        model.text = "stat"
        await model.settle()
        #expect(probe.eventIntervals.count == 1)
    }

    @Test func initialWindowIsSixMonthsBackTwelveAhead() async {
        let model = probe.model()
        model.text = "st"
        await model.settle()
        #expect(probe.eventIntervals == [SearchWindow.initial(now: testNow(), calendar: calendar)])
        #expect(model.windowStart == SearchWindow.initial(now: testNow(), calendar: calendar).start)
    }

    @Test func lateEventLoadNeverOverwritesNewerQuery() async {
        probe.events = [searchEvent("Statistik Klausur", start: day(2026, 11, 25)), searchEvent("Mathe Klausur", start: day(2026, 11, 26))]
        let gate = Gate()
        probe.gate = gate
        let model = probe.model()
        model.text = "statistik"
        await waitUntil { probe.eventIntervals.count == 1 }
        model.text = "mathe"
        gate.open()
        await model.settle()
        #expect(model.query == SearchQuery("mathe"))
        #expect(titles(model.results).allSatisfy { SearchText.fold($0).contains("mathe") })
        #expect(titles(model.results).contains("Mathe Klausur"))
        model.close()
        model.text = "statistik"
        await model.settle()
        #expect(model.results.isEmpty)
    }

    @Test func closingBeforeTheFetchEndsIgnoresTheAnswer() async {
        probe.events = [searchEvent("Statistik Klausur", start: day(2026, 11, 25))]
        let gate = Gate()
        probe.gate = gate
        let model = probe.model()
        model.text = "statistik"
        await waitUntil { probe.eventIntervals.count == 1 }
        model.close()
        gate.open()
        await model.settle()
        #expect(model.results.isEmpty)
    }

    @Test func restoringCalendarAccessReloadsTheCurrentSearch() async {
        probe.events = nil
        let model = probe.model()
        model.text = "Statistik"
        await model.settle()
        #expect(model.eventState == .noAccess)
        probe.events = [searchEvent("Statistik", start: day(2026, 10, 1))]
        model.retryCalendarAccess()
        await model.settle()
        #expect(model.eventState == .loaded)
        #expect(probe.eventIntervals.count == 2)
        model.retryCalendarAccess()
        await model.settle()
        #expect(probe.eventIntervals.count == 2)
    }

    @Test func noCalendarAccessIsReportedOnce() async {
        probe.events = nil
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        #expect(model.eventState == .noAccess)
        #expect(model.results.sections.map(\.kind) == [.openTasks])
        model.text = "statistik lernen"
        await model.settle()
        #expect(probe.eventIntervals.count == 1)
    }

    @Test func extendWindowAppendsOneYearAndKeepsItAcrossQueries() async {
        probe.eventsByCall = [[], [searchEvent("Statistik 2025", start: day(2025, 10, 1))]]
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        let start = model.windowStart
        await model.extendWindow()
        #expect(model.windowStart == calendar.date(byAdding: .year, value: -1, to: start))
        #expect(probe.eventIntervals.last == SearchWindow.extended(before: start, calendar: calendar))
        #expect(titles(model.results).contains("Statistik 2025"))
        model.text = "statistik 2025"
        #expect(titles(model.results).contains("Statistik 2025"))
        #expect(model.windowStart == calendar.date(byAdding: .year, value: -1, to: start))
        #expect(model.canExtendWindow)
    }

    @Test func emptyExtensionHidesTheRow() async {
        probe.eventsByCall = [[], []]
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        await model.extendWindow()
        #expect(!model.canExtendWindow)
    }

    @Test func completedReloadedEachTimeSwitchTurnsOn() async {
        var done = makeTask("Statistik Übung", source: .reminders)
        done.isCompleted = true
        probe.completed = [CompletedTask(item: done, completedAt: day(2026, 11, 12))]
        let model = probe.model()
        model.text = "statistik"
        #expect(probe.completedCalls == 0)
        model.includeCompleted = true
        await model.settle()
        model.includeCompleted = false
        model.includeCompleted = true
        await model.settle()
        #expect(probe.completedCalls == 2)
        #expect(model.results.sections.map(\.kind).contains(.completedTasks))
        model.includeCompleted = false
        #expect(!model.results.sections.map(\.kind).contains(.completedTasks))
    }

    @Test func completedTaskCompletedWhileSwitchWasOff_showsAfterTurningItOnAgain() async {
        let model = probe.model()
        model.text = "statistik"
        model.includeCompleted = true
        await model.settle()
        #expect(!model.results.sections.map(\.kind).contains(.completedTasks))
        model.includeCompleted = false
        var done = makeTask("Statistik Übung", source: .reminders)
        done.isCompleted = true
        probe.completed = [CompletedTask(item: done, completedAt: day(2026, 11, 12))]
        model.includeCompleted = true
        await model.settle()
        #expect(model.results.sections.map(\.kind).contains(.completedTasks))
    }

    @Test func eventStoreChangeRefetchesLoadedWindow() async {
        probe.eventsByCall = [[searchEvent("Statistik alt", start: day(2026, 11, 25))],
                              [searchEvent("Statistik neu", start: day(2026, 11, 26))]]
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        #expect(titles(model.results).contains("Statistik alt"))
        model.eventStoreChanged()
        await waitUntil { titles(model.results).contains("Statistik neu") }
        #expect(!titles(model.results).contains("Statistik alt"))
        #expect(probe.eventIntervals.count == 2)
    }

    @Test func eventStoreChangeWhileLoadingRefetchesOnce() async {
        let gate = Gate()
        probe.gate = gate
        let model = probe.model()
        model.text = "statistik"
        await waitUntil { probe.eventIntervals.count == 1 }
        model.eventStoreChanged()
        gate.open()
        await model.settle()
        await waitUntil { probe.eventIntervals.count == 2 }
        #expect(probe.eventIntervals.count == 2)
    }

    @Test func refreshReadsTasksAgain() async {
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        probe.tasks = []
        await model.refresh()
        #expect(titles(model.results).isEmpty)
    }

    @Test func refreshReloadsCompletedTasksOnlyWhileTheSwitchIsOn() async {
        let model = probe.model()
        model.text = "statistik"
        await model.refresh()
        #expect(probe.completedCalls == 0)
        model.includeCompleted = true
        await model.settle()
        #expect(probe.completedCalls == 1)
        var done = makeTask("Statistik Übung", source: .reminders)
        done.isCompleted = true
        probe.completed = [CompletedTask(item: done, completedAt: day(2026, 11, 12))]
        await model.refresh()
        #expect(probe.completedCalls == 2)
        #expect(model.results.sections.map(\.kind).contains(.completedTasks))
    }

    private func issue(_ id: String, _ title: String, marker: OnlineIssueMarker? = .closed) -> OnlineIssue {
        OnlineIssue(id: id, number: 42, title: title, repository: "octo/r", url: URL(string: "https://github.com/octo/r/issues/42")!,
                    updatedAt: testNow(), marker: marker)
    }

    @Test func onlineSearchRunsOnlyOnTap() async {
        probe.online = .success([issue("I_1", "Statistik-Bug")])
        let model = probe.model()
        model.text = "  statistik "
        await model.settle()
        #expect(probe.onlineTexts.isEmpty)
        #expect(model.showsOnlineSearchRow)
        await model.searchOnline()
        #expect(probe.onlineTexts == ["statistik"])
        #expect(model.onlineState == .loaded)
        #expect(model.results.sections.map(\.kind).contains(.online))
        #expect(!model.showsOnlineSearchRow)
    }

    @Test func onlineSectionDisappearsWhenTheTextChanges() async {
        probe.online = .success([issue("I_1", "Statistik-Bug")])
        let model = probe.model()
        model.text = "statistik"
        await model.searchOnline()
        #expect(model.results.sections.map(\.kind).contains(.online))
        model.text = "statistik lernen"
        #expect(model.onlineState == .idle)
        #expect(!model.results.sections.map(\.kind).contains(.online))
        #expect(model.showsOnlineSearchRow)
    }

    @Test func onlineFailureKeepsLocalResults() async {
        probe.online = .failure(.offline)
        let model = probe.model()
        model.text = "statistik"
        let before = model.results.sections.map(\.kind)
        await model.searchOnline()
        #expect(model.onlineState == .failed(.offline))
        #expect(model.results.sections.map(\.kind) == before)
        #expect(model.showsOnlineSearchRow)          // "Erneut versuchen"
    }

    @Test func onlineRowHiddenWithoutGitHubAndUnderEventsFilter() async {
        let withoutGitHub = probe.model()
        withoutGitHub.text = "statistik"
        #expect(!withoutGitHub.showsOnlineSearchRow)
        probe.online = .success([])
        let model = probe.model()
        #expect(!model.showsOnlineSearchRow)          // no text yet
        model.text = "statistik"
        #expect(model.showsOnlineSearchRow)
        model.filter = .events
        #expect(!model.showsOnlineSearchRow)
    }

    @Test func lateOnlineAnswerNeverOverwritesNewerQuery() async {
        probe.online = .success([issue("I_1", "Statistik-Bug")])
        let gate = Gate()
        probe.onlineGate = gate
        let model = probe.model()
        model.text = "statistik"
        let search = Task { await model.searchOnline() }
        await waitUntil { probe.onlineTexts.count == 1 }
        model.text = "mathe"
        gate.open()
        await search.value
        #expect(model.onlineState == .idle)
        #expect(!model.results.sections.map(\.kind).contains(.online))
    }

    @Test func closedModelIgnoresTheOnlineAnswer() async {
        probe.online = .success([issue("I_1", "Statistik-Bug")])
        let gate = Gate()
        probe.onlineGate = gate
        let model = probe.model()
        model.text = "statistik"
        let search = Task { await model.searchOnline() }
        await waitUntil { probe.onlineTexts.count == 1 }
        model.close()
        gate.open()
        await search.value
        #expect(model.results.isEmpty)
    }

    @Test func signingOutDuringAMatchRemovesIndexedIssuesAndIgnoresThePendingOnlineAnswer() async {
        probe.githubTargets = [repository("octo/statistik-app")]
        probe.tasks += (0..<120).map { makeTask("Statistik \($0)", source: .github) }
        probe.online = .success([issue("I_1", "Statistik-Bug")])
        let gate = Gate()
        probe.onlineGate = gate
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        #expect(model.results.sections.map(\.kind).contains(.githubTargets))
        let online = Task { await model.searchOnline() }
        await gate.waitUntilEntered()
        model.evaluate()
        #expect(model.isMatching)
        model.gitHubSignedOut()
        gate.open()
        await online.value
        await model.settle()
        #expect(titles(model.results) == ["Statistik lernen"])
        #expect(!model.showsOnlineSearchRow)
        model.text = "stat"
        await model.settle()
        #expect(titles(model.results) == ["Statistik lernen"])
        #expect(probe.githubTargetReads == 1)
    }

    @Test func notesMatchTextAndKindLabel() async {
        probe.notes = [NoteSearchItem(id: UUID(), text: "Ideen Hausarbeit\nGliederung", kindLabel: "Notiz", updatedAt: testNow()),
                       NoteSearchItem(id: UUID(), text: "Ruhiger Tag", kindLabel: "Tagesabschluss", updatedAt: testNow(), dayKey: "2026-11-17")]
        let model = probe.model()
        model.text = "hausarbeit"
        #expect(model.results.sections.map(\.kind) == [.notes])
        model.text = "tagesabschluss"
        #expect(titles(model.results) == ["Ruhiger Tag"])
        model.filter = .tasks
        #expect(model.results.isEmpty)
    }

    @Test func shoppingMatchesNameAndQuantity() async {
        probe.shopping = [ShoppingSearchItem(id: "1", name: "Hafermilch", quantity: "2 Packungen")]
        let model = probe.model()
        model.text = "packungen"
        #expect(model.results.sections.map(\.kind) == [.shopping])
        model.text = "hafer"
        #expect(titles(model.results) == ["Hafermilch"])
    }

    @Test func checkOffRemovesTheShoppingRow() async {
        probe.checkedOff = []
        probe.shopping = [ShoppingSearchItem(id: "1", name: "Hafermilch", quantity: nil)]
        let model = probe.model()
        model.text = "hafermilch"
        #expect(model.results.sections.map(\.kind) == [.shopping])
        await model.checkOff(ShoppingSearchItem(id: "1", name: "Hafermilch", quantity: nil))
        #expect(probe.checkedOff == ["1"])
        #expect(model.results.isEmpty)
    }

    @Test func shoppingCheckOffIgnoresOverlappingAndStaleActions() async {
        let item = ShoppingSearchItem(id: "1", name: "Hafermilch", quantity: nil)
        probe.shopping = [item]
        let gate = Gate()
        var writes = 0
        var sources = probe.sources()
        sources.checkOffShopping = { _ in
            writes += 1
            if writes == 1 { await gate.wait() }
            self.probe.shopping = []
        }
        let model = SearchModel(sources: sources)
        model.text = "hafermilch"
        let first = Task { await model.checkOff(item) }
        await gate.waitUntilEntered()
        #expect(model.isCheckingOffShopping)
        await model.checkOff(item)
        gate.open()
        await first.value
        await model.checkOff(item)
        #expect(writes == 1)
        #expect(!model.isCheckingOffShopping)
        #expect(model.results.isEmpty)
    }

    @Test func checkOffWithoutAShoppingListDoesNothing() async {
        probe.shopping = [ShoppingSearchItem(id: "1", name: "Hafermilch", quantity: nil)]
        let model = probe.model()
        model.text = "hafermilch"
        await model.checkOff(ShoppingSearchItem(id: "1", name: "Hafermilch", quantity: nil))
        #expect(model.results.sections.map(\.kind) == [.shopping])
    }

    @Test func sectionsStayHiddenWithoutPhaseFiveData() async {
        let model = probe.model()
        model.text = "statistik"
        #expect(!model.results.sections.map(\.kind).contains(.notes) && !model.results.sections.map(\.kind).contains(.shopping))
    }

    @Test func sectionsShowTwentyFiveRowsThenMore() async {
        probe.tasks = (1...60).map { makeTask("Treffer \($0)", source: .local) }
        let model = probe.model()
        model.text = "treffer"
        let section = model.results.sections[0]
        #expect(model.visibleRows(in: section).count == 25)
        #expect(model.hiddenCount(in: section) == 35)
        model.showMore(.openTasks)
        #expect(model.visibleRows(in: section).count == 50)
        #expect(model.hiddenCount(in: section) == 10)
        model.text = "treffer 1"
        #expect(model.visibleRows(in: model.results.sections[0]).count <= 25)
    }

    @Test func filterChangeReevaluatesAtOnce() async {
        probe.events = [searchEvent("Statistik Klausur", start: day(2026, 11, 25))]
        let model = probe.model()
        model.text = "statistik"
        await model.settle()
        model.filter = .events
        #expect(model.results.sections.map(\.kind) == [.upcomingEvents])
        model.filter = .tasks
        #expect(model.results.sections.map(\.kind) == [.openTasks])
    }

    @Test func notesAndShoppingAreReadAtEachEvaluation() async {
        let model = probe.model()
        model.text = "hafer"
        #expect(model.results.isEmpty)
        probe.shopping = [ShoppingSearchItem(id: "1", name: "Hafermilch", quantity: nil)]
        model.evaluate()
        #expect(model.results.sections.map(\.kind) == [.shopping])
    }
}
