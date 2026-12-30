import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
import UIKit
@testable import Tagwerk

@MainActor
struct SetupModelTests {
    let container: ModelContainer
    let settings: AppSettings
    let store = FakeAccessStore()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        store.calendarInfos = [
            ListInfo(id: "work", title: "Arbeit", colorHex: nil, kind: .calDAV),
            ListInfo(id: "holidays", title: "Feiertage", colorHex: nil, kind: .subscription),
        ]
    }

    /// German UI text says "Projekt", not "Project" (G1).
    @Test func githubExplanation_writesProjekt() {
        #expect(SetupStep.github.explanation.contains("GitHub-Projekten"))
        #expect(SetupStep.github.explanation.contains("unzugewiesene Issues"))
        #expect(SetupStep.github.explanation.contains("Jira Cloud"))
        #expect(!SetupStep.github.explanation.contains("Project"))
    }

    @Test func restartAndReturnFromSettings_trackBothPermissionsWithoutCreatingCalendars() async {
        store.accessState = .fullAccess
        store.calendarAccessState = .fullAccess
        let calendars = FakeCalendarStore()
        let model = SetupModel(store: store, settings: settings, calendarStore: calendars)
        #expect(model.results[.reminders] == .fullAccess)
        #expect(model.results[.calendar] == .fullAccess)
        await model.grant()
        store.accessState = .denied
        store.calendarAccessState = .writeOnly
        model.refreshDeviceAccess()
        #expect(model.results[.reminders] == .denied)
        #expect(model.access == .writeOnly)
        model.skip()
        store.calendarAccessState = .fullAccess
        model.refreshDeviceAccess()
        #expect(model.access == .fullAccess)
        #expect(!model.skipped.contains(.calendar))
        #expect(model.current == .planCalendar)
        #expect(settings.planCalendarID == nil)
        #expect(calendars.calendars.count == 1)
        #expect(store.calendarRequests == 0 && store.reminderRequests == 0)
    }

    @Test func finishWithoutReadAccess_neverQueriesSources() {
        for state in [AccessState.notDetermined, .denied, .restricted, .writeOnly] {
            store.accessState = state
            store.calendarAccessState = state
            let model = SetupModel(store: store, settings: settings)
            for _ in model.visibleSteps { model.skip() }
            #expect(model.isFinished)
            #expect(settings.selectedCalendarIDs == nil)
        }
        #expect(store.calendarReads == 0 && store.listReads == 0)
    }

    @Test func deviceSources_distinguishEmptyAccountsFromMissingPermission() {
        store.calendarInfos = []
        store.calendarAccessState = .fullAccess
        store.accessState = .fullAccess
        let empty = DeviceSources(store: store)
        #expect(empty.calendars.isEmpty && empty.reminderLists.isEmpty)
        #expect(empty.calendarAccess == .fullAccess && empty.reminderAccess == .fullAccess)
        for state in [AccessState.notDetermined, .denied, .restricted, .writeOnly] {
            store.calendarAccessState = state
            store.accessState = state
            let blocked = DeviceSources(store: store)
            #expect(blocked.calendarAccess == state && blocked.reminderAccess == state)
            #expect(blocked != empty)
        }
        #expect(store.calendarReads == 1 && store.listReads == 1)
    }

    @Test func deviceSources_revokeAndRestoreIndependentlyPreservingIDsAndTasks() async throws {
        store.listInfos = [ListInfo(id: "tasks", title: "Work", colorHex: nil, kind: .local)]
        store.openRecords = [ReminderRecord(id: "item", title: "Review", notes: nil, due: nil, ekPriority: 0,
                                            isCompleted: false, listID: "tasks", lastModified: nil)]
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: FakeHealthStore(), reminderStore: store)
        settings.selectedCalendarIDs = ["work", "unavailable"]
        settings.deadlineCalendarIDs = ["holidays"]
        settings.planCalendarID = "plan"
        settings.selectedReminderListIDs = ["tasks"]
        await environment.requestAccess(for: .reminders)
        #expect(environment.deviceSources.reminderLists == store.listInfos)
        #expect(environment.deviceSources.calendars.isEmpty)
        #expect(environment.taskList.items.contains { $0.title == "Review" })
        store.accessState = .denied
        store.calendarAccessState = .fullAccess
        await environment.refreshDeviceSources()
        #expect(environment.deviceSources.reminderLists.isEmpty)
        #expect(environment.deviceSources.calendars == store.calendarInfos)
        #expect(environment.taskList.items.isEmpty)
        store.accessState = .fullAccess
        store.calendarAccessState = .restricted
        await environment.refreshDeviceSources()
        #expect(environment.deviceSources.calendars.isEmpty)
        #expect(environment.taskList.items.map(\.title) == ["Review"])
        store.calendarAccessState = .fullAccess
        await environment.refreshDeviceSources()
        #expect(environment.deviceSources.calendars == store.calendarInfos)
        #expect(settings.selectedCalendarIDs == ["work", "unavailable"])
        #expect(settings.deadlineCalendarIDs == ["holidays"])
        #expect(settings.planCalendarID == "plan")
        #expect(settings.selectedReminderListIDs == ["tasks"])
        #expect(store.calendarRequests == 0 && store.reminderRequests == 1)
    }

    @Test func grant_reminders_advancesToCalendar() async {
        let model = SetupModel(store: store, settings: settings)
        #expect(model.current == .reminders)
        await model.grant()
        #expect(store.reminderRequests == 1)
        #expect(model.results[.reminders] == .fullAccess)
        #expect(model.current == .calendar)
    }

    @Test func skip_reminders_advancesWithoutRequest() {
        let model = SetupModel(store: store, settings: settings)
        model.skip()
        #expect(store.reminderRequests == 0)
        #expect(model.current == .calendar)
    }

    @Test func grant_denied_recordsDeniedAndAdvances() async {
        store.reminderAnswer = .denied
        let model = SetupModel(store: store, settings: settings)
        await model.grant()
        #expect(model.results[.reminders] == .denied)
        #expect(model.current == .calendar)
    }

    @Test func finish_setsDefaultCalendarSelection() async {
        let model = SetupModel(store: store, settings: settings)
        model.skip()
        await model.grant()
        #expect(store.calendarRequests == 1)
        #expect(model.current == .planCalendar)
        model.skip()
        #expect(model.current == .github)
        model.skip()
        #expect(model.current == .chatGPT)
        model.skip()
        #expect(model.current == .notifications)
        model.skip()
        #expect(model.isFinished)
        #expect(settings.selectedCalendarIDs == ["work"])
    }

    @Test func finish_setsDefaultCalendarSelectionOnce() async {
        settings.selectedCalendarIDs = ["holidays"]
        let model = SetupModel(store: store, settings: settings)
        model.skip()
        await model.grant()
        model.skip()
        model.skip()
        #expect(settings.selectedCalendarIDs == ["holidays"])
    }

    @Test func finish_withoutCalendarAccess_keepsSelectionNil() async {
        store.calendarAnswer = .denied
        store.calendarInfos = []
        let model = SetupModel(store: store, settings: settings)
        model.skip()
        await model.grant()
        model.skip()
        model.skip()
        #expect(settings.selectedCalendarIDs == nil)
    }

    @Test func finish_marksSetupCompleted() {
        let model = SetupModel(store: store, settings: settings)
        for _ in 0..<5 { model.skip() }
        #expect(!settings.setupCompleted)
        model.skip()
        #expect(model.isFinished)
        #expect(settings.setupCompleted)
    }

    @Test func githubStep_markSignedIn_recordsAndFinishes() async {
        let model = SetupModel(store: store, settings: settings)
        model.skip()
        model.skip()
        model.skip()
        #expect(model.current == .github)
        model.markSignedIn()
        #expect(model.results[.github] == .fullAccess)
        #expect(model.current == .chatGPT)
    }

    @Test func chatGPTStep_markSignedIn_recordsAndAdvancesToNotifications() async {
        let model = SetupModel(store: store, settings: settings)
        for _ in 0..<4 { model.skip() }
        #expect(model.current == .chatGPT)
        model.markSignedIn()
        #expect(model.results[.chatGPT] == .fullAccess)
        #expect(model.current == .notifications)
        #expect(!settings.setupCompleted)
    }

    @Test func chatGPTStep_skip_isDistinctFromDenial() async {
        let model = SetupModel(store: store, settings: settings)
        for _ in 0..<5 { model.skip() }
        #expect(model.results[.chatGPT] == nil)
        #expect(model.skipped.contains(.chatGPT))
        model.skip()
        #expect(SetupStep.chatGPT.notDoneLabel == "nicht angemeldet")
        #expect(SetupStep.reminders.notDoneLabel == "nicht erlaubt")
        #expect(model.isFinished)
    }

    @Test func chatGPTStep_alreadySignedIn_isDoneAndSkipped() async {
        let model = SetupModel(store: store, settings: settings, isChatGPTSignedIn: true)
        for _ in 0..<4 { model.skip() }
        #expect(model.results[.chatGPT] == .fullAccess)
        #expect(model.current == .notifications)
    }

    @Test func chatGPTSignInKnownLater_whileOnStep_finishes() async {
        let model = SetupModel(store: store, settings: settings)
        for _ in 0..<4 { model.skip() }
        model.noteChatGPTSignedIn()
        #expect(model.results[.chatGPT] == .fullAccess)
        #expect(model.current == .notifications)
    }

    @Test func steps_haveDistinctSymbols() {
        let symbols = SetupStep.allCases.map(\.symbol)
        #expect(Set(symbols).count == symbols.count)
        for symbol in symbols { #expect(UIImage(systemName: symbol) != nil) }
    }

    @Test func steps_haveGermanTitles() {
        #expect(SetupStep.allCases.map(\.title) == ["Erinnerungen", "Kalender", "Plan-Kalender", "Remote", "ChatGPT",
                                                    "Benachrichtigungen"])
    }

    @Test func planCalendarStep_createsTagwerkCalendar() async {
        let calendars = FakeCalendarStore()
        let model = SetupModel(store: store, settings: settings, calendarStore: calendars)
        model.skip()
        await model.grant()
        #expect(model.current == .planCalendar)
        await model.grant()
        #expect(settings.planCalendarID == "new-plan")
        #expect(calendars.calendars.contains { $0.title == "Tagwerk" })
        #expect(model.current == .github)
    }

    @Test func planCalendarStep_permissionAndCreationAreSeparateActions() async {
        let model = SetupModel(store: store, settings: settings, calendarStore: FakeCalendarStore())
        model.skip()
        model.skip()
        #expect(model.skipped.contains(.calendar))
        await model.grant()
        #expect(model.access == .fullAccess)
        #expect(!model.skipped.contains(.calendar))
        #expect(model.current == .planCalendar)
        #expect(settings.planCalendarID == nil)
        await model.grant()
        #expect(settings.planCalendarID == "new-plan")
    }

    @Test func planCalendarStep_retryAfterWriteFailure() async {
        let calendars = FakeCalendarStore()
        calendars.planCreationError = CocoaError(.fileWriteUnknown)
        let model = SetupModel(store: store, settings: settings, calendarStore: calendars)
        model.skip()
        await model.grant()
        await model.grant()
        #expect(model.current == .planCalendar && model.calendarFailed)
        #expect(settings.planCalendarID == nil)
        calendars.planCreationError = nil
        await model.grant()
        #expect(model.current == .github && !model.calendarFailed)
    }

    @Test func planCalendarStep_skip_leavesNil() async {
        let model = SetupModel(store: store, settings: settings, calendarStore: FakeCalendarStore())
        model.skip()
        model.skip()
        model.skip()
        #expect(settings.planCalendarID == nil)
    }

    @Test func planCalendarStep_withoutCalendarAccess_staysAvailable() async {
        store.calendarAnswer = .denied
        let calendars = FakeCalendarStore()
        let model = SetupModel(store: store, settings: settings, calendarStore: calendars)
        model.skip()
        await model.grant()
        await model.grant()
        #expect(model.current == .planCalendar)
        #expect(model.results[.planCalendar] == nil)
        #expect(model.access == .denied)
        model.skip()
        #expect(model.current == .github)
        #expect(settings.planCalendarID == nil)
    }

    @Test func notificationsStep_grant_requestsAuthorizationAndFinishes() async {
        var requests = 0
        let model = SetupModel(store: store, settings: settings, requestNotifications: {
            requests += 1
            return true
        })
        for _ in 0..<5 { model.skip() }
        #expect(model.current == .notifications)
        await model.grant()
        #expect(requests == 1)
        #expect(model.results[.notifications] == .fullAccess)
        #expect(model.isFinished)
        #expect(settings.setupCompleted)
    }

    @Test func notificationsStep_refused_recordsDenied() async {
        let model = SetupModel(store: store, settings: settings, requestNotifications: { false })
        for _ in 0..<5 { model.skip() }
        await model.grant()
        #expect(model.results[.notifications] == .denied)
        #expect(SetupStep.notifications.notDoneLabel == "nicht erlaubt")
        #expect(model.isFinished)
    }

    @Test func notificationsStep_skip_finishesWithoutRequest() async {
        var requests = 0
        let model = SetupModel(store: store, settings: settings, requestNotifications: {
            requests += 1
            return true
        })
        for _ in 0..<6 { model.skip() }
        #expect(requests == 0)
        #expect(model.isFinished)
    }

    @Test func notificationsStep_alreadyAllowed_isDoneAndSkipped() async {
        let model = SetupModel(store: store, settings: settings, notificationsAllowed: true)
        for _ in 0..<5 { model.skip() }
        #expect(model.results[.notifications] == .fullAccess)
        #expect(model.isFinished)
    }
}
