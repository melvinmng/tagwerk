import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct ForegroundRefreshPolicyTests {
    private let now = testNow()
    private let maxAge = ForegroundRefreshPolicy.defaultMaxAge

    private func decide(registered: Bool = true, state: SourceState?, ageSeconds: TimeInterval?, isLoading: Bool = false) -> Bool {
        ForegroundRefreshPolicy.shouldReload(
            isRegistered: registered, state: state, lastLoad: ageSeconds.map { now.addingTimeInterval(-$0) },
            isLoading: isLoading, now: now, maxAge: maxAge)
    }

    @MainActor @Test func maxAge_isFiveMinutes() {
        #expect(AppEnvironment.gitHubForegroundMaxAge == 5 * 60)
    }

    @Test func loaded_olderThanMaxAge_reloads() {
        #expect(decide(state: .loaded, ageSeconds: 5 * 60 + 1))
        #expect(decide(state: .loaded, ageSeconds: 3 * 3600))
    }

    @Test func loaded_withinMaxAge_doesNotReload() {
        #expect(!decide(state: .loaded, ageSeconds: 0))
        #expect(!decide(state: .loaded, ageSeconds: 5 * 60))
        // A clock that moved backwards must not trigger a reload on every foreground.
        #expect(!decide(state: .loaded, ageSeconds: -60))
    }

    @Test func loadedWithoutTimestamp_reloads() {
        #expect(decide(state: .loaded, ageSeconds: nil))
    }

    @Test func offlineOrFailed_reloadsRegardlessOfAge() {
        #expect(decide(state: .offline(since: now), ageSeconds: 10))
        #expect(decide(state: .failed("x"), ageSeconds: nil))
    }

    @Test func signedOutDeniedOrNeverLoaded_doesNothing() {
        #expect(!decide(state: .signedOut, ageSeconds: 3600))
        #expect(!decide(state: .noAccess, ageSeconds: 3600))
        #expect(!decide(state: nil, ageSeconds: nil))
    }

    @Test func notRegistered_doesNothing() {
        #expect(!decide(registered: false, state: .loaded, ageSeconds: 3600))
        #expect(!decide(registered: false, state: .failed("x"), ageSeconds: nil))
    }

    @Test func runningLoad_isNotDoubled() {
        #expect(!decide(state: .loaded, ageSeconds: 3600, isLoading: true))
        #expect(!decide(state: .failed("x"), ageSeconds: nil, isLoading: true))
    }
}

@MainActor
struct ForegroundRefreshModelTests {
    final class Clock { var now = testNow() }

    let clock = Clock()
    let github = FakeTaskProvider(source: .github, tasks: [makeTask("#1", source: .github)])
    let reminders = FakeTaskProvider(source: .reminders, tasks: [makeTask("Einkaufen", source: .reminders)])
    let local = FakeTaskProvider(source: .local, tasks: [makeTask("Fahrrad", source: .local)])
    let maxAge = AppEnvironment.gitHubForegroundMaxAge

    private func makeModel() -> TaskListModel {
        let clock = clock
        return TaskListModel(providers: [github, reminders, local], now: { clock.now }, calendar: testCalendar())
    }

    @Test func staleGitHub_reloadsOnlyGitHub() async {
        let model = makeModel()
        await model.reload()
        clock.now.addTimeInterval(maxAge + 1)
        let started = await model.reloadOnForeground(.github, maxAge: maxAge)
        #expect(started)
        #expect(github.openTasksCalls == 2)
        #expect(reminders.openTasksCalls == 1)
        #expect(local.openTasksCalls == 1)
        #expect(model.lastLoaded[.github] == clock.now)
    }

    @Test func freshGitHub_isNotReloaded() async {
        let model = makeModel()
        await model.reload()
        clock.now.addTimeInterval(maxAge - 1)
        let started = await model.reloadOnForeground(.github, maxAge: maxAge)
        #expect(!started)
        #expect(github.openTasksCalls == 1)
    }

    @Test func reloadOnForeground_restartsTheAge() async {
        let model = makeModel()
        await model.reload()
        clock.now.addTimeInterval(maxAge + 1)
        await model.reloadOnForeground(.github, maxAge: maxAge)
        clock.now.addTimeInterval(60)
        let startedAgain = await model.reloadOnForeground(.github, maxAge: maxAge)
        #expect(!startedAgain)
        #expect(github.openTasksCalls == 2)
    }

    @Test func failedGitHub_isRetriedEvenWhenFresh() async {
        github.readError = .failed("offline")
        let model = makeModel()
        await model.reload()
        #expect(model.sourceStates[.github] == .failed("offline"))
        #expect(model.lastLoaded[.github] == nil)
        github.readError = nil
        let started = await model.reloadOnForeground(.github, maxAge: maxAge)
        #expect(started)
        #expect(model.sourceStates[.github] == .loaded)
        #expect(model.lastLoaded[.github] == clock.now)
    }

    @Test func offlineCache_isRetriedAndIsNoLiveLoad() async {
        github.offlineSince = clock.now
        let model = makeModel()
        await model.reload()
        #expect(model.sourceStates[.github]?.isOffline == true)
        #expect(model.lastLoaded[.github] == nil)
        github.offlineSince = nil
        let started = await model.reloadOnForeground(.github, maxAge: maxAge)
        #expect(started)
        #expect(model.sourceStates[.github] == .loaded)
    }

    @Test func signedOut_doesNothing() async {
        github.readError = .signedOut
        let model = makeModel()
        await model.reload()
        #expect(model.sourceStates[.github] == .signedOut)
        clock.now.addTimeInterval(3 * 3600)
        let calls = github.openTasksCalls
        let started = await model.reloadOnForeground(.github, maxAge: maxAge)
        #expect(!started)
        #expect(github.openTasksCalls == calls)
    }

    @Test func withoutGitHubProvider_doesNothing() async {
        let model = TaskListModel(providers: [reminders, local], now: testNow, calendar: testCalendar())
        await model.reload()
        let started = await model.reloadOnForeground(.github, maxAge: maxAge)
        #expect(!started)
        #expect(github.openTasksCalls == 0)
    }

    @Test func runningLoad_isNotDoubled() async {
        github.gate = Gate()
        let model = makeModel()
        let running = Task { await model.reload(only: [.github]) }
        await github.gate?.waitUntilEntered()
        #expect(model.loadingSources.contains(.github))
        let started = await model.reloadOnForeground(.github, maxAge: maxAge)
        #expect(!started)
        #expect(github.openTasksCalls == 1)
        github.gate?.open()
        await running.value
    }
}
