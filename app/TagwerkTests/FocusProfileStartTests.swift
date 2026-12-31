import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusProfileStartTests {
    private let container: ModelContainer
    private let clock = FocusTestClock()
    private let activity = FakeFocusActivity()
    private let library = FocusProfileStore()
    private let task = makeTask("Test", source: .local)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }

    private func timer() -> FocusTimerModel {
        FocusTimerModel(store: FocusStore(context: container.mainContext), settings: { .init() }, activity: activity,
                        notifications: FakeFocusNotifications(), now: { [clock] in clock.now }, wakesAtPhaseEnd: false,
                        profiles: library, taskLoad: { $0.id.source == .reminders ? .low : nil })
    }

    @Test func switchingProfilesReplacesAllDraftChoicesDespiteAnExperiment() {
        let request = FocusTimerModel.StartRequest(task: task, block: nil)
        let base = FocusTimerSettings(workMinutes: 30)
        var profile = FocusProfile(name: "Read", timer: .init(workMinutes: 42, isPomodoro: false))
        profile.sources = [.github]
        profile.defaultLoad = .high
        var draft = FocusStartSheet.Draft(request: request, base: base, lastMinutes: 15, suggestion: .b)
        #expect(draft.choice == .minutes(50))
        draft = .init(request: request, base: base, lastMinutes: 15, suggestion: .b, profile: profile)
        #expect(draft.choice == .minutes(42) && draft.taskID == nil)
        #expect(draft.profile?.defaultLoad == .high && draft.profile?.sources == [.github])
        draft.selection = .preset(60)
        #expect(draft.choice == .minutes(60))
        let second = FocusProfile(name: "Write", timer: .init(workMinutes: 35, rounds: 2))
        draft = .init(request: request, base: base, lastMinutes: 15, suggestion: .b, profile: second)
        #expect(draft.choice == .pomodoro && draft.customMinutes == 35 && draft.taskID == task.id)
        #expect(draft.profile?.defaultLoad == nil && draft.profile?.sources.isEmpty == true)
    }

    @Test func submissionUsesProfileAndTaskTogetherAndKeepsThemAcrossRestoreAndFollowUp() async throws {
        let focus = timer()
        let block = CalendarEvent(id: "block", externalID: nil, calendarID: "test", title: "Test", start: clock.now,
                                  end: clock.now.addingTimeInterval(600), isAllDay: false, url: nil, isBusy: true, version: "1")
        var profile = FocusProfile(name: "Work", timer: .init(workMinutes: 35, shortBreakMinutes: 3, rounds: 2))
        profile.defaultLoad = .high
        try library.save(profile, selectionID: nil)
        #expect(focus.load(for: task, profile: profile) == .high)
        let replacement = makeTask("Other", source: .reminders)
        await focus.requestStart(task: task, block: block)
        let request = try #require(focus.pendingStart)
        focus.submit(request, task: replacement, choice: .pomodoro, profile: profile)
        #expect(focus.session == nil && focus.pendingStart == nil)
        await focus.startSubmitted()
        await focus.startSubmitted()
        let first = try #require(focus.session)
        #expect(first.state.settings == profile.timer)
        #expect(first.taskKey == replacement.id.key && first.blockEventID == nil)
        #expect(first.profile?.load == .low && first.profile?.name == "Work")
        #expect(activity.started.count == 1)
        let restored = timer()
        await restored.restore()
        #expect(restored.session == first && restored.shield.usesProfile)
        await restored.pause()
        await restored.resume()
        clock.advance(minutes: 100)
        await restored.finish(.keepGoing)
        #expect(restored.session?.id != first.id && restored.session?.profile == first.profile)
        #expect(restored.session?.state.settings == profile.timer)
        await restored.stop()
        await restored.start(task: nil, block: nil)
        #expect(restored.session?.profile == nil && !restored.shield.usesProfile)
        #expect(restored.session?.state.settings == FocusTimerSettings())
    }

    @Test func catalogImportAndDeletionLeaveTheRunningProfileIntactAcrossRelaunch() async throws {
        let focus = timer()
        var profile = try library.save(FocusProfile(name: "Study"), selectionID: nil)
        await focus.start(task: nil, block: nil, profile: profile)
        let session = try #require(focus.session)
        profile.name = "Other device"
        profile.timer.workMinutes = 90
        try library.replaceCatalog(.init(profiles: [profile]))
        #expect(focus.session == session && activity.started.count == 1)
        try library.replaceCatalog(.init())
        let restored = timer()
        await restored.restore()
        #expect(restored.session == session && restored.shield.usesProfile && !restored.shield.isConfigured)
        await restored.stop()
    }

    @Test func oldSheetCannotSupersedeANewerRequestOrRestartAfterAnotherSessionEnded() async throws {
        let focus = timer()
        var profile = FocusProfile(name: "Read")
        profile.sources = [.github]
        await focus.start(task: task, block: nil, profile: profile)
        #expect(!focus.isRunning)
        await focus.requestStart(task: task, block: nil)
        let first = try #require(focus.pendingStart)
        await focus.requestStart(task: nil, block: nil)
        let second = try #require(focus.pendingStart)
        focus.submit(first, task: nil, choice: .minutes(60), profile: profile)
        #expect(focus.pendingStart == second)
        focus.submit(second, task: nil, choice: .minutes(60), profile: profile)
        await focus.start(task: task, block: nil)
        await focus.stop()
        await focus.startSubmitted()
        #expect(!focus.isRunning && !focus.shield.usesProfile && activity.started.count == 1)
    }
}
