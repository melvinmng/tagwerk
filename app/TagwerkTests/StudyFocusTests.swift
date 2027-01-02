import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct StudyFocusTests {
    private let container: ModelContainer
    private let goals: StudyGoalStore
    private let timers: FocusStore
    private let original: StudyGoalArchive
    private let clock = FocusTestClock()
    private let activity = FakeFocusActivity()
    private let notifications = FakeFocusNotifications()

    init() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.studyGoalsModuleEnabled = true
        let goals = StudyGoalStore(context: context, settings: settings)
        let units = (1...2).map { StudyUnit(title: "Private unit", prompt: "Question \($0)", initialMinutes: 30, reviewMinutes: 5) }
        let goal = StudyGoal(title: "Private goal", exam: .manual(.init(year: 2028, month: 5, day: 1)), units: units)
        try goals.save(goal, replacing: nil)
        self.container = container
        self.goals = goals
        timers = FocusStore(context: context)
        original = try #require(goals.load().first)
    }

    private func model(asksDuration: Bool = false) -> FocusTimerModel {
        let model = FocusTimerModel(store: timers, settings: { FocusTimerSettings(isPomodoro: false) },
                                    activity: activity, notifications: notifications, now: { [clock] in clock.now },
                                    wakesAtPhaseEnd: false, asksDurationAtStart: { asksDuration })
        model.validateStudy = { [goals] in try goals.validateReview($0) }
        return model
    }

    private func request(_ timer: FocusTimerModel, index: Int = 1) async {
        await timer.requestStudyFocus(goalID: original.id, unitID: original.goal.units[index].id, original: original)
    }

    @Test(arguments: RecallRating.allCases)
    func onlyAnExplicitRatingAdvancesTheChosenUnitOnce(_ rating: RecallRating) async throws {
        let timer = model()
        await request(timer)
        let session = try #require(timer.session)
        #expect(session.study?.unit.prompt == "Question 2")
        #expect(session.taskKey == nil && session.blockEventID == nil && session.readingID == nil)
        #expect(session.title == String(localized: "Lernfokus"))
        #expect(activity.latest?.title == session.title)
        #expect(activity.latest?.hasTask == false)
        #expect(notifications.pending?.taskTitle == session.title)
        #expect(notifications.pending?.taskKey == nil)
        clock.advance(minutes: 25)
        #expect(timer.snapshot(at: clock.now)?.phase == .finished)
        #expect(timer.studyReview == nil)
        await timer.finishStudy(sessionID: session.id)
        await timer.finishStudy(sessionID: session.id)
        #expect(timer.session == nil && timer.isPresented)
        #expect(timers.finishedSessions().first?.title == session.title)
        #expect(timers.finishedSessions().first?.outcome == .completed)
        #expect(try goals.load() == [original])
        let target = try #require(timer.studyReview)
        #expect(target.id == session.id)
        let day = PlanDay(date: clock.now, calendar: .tagwerk)
        let due = try timer.recordStudyReview(target, rating: rating, in: goals)
        #expect(due == day.adding(days: 1, calendar: .tagwerk))
        #expect(throws: StudyGoalStore.Failure.changed) { try timer.recordStudyReview(target, rating: .again, in: goals) }
        let latest = try #require(goals.load().first)
        #expect(latest.answers == [.init(id: session.id, unitID: original.goal.units[1].id, day: day, rating: rating)])
        #expect(latest.goal.units[0].schedule == nil)
        #expect(latest.goal.units[1].schedule?.dueDay == due)
    }

    @MainActor
    private final class SuspendedNotice: FocusNotificationScheduling {
        let gate = Gate()
        private var suspended = false
        func schedule(_ notice: FocusPhaseNotice) async {
            guard !suspended else { return }
            suspended = true
            await gate.wait()
        }
        func cancel() async {}
    }

    @Test func secondStartWhileFirstIsSuspendedCannotReplaceTheUnit() async throws {
        let notice = SuspendedNotice()
        let timer = FocusTimerModel(store: timers, settings: { FocusTimerSettings(isPomodoro: false) },
                                    activity: activity, notifications: notice, now: { [clock] in clock.now },
                                    wakesAtPhaseEnd: false, asksDurationAtStart: { false })
        timer.validateStudy = { [goals] in try goals.validateReview($0) }
        let first = Task { await request(timer) }
        await notice.gate.waitUntilEntered()
        await request(timer, index: 0)
        notice.gate.open()
        await first.value
        let session = try #require(timer.session)
        #expect(session.study?.unit.id == original.goal.units[1].id)
        #expect(activity.started.count == 1)
        #expect(!timer.studyStartFailed)
    }

    @Test func secondReviewReturnsTheScheduledDayAndRejectsADeletedGoal() async throws {
        let timer = model()
        await request(timer)
        let first = try #require(timer.session?.id)
        await timer.finishStudy(sessionID: first)
        let target = try #require(timer.studyReview)
        _ = try timer.recordStudyReview(target, rating: .easy, in: goals)
        timer.isPresented = false

        let reviewed = try #require(goals.load().first)
        let id = target.unit.id
        await timer.requestStudyFocus(goalID: reviewed.id, unitID: id, original: reviewed)
        let second = try #require(timer.session?.id)
        await timer.finishStudy(sessionID: second)
        let next = try #require(timer.studyReview)
        let due = try timer.recordStudyReview(next, rating: .hard, in: goals)
        #expect(due == PlanDay(date: clock.now, calendar: .tagwerk).adding(days: 6, calendar: .tagwerk))
        timer.isPresented = false

        let latest = try #require(goals.load().first)
        #expect(latest.answers.map(\.id) == [first, second])
        await timer.requestStudyFocus(goalID: latest.id, unitID: id, original: latest)
        let third = try #require(timer.session?.id)
        await timer.finishStudy(sessionID: third)
        let pending = try #require(timer.studyReview)
        try goals.delete(latest)
        #expect(throws: StudyGoalStore.Failure.changed) { try timer.recordStudyReview(pending, rating: .again, in: goals) }
        #expect(try goals.load().isEmpty)
    }

    @Test func removedProfileDoesNotStartWithoutItsOriginalRestrictions() async throws {
        let timer = model(asksDuration: true)
        let profile = try timer.profiles.save(FocusProfile(name: "Read"), selectionID: UUID())
        await request(timer)
        let pending = try #require(timer.pendingStart)
        timer.submit(pending, task: nil, choice: .minutes(25), profile: profile)
        try timer.profiles.replaceCatalog(.init())
        await timer.startSubmitted()
        #expect(timer.studyStartFailed && timer.session == nil)
        #expect(activity.started.isEmpty)
    }

    @Test func restoredStudyTimerCannotGuessTheOriginalUnit() async throws {
        let first = model()
        await request(first)
        let id = try #require(first.session?.id)
        let restored = model()
        await restored.restore()
        restored.isPresented = true
        #expect(restored.session?.id == id && restored.session?.study == nil)
        await restored.finishStudy(sessionID: id)
        #expect(restored.isRunning && restored.studyReview == nil)
        await restored.stop()
        #expect(try goals.load() == [original])
    }

    @Test func pendingAndSubmittedStartsCannotBeRelabelledByAnotherUnitOrTask() async throws {
        let timer = model(asksDuration: true)
        await request(timer)
        let first = try #require(timer.pendingStart)
        await request(timer, index: 0)
        #expect(timer.pendingStart == first)
        timer.submit(first, task: makeTask("Other", source: .local), choice: .minutes(25), profile: nil)
        #expect(timer.pendingStart == first)
        var profile = FocusProfile(name: "Profile")
        profile.defaultLoad = .medium
        let selection = UUID()
        let saved = try timer.profiles.save(profile, selectionID: selection)
        timer.submit(first, task: nil, choice: .minutes(45), profile: saved)
        #expect(!timer.canStartReading)
        await request(timer, index: 0)
        await timer.startSubmitted()
        let active = try #require(timer.session)
        #expect(active.study?.unit.id == original.goal.units[1].id)
        #expect(active.profile == FocusProfileRun(name: saved.name, load: .medium, selectionID: selection))
        #expect(active.state.settings.workMinutes == 45)
        #expect(active.taskKey == nil && active.readingID == nil)
        await request(timer, index: 0)
        #expect(timer.session == active)
        #expect(activity.started.count == 1)
    }

    @Test func cancellationAndSupersedingReadingOrFreeStartsNeverCarryAReview() async throws {
        let timer = model(asksDuration: true)
        await request(timer)
        let cancelled = try #require(timer.pendingStart)
        timer.pendingStart = nil
        timer.submit(cancelled, task: nil, choice: .minutes(15), profile: nil)
        await timer.startSubmitted()
        #expect(timer.session == nil)
        await request(timer)
        let submitted = try #require(timer.pendingStart)
        timer.submit(submitted, task: nil, choice: .minutes(15), profile: nil)
        await timer.start(task: nil, block: nil)
        await timer.startSubmitted()
        let free = try #require(timer.session)
        #expect(free.study == nil)
        await timer.finishStudy(sessionID: free.id)
        #expect(timer.session == free && timer.studyReview == nil)
        await timer.stop()

        let readingID = UUID()
        await timer.start(task: nil, block: nil, readingID: readingID)
        await request(timer)
        #expect(timer.session?.readingID == readingID)
        #expect(timer.session?.study == nil && !timer.isPresented)
        let restoring = model()
        await request(restoring)
        #expect(restoring.session == nil)
        await restoring.restore()
        #expect(restoring.session?.readingID == readingID)
        #expect(restoring.session?.study == nil)
        #expect(try goals.load() == [original])
    }

    @Test func invalidPairsEditsAndDisabledModulesFailClosedAtEveryHandoff() async throws {
        let timer = model(asksDuration: true)
        await timer.requestStudyFocus(goalID: UUID(), unitID: original.goal.units[0].id, original: original)
        #expect(timer.pendingStart == nil)
        await timer.requestStudyFocus(goalID: original.id, unitID: UUID(), original: original)
        #expect(timer.pendingStart == nil)
        await request(timer)
        let pending = try #require(timer.pendingStart)
        timer.submit(pending, task: nil, choice: .minutes(15), profile: nil)
        goals.settings.studyGoalsModuleEnabled = false
        await timer.startSubmitted()
        #expect(timer.session == nil && timer.studyStartFailed)
        goals.settings.studyGoalsModuleEnabled = true
        let active = model()
        await request(active)
        let id = try #require(active.session?.id)
        var edited = original.goal
        edited.units[1].prompt = "Replacement"
        try goals.save(edited, replacing: original)
        await active.finishStudy(sessionID: id)
        let target = try #require(active.studyReview)
        #expect(throws: StudyGoalStore.Failure.changed) { try active.recordStudyReview(target, rating: .hard, in: goals) }
        #expect(try goals.load().first?.answers.isEmpty == true)
        active.isPresented = false
        await request(active)
        #expect(active.session == nil)
    }

    @Test func newlyLockedSourceBlocksTheAnswerAndASecondStart() async throws {
        let note = NoteRecord(text: "Private source")
        container.mainContext.insert(note)
        goals.settings.notesModuleEnabled = true
        let id = original.goal.units[0].id
        try goals.link(.note(note.id), to: id, in: original)
        let linked = try #require(goals.load().first)
        let timer = model()
        await timer.requestStudyFocus(goalID: linked.id, unitID: id, original: linked)
        let sessionID = try #require(timer.session?.id)
        await timer.finishStudy(sessionID: sessionID)
        let target = try #require(timer.studyReview)
        goals.settings.studyGoalsModuleEnabled = false
        #expect(throws: StudyGoalStore.Failure.disabled) { try timer.recordStudyReview(target, rating: .easy, in: goals) }
        goals.settings.studyGoalsModuleEnabled = true
        note.isLocked = true
        try container.mainContext.save()
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try timer.recordStudyReview(target, rating: .easy, in: goals) }
        timer.isPresented = false
        await timer.requestStudyFocus(goalID: linked.id, unitID: id, original: linked)
        #expect(timer.session == nil && timer.studyStartFailed)
        #expect(try goals.load() == [linked])
    }

    @Test func stopsDismissalsAndStaleCallbacksCannotReviewAnotherSession() async throws {
        let timer = model()
        await request(timer)
        let first = try #require(timer.session?.id)
        clock.advance(minutes: 2)
        await timer.stop()
        #expect(timer.studyReview == nil && timers.finishedSessions().first?.outcome == .aborted)
        await request(timer, index: 0)
        let second = try #require(timer.session?.id)
        await timer.finishStudy(sessionID: first)
        #expect(timer.session?.id == second && timer.studyReview == nil)
        clock.advance(minutes: 26)
        await timer.finish(.keepGoing)
        let followUp = try #require(timer.session)
        #expect(followUp.id != second && followUp.study?.unit.id == original.goal.units[0].id)
        await timer.finishStudy(sessionID: followUp.id)
        let dismissed = try #require(timer.studyReview)
        timer.isPresented = false
        #expect(timer.studyReview == nil)
        await request(timer)
        #expect(throws: StudyGoalStore.Failure.changed) { try timer.recordStudyReview(dismissed, rating: .hard, in: goals) }
        #expect(try goals.load() == [original])
    }
}
