import AIKit
import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
import TagwerkTelemetry
@testable import Tagwerk

struct PlanningDiagnosticTextTests {
    @Test(arguments: PlanViolation.Reason.allCases)
    func diagnosticUsesTheRuleExplanation(_ reason: PlanViolation.Reason) {
        #expect(PlanningRunLog.explanation(for: String(describing: reason)) == reason.text)
    }

    @Test func unknownKeysRemainVisible() {
        #expect(PlanningRunLog.explanation(for: "legacyRule") == "legacyRule")
    }
}

@MainActor
struct AIPlannerTests {
    let container: ModelContainer
    let settings: AppSettings
    let calendarStore = FakeCalendarStore()
    let local: FakeTaskProvider
    let github: FakeTaskProvider
    let taskList: TaskListModel
    let planStore: PlanStore
    let blocks: BlockPlanner
    let store: SuggestionStore
    let responder = FakePlanResponder()
    let calendar = testCalendar()
    let today = PlanDay(year: 2026, month: 11, day: 18)  // Wednesday, now 10:00

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        settings.planCalendarID = "plan"
        settings.bufferMinutes = 0
        local = FakeTaskProvider(source: .local, tasks: [
            makeTask("Fahrrad", source: .local, due: DueDate(year: 2026, month: 11, day: 18)),
            makeTask("Abgabe", source: .local, due: DueDate(year: 2026, month: 11, day: 20)),
        ])
        github = FakeTaskProvider(source: .github, tasks: [makeTask("Login", source: .github, due: DueDate(year: 2026, month: 11, day: 18))])
        taskList = TaskListModel(providers: [local, github], now: testNow, calendar: calendar)
        planStore = PlanStore(context: container.mainContext)
        blocks = BlockPlanner(store: calendarStore, planStore: planStore, links: EventLinkStore(context: container.mainContext),
                              settings: settings, calendar: calendar)
        store = SuggestionStore(context: container.mainContext)
    }

    private struct OfflineTransport: TelemetryTransport {
        func deliver(_ body: Data) async -> DeliveryResult { .retry }
    }

    private func enabledTelemetry() -> TelemetryClient {
        let client = TelemetryClient(release: TelemetryRelease(version: "1.0", build: "42"),
                                     transport: OfflineTransport(), directory: nil)
        client.setActive(true)
        client.setEnabled(.usage, true)
        client.setEnabled(.diagnostics, true)
        return client
    }

    private func make(scope: PlanScope = .day, reminderStore: FakeAccessStore = FakeAccessStore(),
                      telemetry: TelemetryClient = AppTelemetry.client,
                      now: @escaping () -> Date = testNow) async -> (AIPlanner, PlanningModel) {
        await taskList.reload()
        let planning = PlanningModel(taskList: taskList, calendarStore: calendarStore, reminderStore: reminderStore,
                                     planStore: planStore, efforts: RecurringEffortStore(context: container.mainContext),
                                     blocks: blocks, settings: settings, marks: EventMarkStore(context: container.mainContext),
                                     suggestions: store, now: now, calendar: calendar)
        planning.scope = scope
        await planning.reload()
        let planner = AIPlanner(responder: responder, model: { "gpt-test" }, planning: planning, store: store,
                                telemetry: telemetry)
        return (planner, planning)
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func event(_ title: String, _ day: Int, _ from: Int, _ to: Int) -> CalendarEvent {
        CalendarEvent(id: title, externalID: nil, calendarID: "work", title: title, start: at(day, from), end: at(day, to),
                      isAllDay: false, url: nil, isBusy: true, version: "1")
    }

    static func dayAnswer(_ blocks: String, unscheduled: String = "", estimates: String = "") -> String {
        #"{"blocks":[\#(blocks)],"unscheduled":[\#(unscheduled)],"risks":["Knapp"],"estimates":[\#(estimates)]}"#
    }

    static func block(_ key: String, _ start: String, _ minutes: Int = 60) -> String {
        #"{"taskId":"\#(key)","start":"\#(start)","minutes":\#(minutes),"reason":"passt"}"#
    }

    // MARK: Waiting marks (resting tasks are not planned; person and note never go to ChatGPT)

    private func addTask(_ title: String) -> TaskItem {
        let task = makeTask(title, source: .local)
        local.tasks.append(task)
        return task
    }

    private func wireWaiting() -> WaitingStore {
        let store = WaitingStore(context: container.mainContext, now: testNow, calendar: calendar)
        WaitingWiring.connect(store: store, taskList: taskList)
        return store
    }

    @Test func planInput_hasNoDormantTask() async {
        let task = addTask("Rückruf Steuerberater")
        let (planner, _) = await make()
        let control = planner.makeInput(scope: .day, only: nil)
        #expect(control.tasks.contains { $0.id == task.id.key })

        let store = wireWaiting()
        store.set(WaitingDraft(personName: "Hr. Brandt", followUp: today.adding(days: 3, calendar: calendar)), for: task)
        let (resting, _) = await make()
        let input = resting.makeInput(scope: .day, only: nil)
        #expect(!input.tasks.contains { $0.id == task.id.key })
        #expect(!input.days.contains { $0.countedTaskMinutes[task.id.key] != nil })
        // The other tasks stay.
        #expect(input.tasks.contains { $0.id == "local:Fahrrad" })
    }

    @Test func planInput_keepsFollowUpDueTask() async {
        let task = addTask("Rückruf Steuerberater")
        let store = wireWaiting()
        store.set(WaitingDraft(personName: "Hr. Brandt", followUp: today), for: task)
        let (planner, _) = await make()
        #expect(planner.makeInput(scope: .day, only: nil).tasks.contains { $0.id == task.id.key })
    }

    @Test func planInput_neverContainsPersonOrNote() async throws {
        let waiting = addTask("Rückruf Steuerberater")
        let due = addTask("Angebot Druckerei prüfen")
        let store = wireWaiting()
        store.set(WaitingDraft(personName: "Anna Weber", note: "Korrigiertes Angebot mit Staffelpreisen",
                               followUp: today.adding(days: 3, calendar: calendar)), for: waiting)
        store.set(WaitingDraft(personName: "Hr. Brandt", note: "Geheime Warte-Notiz", followUp: today), for: due)
        let (planner, _) = await make(scope: .week)
        for scope in [PlanScope.day, .week] {
            let json = String(decoding: try planner.makeInput(scope: scope, only: nil).modelJSON(), as: UTF8.self)
            for secret in ["Anna Weber", "Hr. Brandt", "Staffelpreisen", "Geheime Warte-Notiz"] {
                #expect(!json.contains(secret), "\(secret) is in the request of the \(scope) plan")
            }
        }
    }

    // MARK: Marked deadlines (plan deadline-marking, Task 9)

    @Test func taskLinkedToMarkedDeadlineGetsAnchor() async throws {
        calendarStore.calendars.append(ListInfo(id: "timetable", title: "Stundenplan", colorHex: nil, kind: .subscription))
        let exam = CalendarEvent(id: "exam", externalID: nil, calendarID: "timetable", title: "Klausur Statistik",
                                 start: at(18, 15), end: at(18, 17), isAllDay: false, url: nil, isBusy: true, version: "1")
        calendarStore.storedEvents = [exam]
        blocks.links.link(eventID: "exam", to: TaskID(source: .local, rawValue: "Abgabe"))
        let (planner, planning) = await make()
        #expect(planner.makeInput(scope: .day, only: nil).tasks.first { $0.id == "local:Abgabe" }?.anchor == nil)
        await planning.markDeadline(exam, series: false)
        let input = planner.makeInput(scope: .day, only: nil)
        let task = try #require(input.tasks.first { $0.id == "local:Abgabe" })
        #expect(task.anchor == DueDate(date: exam.start, includeTime: true, calendar: calendar))
        #expect(input.days.first?.events.first { $0.title == "Klausur Statistik" }?.deadline == true)
    }

    // MARK: Planning

    @Test func planDay_validBlocks_becomeSuggestions() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00"), estimates: #"{"taskId":"local:Fahrrad","minutes":60}"#))
        let (planner, planning) = await make()

        await planner.plan(scope: .day, anchor: today)

        #expect(planner.state == .idle)
        #expect(responder.calls.count == 1)
        #expect(responder.calls.first?.schema == "day_plan")
        let suggestion = try #require(planning.days.first?.suggestions.first)
        #expect(suggestion.taskKey == "local:Fahrrad")
        #expect(suggestion.startMinutes == 14 * 60)
        #expect(suggestion.title == "Fahrrad")
        #expect(planning.suggestionBatches.first?.risks == ["Knapp"])
        #expect(planning.suggestionBatches.first?.estimates == ["local:Fahrrad": 60])
        #expect(calendarStore.storedEvents.isEmpty)
    }

    @Test func demandingDayReportsASoftWarningWithoutRetrying() async throws {
        let (planner, planning) = await make()
        for id in ["local:Fahrrad", "github:Login"] {
            let task = try #require(TaskID(key: id))
            planning.taskLoads.setManual(.high, for: task)
        }
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00") + "," + Self.block("github:Login", "15:00")))

        await planner.plan(scope: .day, anchor: today)

        let batch = try #require(planning.suggestionBatches.first)
        #expect(batch.suggestions.count == 2)
        #expect(batch.warnings.contains { if case .strainStretch = $0 { true } else { false } })
        #expect(responder.calls.count == 1)
    }

    @Test func dayRetryWithEqualViolationsKeepsTheLessDemandingSequence() async throws {
        let (planner, planning) = await make()
        settings.dayPlannerRules = DayPlannerRules(variety: .strong, focusMinutes: 45)
        for id in ["local:Fahrrad", "github:Login"] {
            let task = try #require(TaskID(key: id))
            planning.taskLoads.setManual(.high, for: task)
        }
        let unknown = Self.block("local:unknown", "16:30")
        let first = [Self.block("local:Fahrrad", "14:00"), Self.block("github:Login", "15:30"), unknown]
        let second = [Self.block("local:Fahrrad", "14:00"), Self.block("github:Login", "15:00"), unknown]
        responder.enqueue(Self.dayAnswer(first.joined(separator: ",")))
        responder.enqueue(Self.dayAnswer(second.joined(separator: ",")))

        await planner.plan(scope: .day, anchor: today)

        let batch = try #require(planning.suggestionBatches.first)
        #expect(batch.suggestions.first { $0.taskKey == "github:Login" }?.startMinutes == 15 * 60 + 30)
        #expect(responder.calls.count == 2)
        guard case .user(let retry) = try #require(responder.calls.last?.input.last) else {
            Issue.record("Expected a retry message")
            return
        }
        #expect(retry.contains("Optionale Hinweise zur Abwechslung"))
    }

    @Test func planDay_inputContainsSelectedTasksAsJSON() async throws {
        responder.enqueue(Self.dayAnswer(""))
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        guard case .user(let text) = try #require(responder.calls.first?.input.first) else {
            Issue.record("expected the input as a user message")
            return
        }
        #expect(text.contains("\"id\":\"local:Fahrrad\""))
        #expect(text.contains("\"id\":\"github:Login\""))
        // Due on the 20th: inside the three-day window (proposal 2026-11-18).
        #expect(text.contains("\"id\":\"local:Abgabe\""))
    }

    @Test func planDay_inputIncludesOnlyEffectiveLoadRatings() async throws {
        let (planner, planning) = await make()
        settings.setLoadDefault(.low, forContainer: TaskSource.local.rawValue)
        planning.taskLoads.setManual(.high, for: TaskID(source: .local, rawValue: "Fahrrad"))
        planning.taskLoads.setEstimate(.medium, for: TaskID(source: .github, rawValue: "Login"))
        responder.enqueue(Self.dayAnswer(""))
        await planner.plan(scope: .day, anchor: today)

        guard case .user(let text) = try #require(responder.calls.first?.input.first) else {
            Issue.record("Expected the plan input as a user message")
            return
        }
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
        let input = try #require(object as? [String: Any])
        let tasks = try #require(input["tasks"] as? [[String: Any]])
        let manual = try #require(tasks.first { $0["id"] as? String == "local:Fahrrad" })
        let listDefault = try #require(tasks.first { $0["id"] as? String == "local:Abgabe" })
        let estimated = try #require(tasks.first { $0["id"] as? String == "github:Login" })
        #expect(manual["load"] as? String == "high")
        #expect(listDefault["load"] as? String == "low")
        #expect(estimated["load"] == nil)

        settings.aiLoadRatingEnabled = true
        let optedIn = planner.makeInput(scope: .day, only: nil)
        #expect(optedIn.tasks.first { $0.id == "github:Login" }?.ratedLoad == RatedLoad(level: .medium, source: .ai))
    }

    @Test func explicitLoadEstimateRequiresOptInAndNetwork_andWritesOnlyMissingValues() async throws {
        let (planner, planning) = await make()
        let known = TaskID(source: .local, rawValue: "Fahrrad")
        let missing = TaskID(source: .github, rawValue: "Login")
        settings.setLoadDefault(.low, forContainer: TaskSource.local.rawValue)
        planning.taskLoads.setManual(.high, for: known)

        await planner.estimateTaskLoads(isOnline: true)
        settings.aiLoadRatingEnabled = true
        await planner.estimateTaskLoads(isOnline: false)
        #expect(responder.calls.isEmpty)
        #expect(planning.taskLoads.stored(for: missing) == nil)

        responder.enqueue(#"{"loads":[{"taskId":"github:Login","level":"medium"},{"taskId":"local:Fahrrad","level":"low"},{"taskId":"local:Abgabe","level":"high"}]}"#)
        await planner.estimateTaskLoads(isOnline: true)
        let request = try #require(responder.calls.first)
        #expect(request.schema == "task_loads")
        guard case .user(let input) = try #require(request.input.first) else {
            Issue.record("Expected an estimation request")
            return
        }
        #expect(input.contains("github:Login"))
        #expect(!input.contains("local:Fahrrad"))
        #expect(!input.contains("local:Abgabe"))
        #expect(planning.taskLoads.stored(for: missing)?.source == .ai)
        #expect(planning.taskLoads.stored(for: missing)?.level == .medium)
        #expect(planning.taskLoads.stored(for: known)?.level == .high)
        #expect(planning.suggestionBatches.isEmpty)
    }

    @Test func dayPlanningOffersTheEstimateSchemaOnlyWithOptIn() async throws {
        let (planner, planning) = await make()
        let missing = TaskID(source: .github, rawValue: "Login")
        let response = #"{"blocks":[],"loads":[{"taskId":"github:Login","level":"medium"}]}"#
        responder.enqueue(response)
        await planner.plan(scope: .day, anchor: today)
        #expect(!String(decoding: responder.schemas[0], as: UTF8.self).contains(#""loads""#))
        #expect(planning.taskLoads.stored(for: missing) == nil)

        settings.aiLoadRatingEnabled = true
        responder.enqueue(response)
        await planner.plan(scope: .day, anchor: today)
        #expect(String(decoding: responder.schemas[1], as: UTF8.self).contains(#""loads""#))
        #expect(planning.taskLoads.stored(for: missing)?.source == .ai)
        #expect(planning.taskLoads.stored(for: missing)?.level == .medium)
    }

    @Test func planDay_violations_retriedOnce_thenUnscheduled() async throws {
        calendarStore.storedEvents = [event("Meeting", 18, 14, 15)]
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00") + "," + Self.block("github:Login", "16:00")))
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:30") + "," + Self.block("github:Login", "16:00")))
        let (planner, planning) = await make()

        await planner.plan(scope: .day, anchor: today)

        #expect(responder.calls.count == 2)
        let retry = try #require(responder.calls.last?.input)
        #expect(retry.count == 3)
        guard case .user(let violations) = retry[2] else {
            Issue.record("expected the violations as a user message")
            return
        }
        #expect(violations.contains("local:Fahrrad"))
        #expect(planning.days.first?.suggestions.map(\.taskKey) == ["github:Login"])
        let unscheduled = try #require(planning.suggestionBatches.first?.unscheduled.first)
        #expect(unscheduled.taskKey == "local:Fahrrad")
        #expect(unscheduled.reason == PlanViolation.Reason.overlapsEvent.text)
    }

    @Test func plan_invalidJSON_fails_withoutSuggestions() async {
        responder.enqueue("kein JSON")
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        #expect(planner.state == .failed(AIPlanner.invalidAnswerMessage))
        #expect(planning.suggestionBatches.isEmpty)
    }

    @Test func plan_streamFails_showsErrorMessage() async {
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        #expect(planner.state == .failed(ChatGPTError.incomplete.userMessage))
    }

    @Test func plan_nothingToPlan_sendsNothing() async {
        local.tasks = []
        github.tasks = []
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        #expect(responder.calls.isEmpty)
        #expect(planner.notice == AIPlanner.nothingToPlanMessage)
    }

    @Test func planWeek_onlyFutureDays_periodSchema() async throws {
        responder.enqueue(#"{"assignments":[{"taskId":"local:Abgabe","day":"2026-11-19","reason":"r"}],"unscheduled":[],"risks":[],"estimates":[]}"#)
        let (planner, planning) = await make(scope: .week)
        await planner.plan(scope: .week, anchor: today)
        #expect(responder.calls.first?.schema == "period_plan")
        guard case .user(let text) = try #require(responder.calls.first?.input.first) else { return }
        #expect(!text.contains("2026-11-16"))
        #expect(text.contains("2026-11-18"))
        #expect(planning.days.first { $0.day == PlanDay(year: 2026, month: 11, day: 19) }?.suggestions.map(\.taskKey) == ["local:Abgabe"])
    }

    // MARK: Accepting

    @Test func acceptDaySuggestion_createsBlockInPlanCalendar() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00", 90), estimates: #"{"taskId":"local:Fahrrad","minutes":90}"#))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let suggestion = try #require(planning.days.first?.suggestions.first)

        await planner.accept(suggestion)

        let block = try #require(calendarStore.storedEvents.first)
        #expect(block.calendarID == "plan")
        #expect(block.start == at(18, 14))
        #expect(block.end == at(18, 15, 30))
        #expect(planning.days.first?.suggestions.isEmpty == true)
        #expect(planStore.assignment(for: TaskID(source: .local, rawValue: "Fahrrad")) == today)
        // The estimate is stored locally on acceptance.
        #expect(local.appliedEdits.last.map { if case .set(90) = $0.edit.estimateMinutes { true } else { false } } == true)
    }

    @Test func appliedSuggestion_getsTheTimeBlockDefault() async throws {
        var defaults = settings.reminderDefaults
        defaults.set([.before(amount: 10, unit: .minutes)], for: .timeBlock, isAllDay: false)
        settings.reminderDefaults = defaults
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00", 90), estimates: #"{"taskId":"local:Fahrrad","minutes":90}"#))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let suggestion = try #require(planning.days.first?.suggestions.first)

        await planner.accept(suggestion)

        let block = try #require(calendarStore.storedEvents.first)
        #expect(calendarStore.alarms(ofEvent: block.id) == [.before(amount: 10, unit: .minutes)])
    }

    @Test func accept_githubTask_doesNotWriteEstimateToSource() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("github:Login", "14:00"), estimates: #"{"taskId":"github:Login","minutes":60}"#))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        await planner.accept(try #require(planning.days.first?.suggestions.first))
        #expect(github.appliedEdits.isEmpty)
        #expect(calendarStore.storedEvents.count == 1)
    }

    @Test func accept_jiraCreatesTheLinkedBlockWithoutChangingEitherRemoteEstimate() async throws {
        var item = makeTask("cloud:42", source: .jira, due: DueDate(year: 2026, month: 11, day: 18))
        item.title = "Login"
        item.url = URL(string: "https://team.example.invalid/browse/APP-42")
        let jira = FakeTaskProvider(source: .jira, tasks: [item])
        await taskList.register(jira, reloadOnlySource: true)
        responder.enqueue(Self.dayAnswer(Self.block(item.id.key, "14:00"), estimates: #"{"taskId":"jira:cloud:42","minutes":60}"#))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let suggestion = try #require(planning.days.first?.suggestions.first { $0.taskKey == item.id.key })
        await planner.accept(suggestion)
        #expect(jira.appliedEdits.isEmpty && github.appliedEdits.isEmpty)
        let event = try #require(calendarStore.storedEvents.first)
        #expect(event.title == "APP-42 Login")
        let link = try #require(event.url)
        #expect(TaskLinkURL.parse(link) == item.id)
    }

    @Test func accept_staleSuggestion_overNewEvent_rejected() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let suggestion = try #require(planning.days.first?.suggestions.first)
        calendarStore.storedEvents = [event("Neu", 18, 14, 15)]

        await planner.accept(suggestion)

        #expect(!calendarStore.storedEvents.contains { $0.calendarID == "plan" })
        #expect(planner.notice?.contains(PlanViolation.Reason.overlapsEvent.text) == true)
        #expect(planning.days.first?.suggestions.isEmpty == true)
        #expect(planning.suggestionBatches.first?.unscheduled.map(\.taskKey) == ["local:Fahrrad"])
    }

    @Test func accept_missingPlanCalendar_showsError() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        let telemetry = enabledTelemetry()
        defer { telemetry.setActive(false) }
        let (planner, planning) = await make(telemetry: telemetry)
        await planner.plan(scope: .day, anchor: today, fromPlanningUI: true)
        #expect(telemetry.usage.pendingCount == 1)
        #expect(telemetry.diagnostics.pendingCount == 0)
        let suggestion = try #require(planning.days.first?.suggestions.first)
        calendarStore.calendars = []

        await planner.accept(suggestion)

        #expect(telemetry.usage.pendingCount == 2)
        #expect(telemetry.diagnostics.pendingCount == 1)
        #expect(planner.notice != nil)
        #expect(planning.days.first?.suggestions.map(\.id) == [suggestion.id])
    }

    @Test func acceptAll_week_assignsDays_keepsExistingAssignments() async throws {
        planStore.assign(TaskID(source: .local, rawValue: "Fahrrad"), to: today)
        responder.enqueue(#"{"assignments":[{"taskId":"local:Abgabe","day":"2026-11-19","reason":"r"},{"taskId":"github:Login","day":"2026-11-18","reason":"r"}],"unscheduled":[],"risks":[],"estimates":[]}"#)
        let (planner, planning) = await make(scope: .week)
        await planner.plan(scope: .week, anchor: today)

        await planner.acceptAll()

        #expect(planStore.assignment(for: TaskID(source: .local, rawValue: "Abgabe")) == PlanDay(year: 2026, month: 11, day: 19))
        #expect(planStore.assignment(for: TaskID(source: .github, rawValue: "Login")) == today)
        #expect(planStore.assignment(for: TaskID(source: .local, rawValue: "Fahrrad")) == today)
        #expect(planning.suggestionBatches.allSatisfy { $0.suggestions.isEmpty })
    }

    @Test func acceptAll_partialFailure_keepsRest_reportsCount() async throws {
        responder.enqueue(#"{"assignments":[{"taskId":"local:Abgabe","day":"2026-11-19","reason":"r"},{"taskId":"github:Login","day":"2026-11-18","reason":"r"}],"unscheduled":[],"risks":[],"estimates":[]}"#)
        let (planner, planning) = await make(scope: .week)
        await planner.plan(scope: .week, anchor: today)
        // Meanwhile Login got a work day elsewhere: its suggestion is stale.
        planStore.assign(TaskID(source: .github, rawValue: "Login"), to: PlanDay(year: 2026, month: 11, day: 20))

        await planner.acceptAll()

        #expect(planStore.assignment(for: TaskID(source: .local, rawValue: "Abgabe")) == PlanDay(year: 2026, month: 11, day: 19))
        #expect(planStore.assignment(for: TaskID(source: .github, rawValue: "Login")) == PlanDay(year: 2026, month: 11, day: 20))
        #expect(planner.notice == "1 Vorschlag übernommen, 1 passt nicht mehr.")
        #expect(planning.suggestionBatches.first?.unscheduled.map(\.taskKey) == ["github:Login"])
    }

    @Test func acceptAll_taskWithFutureBlocks_noSilentSkip() async throws {
        let abgabe = TaskID(source: .local, rawValue: "Abgabe")
        let task = try #require(local.tasks.first { $0.id == abgabe })
        try blocks.createBlock(for: task, start: at(21, 9), minutes: 60)
        planStore.unassign(abgabe)
        responder.enqueue(#"{"assignments":[{"taskId":"local:Abgabe","day":"2026-11-19","reason":"r"}],"unscheduled":[],"risks":[],"estimates":[]}"#)
        let (planner, planning) = await make(scope: .week)
        await planner.plan(scope: .week, anchor: today)
        #expect(planning.days.contains { !$0.suggestions.isEmpty })

        await planner.acceptAll()

        #expect(planning.pendingBlockDecision == nil)
        #expect(planStore.assignment(for: abgabe) == PlanDay(year: 2026, month: 11, day: 19))
        #expect(calendarStore.storedEvents.first?.start == at(19, 9))
    }

    @Test func dismiss_removesSuggestion() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00") + "," + Self.block("github:Login", "16:00")))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let first = try #require(planning.days.first?.suggestions.first)

        await planner.dismiss(first)

        #expect(planning.days.first?.suggestions.map(\.taskKey) == ["github:Login"])
        #expect(calendarStore.storedEvents.isEmpty)
        await planner.dismissAll()
        #expect(planning.suggestionBatches.isEmpty)
    }

    @Test func planWeek_keepsOpenDaySuggestions() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        responder.enqueue(#"{"assignments":[{"taskId":"local:Abgabe","day":"2026-11-19","reason":"r"}],"unscheduled":[],"risks":[],"estimates":[]}"#)
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        await planner.plan(scope: .week, anchor: today)
        let all = planning.suggestionBatches.flatMap(\.suggestions).map(\.taskKey)
        #expect(Set(all) == ["local:Fahrrad", "local:Abgabe"])
    }

    @Test func dismissOne_canBeUndone() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let block = try #require(planning.days.first?.suggestions.first)
        await planner.dismiss(block)
        #expect(planner.dismissedCount == 1)
        #expect(planning.days.first?.suggestions.isEmpty == true)
        await planner.undoDismissAll()
        #expect(planning.days.first?.suggestions.map(\.id) == [block.id])
    }

    @Test func acceptOne_canBeUndone() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let block = try #require(planning.days.first?.suggestions.first)
        await planner.accept(block)
        #expect(calendarStore.storedEvents.count == 1)
        #expect(planner.lastAcceptAll?.count == 1)
        await planner.undoAcceptAll()
        #expect(calendarStore.storedEvents.isEmpty)
        #expect(planning.days.first?.suggestions.map(\.id) == [block.id])
    }

    @Test func dismissAll_canBeUndone() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        await planner.dismissAll()
        #expect(planning.suggestionBatches.isEmpty)
        await planner.undoDismissAll()
        #expect(planning.days.first?.suggestions.map(\.taskKey) == ["local:Fahrrad"])
    }

    static func extendedAnswer() -> String {
        #"{"blocks":[{"taskId":"local:Fahrrad","start":"18:00","minutes":60,"reason":"abends"},{"taskId":"github:Login","start":"14:00","minutes":60,"reason":"r"}],"unscheduled":[],"risks":[],"estimates":[],"summary":"Heute ist es eng.","moves":[],"dayChanges":[{"day":"2026-11-18","start":"09:00","end":"20:00","reason":"Sonst wird Fahrrad nicht fertig."}]}"#
    }

    @Test func planDay_dayChange_becomesSuggestion_withDependentBlock() async throws {
        responder.enqueue(Self.extendedAnswer())
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let suggestions = try #require(planning.days.first?.suggestions)
        let change = try #require(suggestions.first { $0.kind == .dayChange })
        #expect(change.startMinutes == 540)
        #expect(change.endMinutes == 1200)
        #expect(suggestions.first { $0.taskKey == "local:Fahrrad" }?.dependsOn == change.id)
        #expect(suggestions.first { $0.taskKey == "github:Login" }?.dependsOn == nil)
        #expect(planning.suggestionBatches.first?.summary == "Heute ist es eng.")
    }

    @Test func planDay_inputContainsLaterDays() async throws {
        responder.enqueue(Self.dayAnswer(""))
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        guard case .user(let text) = try #require(responder.calls.first?.input.first) else { return }
        #expect(text.contains("\"laterDays\""))
        // The next two working days only (Thu 19th, Fri 20th).
        #expect(text.contains("2026-11-20"))
        #expect(!text.contains("2026-11-23"))
    }

    @Test func dependentBlock_waitsForDayChange_thenAcceptAllAppliesBoth() async throws {
        responder.enqueue(Self.extendedAnswer())
        let telemetry = enabledTelemetry()
        defer { telemetry.setActive(false) }
        let (planner, planning) = await make(telemetry: telemetry)
        await planner.plan(scope: .day, anchor: today)
        // A non-UI request and a blocked prerequisite are neither a decision nor a technical error.
        #expect(telemetry.usage.pendingCount == 0)
        let block = try #require(planning.days.first?.suggestions.first { $0.taskKey == "local:Fahrrad" })
        await planner.accept(block)
        #expect(planner.notice == AIPlanner.needsLongerDayMessage)
        #expect(calendarStore.storedEvents.isEmpty)
        #expect(telemetry.usage.pendingCount == 0)
        #expect(telemetry.diagnostics.pendingCount == 0)

        await planner.acceptAll()
        #expect(telemetry.usage.pendingCount == 1)
        #expect(telemetry.diagnostics.pendingCount == 0)
        #expect(planStore.override(on: today) == .hours(WorkHours(startMinutes: 540, endMinutes: 1200)))
        #expect(calendarStore.storedEvents.map(\.start).sorted() == [at(18, 14), at(18, 18)])

        await planner.undoAcceptAll()
        #expect(planStore.override(on: today) == nil)
        #expect(calendarStore.storedEvents.isEmpty)
        #expect(planning.days.first?.suggestions.count == 3)
    }

    @Test func dismissDayChange_movesDependentBlocksToUnscheduled() async throws {
        responder.enqueue(Self.extendedAnswer())
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let change = try #require(planning.days.first?.suggestions.first { $0.kind == .dayChange })
        await planner.dismiss(change)
        #expect(planning.days.first?.suggestions.map(\.taskKey) == ["github:Login"])
        #expect(planning.suggestionBatches.first?.unscheduled.first?.reason == PlanViolation.Reason.outsideWorkHours.text)
    }

    @Test func acceptMove_setsTheNewWorkDay() async throws {
        planStore.assign(TaskID(source: .local, rawValue: "Fahrrad"), to: today)
        responder.enqueue(#"{"blocks":[],"unscheduled":[],"risks":[],"estimates":[],"summary":"Zu voll.","moves":[{"taskId":"local:Fahrrad","day":"2026-11-19","reason":"kann warten"}],"dayChanges":[]}"#)
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let move = try #require(planning.days.first?.suggestions.first { $0.kind == .move })
        #expect(move.fromDay == today)
        await planner.accept(move)
        #expect(planStore.assignment(for: TaskID(source: .local, rawValue: "Fahrrad")) == PlanDay(year: 2026, month: 11, day: 19))
    }

    @Test func fittingP1_isAddedLocally_whenTheModelLeavesItOut() async throws {
        local.tasks.append(TaskItem(id: TaskID(source: .local, rawValue: "Wichtig"), title: "Wichtig", notes: nil, due: nil,
                                    priority: .p1, estimateMinutes: 15, isCompleted: false,
                                    container: TaskContainer(id: "local", name: "Lokal", colorHex: nil), url: nil, version: "1",
                                    editableFields: []))
        responder.enqueue(Self.dayAnswer(""))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let added = try #require(planning.days.first?.suggestions.first { $0.taskKey == "local:Wichtig" })
        #expect(added.reason == AIPlanner.addedLocallyReason)
        #expect(added.minutes == 15)
        #expect(added.startMinutes == 600)
    }

    @Test func omittedP1_isNotAddedAfterItsDeadline() async throws {
        let due = DueDate(year: 2026, month: 11, day: 18, hour: 11)
        var urgent = makeTask("Wichtig", source: .local, due: due)
        urgent.priority = .p1
        urgent.estimateMinutes = 30
        local.tasks.append(urgent)
        calendarStore.storedEvents = [event("Besprechung", 18, 10, 11)]
        responder.enqueue(Self.dayAnswer(Self.block("github:Login", "14:00")))
        let (planner, planning) = await make()

        await planner.plan(scope: .day, anchor: today)

        let batch = try #require(planning.suggestionBatches.first)
        #expect(batch.suggestions.map(\.taskKey) == ["github:Login"])
        #expect(batch.unscheduled.first { $0.taskKey == urgent.id.key }?.reason == PlanViolation.Reason.afterDue.text)
        #expect(responder.calls.count == 1)
    }

    @Test func overdueRecurringP1_isPlannedWithItsEffort() async throws {
        let access = FakeAccessStore()
        access.openRecords = [ReminderRecord(id: "blumen", title: "Blumen gießen", notes: nil, due: DueDate(year: 2026, month: 11, day: 15),
                                             ekPriority: 1, isCompleted: false, listID: "reminders", lastModified: nil,
                                             recurrence: Recurrence(rule: .daily(interval: 3), start: PlanDay(year: 2026, month: 11, day: 15),
                                                                    end: nil, count: nil))]
        access.accessState = .fullAccess
        var reminder = makeTask("blumen", source: .reminders, due: DueDate(year: 2026, month: 11, day: 15))
        reminder.priority = .p1
        await taskList.register(FakeTaskProvider(source: .reminders, tasks: [reminder]))
        RecurringEffortStore(context: container.mainContext).setForAll(15, task: TaskID(source: .reminders, rawValue: "blumen"), from: PlanDay(year: 2026, month: 11, day: 15))
        responder.enqueue(Self.dayAnswer(""))
        let (planner, planning) = await make(reminderStore: access)
        await planner.plan(scope: .day, anchor: today)
        guard case .user(let text) = try #require(responder.calls.first?.input.first) else { return }
        #expect(text.contains("\"id\":\"reminders:blumen\""))
        let block = try #require(planning.days.first?.suggestions.first { $0.taskKey == "reminders:blumen" })
        #expect(block.minutes == 15)
    }

    @Test func longerDaysNever_dropsDayChanges() async throws {
        responder.enqueue(Self.extendedAnswer())
        let (planner, planning) = await make()
        planner.longerDays = { .never }
        await planner.plan(scope: .day, anchor: today)
        #expect(!(planning.days.first?.suggestions.contains { $0.kind == .dayChange } ?? true))
    }

    @Test func suggestions_surviveNewPlanningModel() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        let (_, reopened) = await make()
        #expect(reopened.days.first?.suggestions.map(\.taskKey) == ["local:Fahrrad"])
    }

    @Test func noCallWithoutUserAction() async {
        let transport = FakeAITransport()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let session = ChatGPTSessionStore(store: InMemoryChatGPTCredentialStore(tokens: .valid(now: now)), transport: transport,
                                          now: { now })
        let ai = AIEnvironment(session: session, client: ChatGPTClient(session: session, transport: transport), settings: settings)
        let (_, planning) = await make()
        await ai.refreshAccount()
        await planning.reload()
        planning.scope = .week
        await planning.reload()
        planning.scope = .month
        await planning.reload()
        #expect(transport.requests.isEmpty)
        #expect(responder.calls.isEmpty)
    }
}

// MARK: Moving by hand and talking about suggestions (mockups VM1, VK1, VA1, VR1)

extension AIPlannerTests {
    private func twoBlocks() async throws -> (AIPlanner, PlanningModel, PlanSuggestion, PlanSuggestion) {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00") + "," + Self.block("github:Login", "16:00")))
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let all = try #require(planning.days.first?.suggestions)
        let fahrrad = try #require(all.first { $0.taskKey == "local:Fahrrad" })
        let login = try #require(all.first { $0.taskKey == "github:Login" })
        return (planner, planning, fahrrad, login)
    }

    private func current(_ planning: PlanningModel, _ id: UUID) -> PlanSuggestion? {
        planning.suggestionBatches.flatMap(\.suggestions).first { $0.id == id }
    }

    static func revision(_ reply: String, _ changes: String) -> String {
        #"{"reply":"\#(reply)","changes":[\#(changes)]}"#
    }

    static func change(_ ref: String, _ day: String = "2026-11-18", start: String?, minutes: Int?) -> String {
        let start = start.map { "\"\($0)\"" } ?? "null"
        let minutes = minutes.map(String.init) ?? "null"
        return #"{"ref":"\#(ref)","day":"\#(day)","start":\#(start),"minutes":\#(minutes)}"#
    }

    @Test func moveByHand_staysSuggestion_andRemembersTheAIPosition() async throws {
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        let error = await planner.moveSuggestion(fahrrad, day: today, start: 11 * 60, minutes: 30)
        #expect(error == nil)
        let moved = try #require(current(planning, fahrrad.id))
        #expect(moved.startMinutes == 11 * 60)
        #expect(moved.minutes == 30)
        #expect(moved.aiPosition == SuggestionPosition(kind: .block, day: today, startMinutes: 14 * 60, minutes: 60))
        #expect(moved.isMovedByUser)
        #expect(calendarStore.storedEvents.isEmpty)
        #expect(responder.calls.count == 1)  // moving by hand calls nothing (§8.4)
    }

    @Test func moveByHand_ontoAnEvent_isRefused() async throws {
        calendarStore.storedEvents = [event("Meeting", 18, 11, 12)]
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        let error = await planner.moveSuggestion(fahrrad, day: today, start: 11 * 60, minutes: 60)
        #expect(error != nil)
        #expect(current(planning, fahrrad.id)?.startMinutes == 14 * 60)
        #expect(current(planning, fahrrad.id)?.isMovedByUser == false)
    }

    @Test func moveByHand_canBeReset_andAcceptUsesTheNewPlace() async throws {
        let (planner, planning, fahrrad, login) = try await twoBlocks()
        _ = await planner.moveSuggestion(fahrrad, day: today, start: 11 * 60, minutes: 60)
        await planner.resetSuggestion(try #require(current(planning, fahrrad.id)))
        #expect(current(planning, fahrrad.id)?.startMinutes == 14 * 60)
        #expect(current(planning, fahrrad.id)?.isMovedByUser == false)

        _ = await planner.moveSuggestion(login, day: today, start: 15 * 60, minutes: 60)
        await planner.acceptAll()
        #expect(calendarStore.storedEvents.map(\.start).sorted() == [at(18, 14), at(18, 15)])
    }

    @Test func moveByHand_toAnotherDay_becomesAMove() async throws {
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let error = await planner.moveSuggestion(fahrrad, day: tomorrow, start: nil, minutes: nil)
        #expect(error == nil)
        let moved = try #require(current(planning, fahrrad.id))
        #expect(moved.kind == .move)
        #expect(moved.day == tomorrow)
        #expect(moved.fromDay == today)
        #expect(moved.isMovedByUser)
    }

    @Test func revise_changesOnlyReferencedSuggestions_inPlace() async throws {
        let (planner, planning, fahrrad, login) = try await twoBlocks()
        responder.enqueue(Self.revision("Getauscht.", Self.change("s1", start: "16:00", minutes: 60) + "," + Self.change("s2", start: "14:00", minutes: 60)))
        await planner.revise(fahrrad, comment: "Fahrrad später")
        #expect(responder.calls.last?.schema == "suggestion_revision")
        let newFahrrad = try #require(current(planning, fahrrad.id))
        let newLogin = try #require(current(planning, login.id))
        #expect(newFahrrad.startMinutes == 16 * 60)
        #expect(newLogin.startMinutes == 14 * 60)
        #expect(newFahrrad.previousPosition?.startMinutes == 14 * 60)
        let conversation = try #require(planning.suggestionBatches.first?.conversation)
        #expect(conversation.map(\.role) == [.user, .assistant])
        #expect(conversation.last?.text == "Getauscht.")
        #expect(conversation.last?.changes?.count == 2)
        #expect(planner.revisionError == nil)
    }

    @Test func revise_neverMovesWhatTheUserMoved_exceptTheCommentedOne() async throws {
        let (planner, planning, fahrrad, login) = try await twoBlocks()
        _ = await planner.moveSuggestion(login, day: today, start: 15 * 60 + 30, minutes: 60)
        responder.enqueue(Self.revision("Verschoben.", Self.change("s2", start: "11:00", minutes: 60) + "," + Self.change("s1", start: "11:00", minutes: 60)))
        await planner.revise(fahrrad, comment: "früher")
        #expect(current(planning, login.id)?.startMinutes == 15 * 60 + 30)
        #expect(current(planning, fahrrad.id)?.startMinutes == 11 * 60)
        #expect(planning.suggestionBatches.first?.conversation?.last?.rejected?.isEmpty == false)
    }

    @Test func revise_rejectsAChangeThatDoesNotFit() async throws {
        calendarStore.storedEvents = [event("Meeting", 18, 11, 12)]
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        responder.enqueue(Self.revision("Früher.", Self.change("s1", start: "11:00", minutes: 60)))
        await planner.revise(fahrrad, comment: "früher")
        #expect(current(planning, fahrrad.id)?.startMinutes == 14 * 60)
        let answer = try #require(planning.suggestionBatches.first?.conversation?.last)
        #expect(answer.changes?.isEmpty == true)
        #expect(answer.rejected?.first?.contains("Fahrrad") == true)
    }

    @Test func revise_canBeUndone() async throws {
        let (planner, planning, fahrrad, login) = try await twoBlocks()
        let before = planning.suggestionBatches.first?.suggestions
        responder.enqueue(Self.revision("Getauscht.", Self.change("s1", start: "16:00", minutes: 60) + "," + Self.change("s2", start: "14:00", minutes: 60)))
        await planner.revise(fahrrad, comment: "tauschen")
        let batch = try #require(planning.suggestionBatches.first)
        await planner.undoRevision(of: batch.id)
        #expect(planning.suggestionBatches.first?.suggestions == before)
        #expect(current(planning, login.id)?.startMinutes == 16 * 60)
    }

    // MARK: All suggestions (plan ki-vorschlaege-anpassen, task E2)

    @Test func reviseBatch_sendsAllOpenSuggestionsWithoutFocus() async throws {
        let (planner, planning, fahrrad, login) = try await twoBlocks()
        let batch = try #require(planning.suggestionBatches.first)
        responder.enqueue(Self.revision("Beide später.", Self.change("s1", start: "16:00", minutes: 60) + "," + Self.change("s2", start: "17:00", minutes: 60)))

        await planner.revise(batch: batch, comment: "Alles etwas später")

        #expect(responder.calls.last?.schema == "suggestion_revision")
        let sent = try #require(responder.calls.last?.input.compactMap { item -> String? in if case .user(let text) = item { text } else { nil } }.joined())
        let object = try #require(try JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: Any])
        #expect(object["about"] as? String == "" && object["comment"] as? String == "Alles etwas später")
        #expect((object["suggestions"] as? [[String: Any]])?.count == 2)
        #expect(current(planning, fahrrad.id)?.startMinutes == 16 * 60 && current(planning, login.id)?.startMinutes == 17 * 60)
        let conversation = try #require(planning.suggestionBatches.first?.conversation)
        #expect(conversation.map(\.role) == [.user, .assistant] && conversation.allSatisfy { $0.suggestionID == nil })
        #expect(planner.revisionError == nil && planner.revisingID == nil)
        #expect(responder.instructions.last?.contains("alle Vorschläge") == true)
    }

    @Test func reviseBatch_keepsMovedSuggestions() async throws {
        let (planner, planning, fahrrad, login) = try await twoBlocks()
        _ = await planner.moveSuggestion(login, day: today, start: 15 * 60 + 30, minutes: 60)
        let batch = try #require(planning.suggestionBatches.first)
        responder.enqueue(Self.revision("Beide früher.", Self.change("s1", start: "11:00", minutes: 60) + "," + Self.change("s2", start: "11:00", minutes: 60)))

        await planner.revise(batch: batch, comment: "früher")

        // Without a focus nothing the user moved is changed, not even by name.
        #expect(current(planning, login.id)?.startMinutes == 15 * 60 + 30)
        #expect(current(planning, fahrrad.id)?.startMinutes == 11 * 60)
        #expect(planning.suggestionBatches.first?.conversation?.last?.rejected?.isEmpty == false)
    }

    @Test func reviseBatch_undo() async throws {
        let (planner, planning, _, _) = try await twoBlocks()
        let before = planning.suggestionBatches.first?.suggestions
        let batch = try #require(planning.suggestionBatches.first)
        responder.enqueue(Self.revision("Getauscht.", Self.change("s1", start: "16:00", minutes: 60) + "," + Self.change("s2", start: "14:00", minutes: 60)))
        await planner.revise(batch: batch, comment: "tauschen")
        #expect(planning.suggestionBatches.first?.suggestions != before)

        await planner.undoRevision(of: batch.id)

        #expect(planning.suggestionBatches.first?.suggestions == before)
    }

    @Test func revise_sendsComment_userMoves_statusAndPreferences() async throws {
        let (planner, _, fahrrad, login) = try await twoBlocks()
        planner.preferences = { ["Mails nicht nach 18 Uhr einplanen."] }
        _ = await planner.moveSuggestion(login, day: today, start: 15 * 60 + 30, minutes: 60)
        responder.enqueue(Self.revision("Gut so.", ""))
        await planner.revise(fahrrad, comment: "Nach 18 Uhr keine Mails")
        guard case .user(let text) = try #require(responder.calls.last?.input.last) else {
            Issue.record("expected the request as a user message")
            return
        }
        #expect(text.contains("Nach 18 Uhr keine Mails"))
        #expect(text.contains("\"about\":\"s1\""))
        #expect(text.contains("\"status\":\"movedByUser\""))
        #expect(text.contains("\"aiStart\":\"16:00\""))
        #expect(responder.instructions.last?.contains("Mails nicht nach 18 Uhr einplanen.") == true)
        #expect(responder.instructions.first?.contains("Mails nicht nach 18 Uhr einplanen.") == false)
    }

    // MARK: Language

    @Test func planDay_asksForReasonsInTheAppLanguage() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        planner.language = { .english }
        await planner.plan(scope: .day, anchor: today)
        let german = try #require(responder.instructions.first)
        let english = try #require(responder.instructions.last)
        #expect(german.contains("auf Deutsch"))
        #expect(!german.contains("Englisch"))
        #expect(english.contains("auf Englisch (English)"))
        #expect(!english.contains("auf Deutsch"))
    }

    @Test func revise_repliesInTheCommentLanguage_orTheAppLanguage() async throws {
        let (planner, _, fahrrad, _) = try await twoBlocks()
        responder.enqueue(Self.revision("Gut so.", ""))
        responder.enqueue(Self.revision("Fine.", ""))
        await planner.revise(fahrrad, comment: "früher")
        planner.language = { .english }
        await planner.revise(fahrrad, comment: "earlier")
        let german = try #require(responder.instructions.dropLast().last)
        let english = try #require(responder.instructions.last)
        #expect(german.contains("in der Sprache des Kommentars"))
        #expect(german.contains("sonst auf Deutsch"))
        #expect(english.contains("in der Sprache des Kommentars"))
        #expect(english.contains("sonst auf Englisch (English)"))
        #expect(!english.contains("auf Deutsch"))
    }

    @Test func replan_keepsSuggestionsTheUserMoved() async throws {
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        _ = await planner.moveSuggestion(fahrrad, day: today, start: 11 * 60, minutes: 60)
        responder.enqueue(Self.dayAnswer(Self.block("github:Login", "15:00")))
        await planner.plan(scope: .day, anchor: today)
        guard case .user(let text) = try #require(responder.calls.last?.input.first) else { return }
        #expect(!text.contains("\"id\":\"local:Fahrrad\""))
        let all = planning.suggestionBatches.flatMap(\.suggestions)
        #expect(all.first { $0.id == fahrrad.id }?.startMinutes == 11 * 60)
        #expect(all.contains { $0.taskKey == "github:Login" && $0.startMinutes == 15 * 60 })
    }

    @Test func oldStoredBatch_stillDecodes() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","scope":"day","days":[{"year":2026,"month":11,"day":18}],"createdAt":0,"suggestions":[{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"block","taskKey":"local:Fahrrad","title":"Fahrrad","day":{"year":2026,"month":11,"day":18},"startMinutes":840,"minutes":60,"reason":"r"}],"unscheduled":[],"risks":[],"estimates":{}}"#
        let batch = try JSONDecoder().decode(SuggestionBatch.self, from: Data(json.utf8))
        #expect(batch.suggestions.first?.isMovedByUser == false)
        #expect(batch.conversation == nil)
    }

    @Test func acceptAfterRevision_cannotBeUndoneIntoADuplicate() async throws {
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        responder.enqueue(Self.revision("Später.", Self.change("s1", start: "15:00", minutes: 60)))
        await planner.revise(fahrrad, comment: "später")
        await planner.accept(try #require(current(planning, fahrrad.id)))
        #expect(planning.suggestionBatches.first?.revisionUndo == nil)
        await planner.undoRevision(of: try #require(planning.suggestionBatches.first?.id))
        #expect(current(planning, fahrrad.id) == nil)
    }

    @Test func dismissThenAccept_undoDismissDoesNotBringTheAcceptedBack() async throws {
        let (planner, planning, fahrrad, login) = try await twoBlocks()
        await planner.dismiss(fahrrad)
        await planner.accept(try #require(current(planning, login.id)))
        await planner.undoDismissAll()
        #expect(current(planning, login.id) == nil)
        #expect(calendarStore.storedEvents.count == 1)
    }

    @Test func replan_dropsMovedSuggestionsOfFinishedTasks() async throws {
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        _ = await planner.moveSuggestion(fahrrad, day: today, start: 11 * 60, minutes: 60)
        await taskList.complete(try #require(fahrrad.taskID))
        responder.enqueue(Self.dayAnswer(Self.block("github:Login", "15:00")))
        await planner.plan(scope: .day, anchor: today)
        #expect(planning.suggestionBatches.flatMap(\.suggestions).first { $0.id == fahrrad.id } == nil)
    }

    @Test func blockMovedToAnotherDay_acceptsAsWorkDayWithoutBlock() async throws {
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        let tomorrow = today.adding(days: 1, calendar: calendar)
        _ = await planner.moveSuggestion(fahrrad, day: tomorrow, start: nil, minutes: nil)
        await planner.accept(try #require(current(planning, fahrrad.id)))
        #expect(planStore.assignment(for: try #require(fahrrad.taskID)) == tomorrow)
        #expect(calendarStore.storedEvents.isEmpty)
    }

    @Test func longerDay_isDropped_whenNoBlockNeedsItAnymore() async throws {
        responder.enqueue(Self.extendedAnswer())
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        let late = try #require(planning.days.first?.suggestions.first { $0.taskKey == "local:Fahrrad" })
        #expect(late.dependsOn != nil)
        _ = await planner.moveSuggestion(late, day: today, start: 15 * 60, minutes: 60)
        #expect(planning.suggestionBatches.flatMap(\.suggestions).contains { $0.kind == .dayChange } == false)
    }

    @Test func revise_weekPlan_movesAnAssignmentToAnotherDayOfThePlan() async throws {
        responder.enqueue(#"{"assignments":[{"taskId":"local:Abgabe","day":"2026-11-19","reason":"r"}],"unscheduled":[],"risks":[],"estimates":[]}"#)
        let (planner, planning) = await make(scope: .week)
        await planner.plan(scope: .week, anchor: today)
        let assignment = try #require(planning.suggestionBatches.flatMap(\.suggestions).first { $0.taskKey == "local:Abgabe" })
        responder.enqueue(Self.revision("Freitag.", Self.change("s1", "2026-11-20", start: nil, minutes: nil)))
        await planner.revise(assignment, comment: "lieber Freitag")
        let changed = try #require(current(planning, assignment.id))
        #expect(changed.day == PlanDay(year: 2026, month: 11, day: 20))
        #expect(changed.kind == .assignment)
        #expect(changed.previousPosition?.day == PlanDay(year: 2026, month: 11, day: 19))
    }

    @Test func timeAndDayParsing_rejectsValuesOutOfRange() {
        #expect(AIPlanner.minutes("09:30") == 570)
        #expect(AIPlanner.minutes("24:00") == 1440)
        #expect(AIPlanner.minutes("99:00") == nil)
        #expect(AIPlanner.minutes("10:75") == nil)
        #expect(AIPlanner.planDay("2026-11-18") == PlanDay(year: 2026, month: 11, day: 18))
        #expect(AIPlanner.planDay("2026-13-45") == nil)
        #expect(AIPlanner.planDay("2026-02-30") == nil)
    }

    @Test func plan_cutStreamWithoutCompletion_isNotStored() async throws {
        responder.enqueueEvents([.textDelta(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))])
        let (planner, planning) = await make()
        await planner.plan(scope: .day, anchor: today)
        #expect(planning.suggestionBatches.isEmpty)
        #expect(planner.state != .idle)
    }

    @Test func newPlan_dropsUndoOfEarlierActions() async throws {
        let (planner, planning, fahrrad, _) = try await twoBlocks()
        await planner.dismiss(fahrrad)
        #expect(planner.dismissedCount == 1)
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        await planner.plan(scope: .day, anchor: today)
        #expect(planner.lastDismissed.isEmpty)
        #expect(planning.suggestionBatches.count == 1)
    }

    // MARK: Planning tomorrow (plan-tomorrow, step 5)

    private var tomorrow: PlanDay { PlanDay(year: 2026, month: 11, day: 19) }

    /// The JSON the model got in the last planning call.
    private func lastInputText() -> String {
        guard case .user(let text)? = responder.calls.last?.input.first else { return "" }
        return text
    }

    @Test func planTomorrow_usesRecurringEffortOfPlannedDay() async throws {
        let reminderStore = FakeAccessStore()
        reminderStore.accessState = .fullAccess
        reminderStore.openRecords = [ReminderRecord(id: "k", title: "Training", notes: nil, due: DueDate(year: 2026, month: 11, day: 19),
                                                    ekPriority: 0, isCompleted: false, listID: "reminders", lastModified: nil,
                                                    recurrence: Recurrence(rule: .daily(interval: 1), start: today, end: nil, count: nil))]
        await taskList.register(FakeTaskProvider(source: .reminders,
                                                 tasks: [makeTask("k", source: .reminders, due: DueDate(year: 2026, month: 11, day: 19))]))
        let efforts = RecurringEffortStore(context: container.mainContext)
        efforts.setForAll(30, task: TaskID(source: .reminders, rawValue: "k"), from: today)
        efforts.setForDay(90, task: TaskID(source: .reminders, rawValue: "k"), day: tomorrow)
        let (planner, planning) = await make(reminderStore: reminderStore)
        planning.anchor = tomorrow
        await planning.reload()

        let input = planner.makeInput(scope: .day, only: nil)

        #expect(input.tasks.first { $0.id == "reminders:k" }?.minutes == 90)
    }

    @Test func planTomorrow_keepsTodaysBatch() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00")))
        responder.enqueue(Self.dayAnswer(Self.block("local:Abgabe", "09:00")))
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        await planner.plan(scope: .day, anchor: tomorrow)

        let days = Set(store.batches().flatMap(\.suggestions).map(\.day))
        #expect(days == [today, tomorrow])
    }

    @Test func planTomorrow_includesTasksWithOpenSuggestionForToday() async throws {
        // Decision 7: an open suggestion for today does not keep a task out of tomorrow's plan.
        responder.enqueue(Self.dayAnswer(Self.block("local:Abgabe", "14:00")))
        responder.enqueue(Self.dayAnswer(""))
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        await planner.plan(scope: .day, anchor: tomorrow)
        #expect(lastInputText().contains("\"id\":\"local:Abgabe\""))
    }

    @Test func planToday_excludesTasksWithOpenSuggestionForAnotherFutureDay() async throws {
        responder.enqueue(Self.dayAnswer(Self.block("local:Abgabe", "09:00")))
        responder.enqueue(Self.dayAnswer(""))
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: tomorrow)
        await planner.plan(scope: .day, anchor: today)
        #expect(!lastInputText().contains("\"id\":\"local:Abgabe\""))
        #expect(lastInputText().contains("\"id\":\"local:Fahrrad\""))
    }

    @Test func planTomorrow_carriesTodaysLeftovers_onlyWhenTodayIsOver() async throws {
        // 10:00: Fahrrad is due today and can still be done today.
        responder.enqueue(Self.dayAnswer(""))
        let (morningPlanner, _) = await make()
        await morningPlanner.plan(scope: .day, anchor: tomorrow)
        #expect(!lastInputText().contains("\"id\":\"local:Fahrrad\""))

        // 18:40: today's work time is over; Fahrrad goes along and its block tomorrow is valid.
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "09:00")))
        let evening = at(18, 18, 40)
        let (planner, planning) = await make(now: { evening })
        await planner.plan(scope: .day, anchor: tomorrow)
        #expect(lastInputText().contains("\"id\":\"local:Fahrrad\""))
        let suggestion = try #require(planning.days.first?.suggestions.first { $0.taskKey == "local:Fahrrad" })
        #expect(responder.calls.count == 2)  // no retry: nothing was rejected

        await planner.accept(suggestion)

        #expect(planner.notice == nil)
        #expect(calendarStore.storedEvents.contains { $0.start == at(19, 9) })
    }

    @Test func replanToday_keepsTasksTheReplacedPlanSuggestedToMove() async throws {
        // The day batch a new plan replaces must not keep its own tasks out (its move points to another day).
        let move = PlanSuggestion(id: UUID(), kind: .move, taskKey: "local:Fahrrad", title: "Fahrrad",
                                  day: PlanDay(year: 2026, month: 11, day: 20), startMinutes: nil, minutes: nil, reason: "r",
                                  fromDay: today)
        store.replace(with: SuggestionBatch(id: UUID(), scope: .day, days: [today], createdAt: testNow(), suggestions: [move],
                                            unscheduled: [], risks: [], estimates: [:]))
        responder.enqueue(Self.dayAnswer(""))
        let (planner, _) = await make()
        await planner.plan(scope: .day, anchor: today)
        #expect(lastInputText().contains("\"id\":\"local:Fahrrad\""))
    }

    @Test func planLaterDay_inTheEvening_doesNotCarryTodaysLeftovers() async throws {
        // Decision 6: leftovers go to the next planning day (Thursday), not to Friday.
        responder.enqueue(Self.dayAnswer(""))
        let evening = at(18, 18, 40)
        let (planner, _) = await make(now: { evening })
        await planner.plan(scope: .day, anchor: PlanDay(year: 2026, month: 11, day: 20))
        #expect(!lastInputText().contains("\"id\":\"local:Fahrrad\""))
    }

    @Test func contextMenuPlanAnchor_usesShownFutureDay() {
        #expect(TaskContextMenu.aiPlanAnchor(shownDay: tomorrow, today: today) == tomorrow)
        #expect(TaskContextMenu.aiPlanAnchor(shownDay: PlanDay(year: 2026, month: 11, day: 17), today: today) == today)
        #expect(TaskContextMenu.aiPlanAnchor(shownDay: nil, today: today) == today)
    }

    @Test func instructions_dayPlan_explainPlannedDay() {
        let text = AIPlanner.instructions(.day, language: .app)
        #expect(text.contains("days[0]"))
    }

    @Test func instructions_dayPlanIncludeConfiguredVarietyWithoutMakingItAHardRule() {
        let rules = DayPlannerRules(variety: .strong, focusMinutes: 75, recoveryMinutes: 20)
        let day = AIPlanner.instructions(.day, language: .german, dayRules: rules)
        #expect(day.contains("Zeiten und Fristen gehen vor"))
        #expect(day.contains("Fokuslänge beträgt 75 Minuten"))
        #expect(day.contains("6 umgekehrt angeordnete Aufgabenpaare"))
        #expect(day.contains("20 Minuten zur Erholung"))
        #expect(day.contains("Zwei Aufgaben mit hohem Anspruch dürfen"))

        let withoutVariety = AIPlanner.instructions(.day, language: .german, dayRules: DayPlannerRules(variety: .off))
        #expect(withoutVariety.contains("Zeiten und Fristen gehen vor"))
        #expect(!withoutVariety.contains("Abwechslung:"))

        let week = AIPlanner.instructions(.week, language: .german, dayRules: rules)
        #expect(!week.contains("Abwechslung:"))
    }

    // MARK: Side findings (plan-tomorrow, step 6)

    /// A day batch with a block for Fahrrad today and a week batch with a work day for Abgabe on Thursday.
    private func dayAndWeekBatches() {
        let block = PlanSuggestion(id: UUID(), kind: .block, taskKey: "local:Fahrrad", title: "Fahrrad", day: today,
                                   startMinutes: 14 * 60, minutes: 60, reason: "r")
        let assignment = PlanSuggestion(id: UUID(), kind: .assignment, taskKey: "local:Abgabe", title: "Abgabe", day: tomorrow,
                                        startMinutes: nil, minutes: nil, reason: "r")
        store.replace(with: SuggestionBatch(id: UUID(), scope: .week, days: (16...22).map { PlanDay(year: 2026, month: 11, day: $0) },
                                            createdAt: testNow(), suggestions: [assignment], unscheduled: [], risks: [], estimates: [:]))
        store.replace(with: SuggestionBatch(id: UUID(), scope: .day, days: [today], createdAt: testNow(), suggestions: [block],
                                            unscheduled: [], risks: [], estimates: [:]))
    }

    private var weekSuggestions: [PlanSuggestion] {
        store.batches().filter { $0.scope == .week }.flatMap(\.suggestions)
    }

    @Test func acceptAll_dayScope_leavesWeekBatchUntouched() async throws {
        dayAndWeekBatches()
        let (planner, _) = await make()

        await planner.acceptAll(scope: .day)

        #expect(calendarStore.storedEvents.contains { $0.start == at(18, 14) })
        #expect(planStore.assignment(for: TaskID(source: .local, rawValue: "Abgabe")) == nil)
        #expect(weekSuggestions.map(\.taskKey) == ["local:Abgabe"])

        await planner.undoAcceptAll()

        #expect(weekSuggestions.map(\.taskKey) == ["local:Abgabe"])
        #expect(store.batches().filter { $0.scope == .day }.flatMap(\.suggestions).map(\.taskKey) == ["local:Fahrrad"])
    }

    @Test func dismissAll_dayScope_leavesWeekBatchUntouched() async throws {
        dayAndWeekBatches()
        let (planner, _) = await make()

        await planner.dismissAll(scope: .day)

        #expect(weekSuggestions.map(\.taskKey) == ["local:Abgabe"])
        #expect(store.batches().filter { $0.scope == .day }.isEmpty)
        #expect(planner.dismissedCount == 1)
    }

    // MARK: Expected effort (plan P3, #162)

    @Test func instructions_mentionExpectedMinutesOnlyWhenPresent() {
        let without = AIPlanner.instructions(.day, language: .german)
        let with = AIPlanner.instructions(.day, language: .german, usesExpectedMinutes: true)
        #expect(!without.contains("expectedMinutes"))
        #expect(with.contains("expectedMinutes: erwarteter Aufwand aus bisherigen Messungen der Person"))
        #expect(with.contains("statt minutes"))
    }

    @Test func historySwitchOff_sendsNoExpectedMinutes() async throws {
        var bike = makeTask("Fahrrad", source: .local, due: DueDate(year: 2026, month: 11, day: 18))
        bike.estimateMinutes = 30
        local.tasks = [bike]
        github.tasks = []
        // Three measured completions that took 1.5 times the estimate.
        let focusStore = FocusStore(context: container.mainContext)
        let tracker = EffortTracker(store: focusStore, blocks: blocks, calendarStore: calendarStore, settings: settings, now: testNow)
        for offset in 1...3 {
            focusStore.add(EffortSampleRecord(taskKey: "local:alt\(offset)", source: .local, labels: [], estimateMinutes: 30, actualMinutes: 45,
                                              method: .blocks, completedAt: testNow().addingTimeInterval(TimeInterval(-offset * 86_400))))
        }
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00", 45)))
        responder.enqueue(Self.dayAnswer(Self.block("local:Fahrrad", "14:00", 45)))
        let (planner, _) = await make()
        planner.expectedMinutes = { tracker.expectedMinutes(for: $0) }
        await planner.plan(scope: .day, anchor: today)
        #expect(lastInputText().contains("\"expectedMinutes\":45"))
        #expect(responder.instructions.last?.contains("expectedMinutes: erwarteter Aufwand") == true)

        settings.effortHistoryInPlanning = false
        await planner.plan(scope: .day, anchor: today)
        #expect(!lastInputText().contains("expectedMinutes"))
        #expect(responder.instructions.last?.contains("expectedMinutes") == false)
    }
}
