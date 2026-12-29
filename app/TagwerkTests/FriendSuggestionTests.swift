import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The suggestion of the morning start, the task "Bei … melden" and the question after it was ticked off (#430). The model works on a
/// real task list over a fake local source; all names are invented.
@MainActor
struct FriendSuggestionTests {
    final class Box {
        var notices: [UndoCenter.Notice] = []
    }

    let container: ModelContainer
    let box = Box()
    let store: FriendsStore
    let settings: AppSettings
    let provider = FakeTaskProvider(source: .local)
    let taskList: TaskListModel
    let model: FriendsModel
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    init() async throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let box = self.box
        store = FriendsStore(context: container.mainContext, now: testNow, calendar: testCalendar())
        settings = try AppSettings.current(in: container.mainContext)
        taskList = TaskListModel(providers: [provider], now: testNow, calendar: testCalendar())
        model = FriendsModel(store: store, rhythm: { FriendRhythm() }, showNotice: { box.notices.append($0) },
                             locale: Locale(identifier: "de_DE"), settings: settings, tasks: .live(taskList: taskList))
        await taskList.reload()
    }

    private func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: calendar) }

    /// A person with one meeting `days` days ago.
    @discardableResult
    private func add(_ given: String, circle: FriendCircle = .close, metDaysAgo days: Int? = nil) throws -> FriendRecord {
        let friend = try #require(store.addFriend(givenName: given, familyName: "", circle: circle))
        if let days { store.logContact(friendID: friend.id, day: ago(days), kind: .met) }
        return friend
    }

    /// Jonas is red (close circle, 7 days overdue), David is red (friends circle, 13 days overdue, a smaller share of his rhythm), Tim is
    /// green.
    @discardableResult
    private func addTheUsualThree() throws -> (jonas: FriendRecord, david: FriendRecord, tim: FriendRecord) {
        (try add("Jonas", circle: .close, metDaysAgo: 21), try add("David", circle: .friends, metDaysAgo: 41),
         try add("Tim", circle: .friends, metDaysAgo: 10))
    }

    private var suggestion: FriendMorningSuggestion? {
        if case .suggestion(let suggestion) = model.morningState { return suggestion }
        return nil
    }

    // MARK: Suggestion

    @Test func suggestion_isFirstRedFriend() throws {
        let people = try addTheUsualThree()
        let suggestion = try #require(suggestion)
        #expect(suggestion.row.id == people.jonas.id && suggestion.row.firstName == "Jonas")
        #expect(suggestion.taskTitle == "Bei Jonas melden")
        #expect(suggestion.othersWaiting == 1)
    }

    @Test func suggestion_isHiddenWhenNobodyIsRed() throws {
        try add("Tim", circle: .friends, metDaysAgo: 10)
        #expect(model.morningState == .hidden)
    }

    @Test func suggestion_hiddenWhenSwitchOff() throws {
        try addTheUsualThree()
        settings.friendMorningSuggestionEnabled = false
        #expect(model.morningState == .hidden)
        settings.friendMorningSuggestionEnabled = true
        #expect(suggestion != nil)
    }

    @Test func suggestion_hiddenAfterAdoptingToday() async throws {
        let people = try addTheUsualThree()
        #expect(await model.adoptTask(for: people.jonas.id, fromSuggestion: true))
        // The section says so instead of suggesting the next person: one suggestion a day.
        #expect(model.morningState == .adopted(taskTitle: "Bei Jonas melden"))
        #expect(settings.friendSuggestionDoneDayKey == "2026-11-18")
        #expect(suggestion == nil)
    }

    @Test func suggestion_ofAnotherDay_isBackAfterTheDoneDayPassed() async throws {
        let people = try addTheUsualThree()
        settings.friendSuggestionDoneDayKey = "2026-11-17"
        #expect(try #require(suggestion).row.id == people.jonas.id)
    }

    @Test func suggestion_skipsFriendsWithOpenTask() async throws {
        let people = try addTheUsualThree()
        #expect(await model.adoptTask(for: people.jonas.id))
        let suggestion = try #require(suggestion)
        #expect(suggestion.row.id == people.david.id)
        // The only other red person has a task already, so nobody else is waiting.
        #expect(suggestion.othersWaiting == 0)
        #expect(model.hasOpenTask(people.jonas.id) && !model.hasOpenTask(people.david.id))
    }

    @Test func staleTaskKey_isClearedAndDoesNotBlock() async throws {
        let people = try addTheUsualThree()
        #expect(await model.adoptTask(for: people.jonas.id))
        #expect(people.jonas.taskKey != nil)
        // The task was deleted behind the back of the person.
        provider.tasks.removeAll()
        await taskList.reload()
        #expect(!model.hasOpenTask(people.jonas.id))
        #expect(try #require(suggestion).row.id == people.jonas.id)
        model.pruneStaleTaskKeys()
        #expect(people.jonas.taskKey == nil)
    }

    @Test func staleTaskKey_isKeptWhileTheListIsNotLoaded() throws {
        let unloaded = FriendsModel(store: store, rhythm: { FriendRhythm() }, showNotice: { _ in }, locale: Locale(identifier: "de_DE"),
                                    settings: settings, tasks: FriendTaskAccess(create: { _, _ in nil }, openKeys: { nil }))
        let people = try addTheUsualThree()
        store.setTaskKey("local:somewhere", for: people.jonas.id)
        unloaded.pruneStaleTaskKeys()
        #expect(people.jonas.taskKey == "local:somewhere")
        // Until the list is loaded the link counts as open, so Jonas is not suggested twice in the first moments.
        #expect(unloaded.hasOpenTask(people.jonas.id))
    }

    // MARK: Adopting

    @Test func adopt_createsLocalTaskDueTodayWithFirstName() async throws {
        let jonas = try #require(store.addFriend(givenName: "Jonas", familyName: "Weber", circle: .close))
        store.logContact(friendID: jonas.id, day: ago(21), kind: .met)
        #expect(await model.adoptTask(for: jonas.id, fromSuggestion: true))
        let draft = try #require(provider.createdDrafts.first)
        #expect(draft.title == "Bei Jonas melden")
        #expect(draft.due == DueDate(year: 2026, month: 11, day: 18))
        let created = try #require(taskList.items.first)
        #expect(created.id.source == .local && jonas.taskKey == created.id.key)
    }

    @Test func adopt_twice_createsOneTask() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        #expect(await model.adoptTask(for: jonas.id, fromSuggestion: true))
        #expect(await model.adoptTask(for: jonas.id, fromSuggestion: true) == false)
        #expect(provider.createdDrafts.count == 1)
    }

    @Test func adopt_failedWrite_createsNothingAndKeepsTheSuggestion() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        provider.applyError = .failed("Speichern nicht möglich")
        #expect(await model.adoptTask(for: jonas.id, fromSuggestion: true) == false)
        #expect(jonas.taskKey == nil && settings.friendSuggestionDoneDayKey == nil)
        #expect(try #require(suggestion).row.id == jonas.id)
    }

    @Test func adopt_fromThePage_showsANoticeAndDoesNotEndTheSuggestionOfTheDay() async throws {
        let people = try addTheUsualThree()
        #expect(await model.adoptTask(for: people.david.id))
        #expect(settings.friendSuggestionDoneDayKey == nil)
        #expect(box.notices.last?.title == "Bei David melden" && box.notices.last?.showsAction == false)
    }

    // MARK: Later

    @Test func later_snoozesAndNextMovesUp() throws {
        let people = try addTheUsualThree()
        model.postpone(people.jonas.id)
        #expect(people.jonas.snoozedUntilKey == "2026-11-25")
        #expect(try #require(suggestion).row.id == people.david.id)
        // Jonas is not red any more: the lamp follows the formula and says why.
        let jonasEntry = try #require(model.sections.fine.first { $0.id == people.jonas.id })
        let jonas = try #require(model.rowData(for: jonasEntry))
        #expect(jonas.level == .green && jonas.history.contains("Später bis"))
    }

    @Test func later_forEveryRedPerson_leavesNoSuggestion() throws {
        let people = try addTheUsualThree()
        model.postpone(people.jonas.id)
        model.postpone(people.david.id)
        #expect(model.morningState == .hidden)
    }

    @Test func canSnooze_onlyForRedAndYellowWithinTheWeek() throws {
        let people = try addTheUsualThree()
        let redEntry = try #require(model.sections.now.first { $0.id == people.jonas.id })
        let red = try #require(model.rowData(for: redEntry))
        let greenEntry = try #require(model.sections.fine.first { $0.id == people.tim.id })
        let green = try #require(model.rowData(for: greenEntry))
        #expect(red.canSnooze && !green.canSnooze)
        model.postpone(people.jonas.id)
        let snoozedEntry = try #require(model.sections.fine.first { $0.id == people.jonas.id })
        let snoozed = try #require(model.rowData(for: snoozedEntry))
        #expect(!snoozed.canSnooze)
    }

    @Test func cancelPostponement_restoresDueStatusAndKeepsHistory() throws {
        let people = try addTheUsualThree()
        let id = people.jonas.id
        let original = try #require(model.detail(for: id))
        let history = model.history(of: id)
        #expect(original.level == .red && original.canSnooze && !original.isSnoozed)

        model.postpone(id)
        let postponed = try #require(model.detail(for: id))
        #expect(postponed.level == .green && postponed.isSnoozed && !postponed.canSnooze)
        #expect(try #require(suggestion).row.id == people.david.id)

        model.cancelPostponement(id)
        #expect(people.jonas.snoozedUntilKey == nil)
        #expect(model.detail(for: id) == original)
        #expect(model.history(of: id) == history)
        #expect(model.sections.now.contains { $0.id == id })
        #expect(try #require(suggestion).row.id == id)
    }

    @Test func cancelPostponement_keepsTheFriendPaused() throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        model.postpone(jonas.id)
        model.setPaused(jonas.id, true)
        #expect(try #require(model.detail(for: jonas.id)).isSnoozed)

        model.cancelPostponement(jonas.id)
        let detail = try #require(model.detail(for: jonas.id))
        #expect(detail.isPaused && detail.level == .paused && !detail.isSnoozed)
        #expect(jonas.snoozedUntilKey == nil && jonas.isPaused)
        #expect(model.morningState == .hidden)

        model.setPaused(jonas.id, false)
        #expect(try #require(model.detail(for: jonas.id)).level == .red)
    }

    @Test func cancelPostponement_leavesAnExpiredPostponementAlone() throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        store.snooze(jonas.id, until: today)
        let detail = try #require(model.detail(for: jonas.id))
        #expect(!detail.isSnoozed)

        model.cancelPostponement(jonas.id)
        #expect(jonas.snoozedUntilKey == NoteDayKey.string(today))
    }

    @Test func pause_takesTheFriendOutOfTheSuggestion() throws {
        let people = try addTheUsualThree()
        model.setPaused(people.jonas.id, true)
        #expect(try #require(suggestion).row.id == people.david.id)
        model.setPaused(people.jonas.id, false)
        #expect(try #require(suggestion).row.id == people.jonas.id)
    }

    // MARK: Question after ticking off

    @Test func taskCompleted_setsPromptForLinkedFriend() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        #expect(await model.adoptTask(for: jonas.id))
        let key = try #require(jonas.taskKey)
        model.taskCompleted(try #require(TaskID(key: key)))
        let prompt = try #require(model.contactPrompt)
        #expect(prompt.friendID == jonas.id && prompt.title == "Kontakt mit Jonas festhalten?" && prompt.taskKey == key)
        // The link is dropped: the person can be suggested again.
        #expect(jonas.taskKey == nil)
    }

    @Test func taskCompleted_otherTask_setsNothing() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        #expect(await model.adoptTask(for: jonas.id))
        model.taskCompleted(TaskID(source: .local, rawValue: "something else"))
        #expect(model.contactPrompt == nil && jonas.taskKey != nil)
    }

    @Test func prompt_save_logsCallFromTask() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        #expect(await model.adoptTask(for: jonas.id))
        let taskKey = try #require(jonas.taskKey)
        model.taskCompleted(try #require(TaskID(key: taskKey)))
        // The sheet starts with a call.
        #expect(model.saveContactPrompt(FriendContactDraft(kind: .called, day: today)))
        let newest = try #require(store.contacts(of: jonas.id).first)
        #expect(newest.kind == .called && newest.source == .task && newest.dayKey == "2026-11-18")
        #expect(model.contactPrompt == nil)
        #expect(model.sections.fine.contains { $0.id == jonas.id })
    }

    @Test func prompt_cancel_logsNothing() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        #expect(await model.adoptTask(for: jonas.id))
        let taskKey = try #require(jonas.taskKey)
        model.taskCompleted(try #require(TaskID(key: taskKey)))
        model.dismissContactPrompt()
        #expect(model.contactPrompt == nil)
        #expect(store.contacts(of: jonas.id).count == 1)
        #expect(model.saveContactPrompt(FriendContactDraft(day: today)) == false)
    }

    @Test func undoComplete_withdrawsOpenPrompt() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        #expect(await model.adoptTask(for: jonas.id))
        let key = try #require(jonas.taskKey)
        let id = try #require(TaskID(key: key))
        model.taskCompleted(id)
        model.taskReopened(id)
        #expect(model.contactPrompt == nil)
        // The reopened task belongs to the person again, so they are not suggested a second time.
        #expect(jonas.taskKey == key)
    }

    @Test func undoComplete_afterTheEntryWasSaved_keepsTheEntry() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        #expect(await model.adoptTask(for: jonas.id))
        let taskKey = try #require(jonas.taskKey)
        let id = try #require(TaskID(key: taskKey))
        model.taskCompleted(id)
        model.saveContactPrompt(FriendContactDraft(kind: .called, day: today))
        model.taskReopened(id)
        #expect(jonas.taskKey == nil && store.contacts(of: jonas.id).count == 2)
    }

    @Test func hooksOfTheTaskList_leadFromTickToPromptAndBack() async throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        #expect(await model.adoptTask(for: jonas.id))
        let model = self.model
        // The same wiring as in `AppEnvironment`.
        taskList.onCompletedItem = { item, _ in await MainActor.run { model.taskCompleted(item.id) } }
        taskList.onCompletionChanged = { id, isCompleted in
            await MainActor.run { if !isCompleted { model.taskReopened(id) } }
        }
        let taskKey = try #require(jonas.taskKey)
        let id = try #require(TaskID(key: taskKey))
        await taskList.complete(id)
        #expect(model.contactPrompt?.friendID == jonas.id)
        await taskList.undoComplete()
        #expect(model.contactPrompt == nil && jonas.taskKey == id.key)
    }
}
