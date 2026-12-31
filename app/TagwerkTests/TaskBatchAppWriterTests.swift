import Foundation
import GitHubKit
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct TaskBatchAppWriterTests {
    private typealias Step = ConfirmedTaskBatch.Step
    private let container: ModelContainer
    private let journal = TestTaskBatchJournal()
    private let local = Step(id: UUID(), target: .local, title: "Agenda", checklist: ["Review"], estimateMinutes: 45, load: .high)
    private let reminder = Step(id: UUID(), target: .reminders(listID: "work"), title: "Call", notes: "Follow up",
                                due: DueDate(year: 2027, month: 2, day: 1, hour: 9), estimateMinutes: 10, priority: .p2, load: .low)
    private let store = InMemoryReminderStore(lists: [ListInfo(id: "work", title: "Work", colorHex: nil, kind: .other)])

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }

    private func writer(remote: (any TaskProvider)? = nil) async -> TaskBatchAppWriter {
        let local = LocalTaskProvider(context: container.mainContext)
        let reminders = RemindersTaskProvider(store: store, estimates: SwiftDataEstimateStore(context: container.mainContext),
                                              selectedListIDs: { nil })
        var providers: [any TaskProvider] = [local, reminders]
        if let remote { providers.append(remote) }
        let model = TaskListModel(providers: providers)
        await model.reload()
        return TaskBatchAppWriter(model: model, container: container, remoteAllowed: { _ in true },
                                  reminderAllowed: { id in store.accessState == .fullAccess && id == "work" })
    }

    private func run(_ batch: ConfirmedTaskBatch, using writer: TaskBatchAppWriter,
                     request: ConfirmedTaskBatchService.Request = .start,
                     progress: (ConfirmedTaskBatchService.Progress) -> Void = { _ in }) async throws -> TaskBatchRecord {
        try await writer.model.confirmedBatches.run(batch, request: request, journal: journal, writer: writer,
                                                   calendar: writer.model.calendar, progress: progress)
    }

    @Test func localAndReminderUseRealProjectionsActivityAndManualRatings() async throws {
        let writer = await writer()
        var activity: [TaskActivityEntry] = []
        writer.model.onActivity = { activity += $0 }
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, reminder])
        let first = try await run(batch, using: writer)
        #expect(try await run(batch, using: writer) == first)
        #expect(store.createCount == 1)
        let items = writer.model.items
        #expect(items.map(\.id.source) == [.local, .reminders])
        #expect(activity.map(\.taskKey) == items.map(\.id.key))
        let agenda = try #require(items.first)
        let call = try #require(items.last)
        #expect(agenda.notes == "- [ ] Review" && agenda.estimateMinutes == 45)
        #expect(call.container.id == "work" && call.due == reminder.due && call.estimateMinutes == 10 && call.priority == .p2)
        let ratings = TaskLoadStore(context: ModelContext(container)).all()
        #expect(ratings[agenda.id]?.level == .high && ratings[call.id]?.level == .low)
        #expect(ratings.values.allSatisfy { $0.source == .manual })
        await writer.model.reload()
        #expect(Set(writer.model.items.map(\.id)) == Set(items.map(\.id)))
    }

    @Test func stagingFailureRollsBackTasksAndLoadsAndNeverWritesToReminders() async throws {
        var writer = await writer()
        let other = Step(id: UUID(), target: .local, title: "Minutes", load: .medium)
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [reminder, local, other])
        writer.stageLocal = { context, ids in
            #expect(ids.count == 2 && context.hasChanges)
            throw TestTaskBatchJournal.Failure.storage
        }
        let failed = try await run(batch, using: writer)
        #expect(failed.retryableIDs == [local.id, other.id] && failed.pendingIDs == [reminder.id])
        #expect(writer.model.items.isEmpty && store.createCount == 0)
        let reader = ModelContext(container)
        #expect(try reader.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<TaskLoadRecord>()) == 0)
    }

    @Test func accessRevokedBetweenWritesAllowsOnlyTheMissedReminderToBeRetried() async throws {
        let writer = await writer()
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, reminder])
        let first = try await run(batch, using: writer) { progress in
            if progress.active == [reminder.id] { store.accessState = .denied }
        }
        #expect(first.retryableIDs == [reminder.id] && store.createCount == 0)
        store.accessState = .fullAccess
        _ = try await run(batch, using: writer, request: .resume(first.retryableIDs))
        #expect(store.createCount == 1 && writer.model.items.count == 2)
    }

    @Test func githubFailedReadbackIsNeverResent() async throws {
        let transport = BatchGitHubTransport()
        let credentials = MemoryCredentials()
        try credentials.save(GitHubCredentials(accessToken: "fixture", refreshToken: nil, accessExpiresAt: nil, refreshExpiresAt: nil))
        let tokens = TokenManager(store: credentials, client: DeviceFlowClient(clientID: "fixture", transport: transport))
        let github = GitHubTaskProvider(api: GitHubAPI(transport: transport, tokens: tokens), tokens: tokens,
                                        cache: SwiftDataGitHubCache(context: container.mainContext), selectedProjectIDs: { nil })
        let writer = await writer(remote: github)
        let other = Step(id: UUID(), target: .github(login: "other", repository: "team/demo", projectIDs: []), title: "Issue")
        await #expect(throws: TaskBatchError.unavailable(other.id)) {
            try await run(ConfirmedTaskBatch(id: UUID(), steps: [local, other]), using: writer)
        }
        #expect(writer.model.items.isEmpty && journal.saves == 0)
        let step = Step(id: UUID(), target: .github(login: "viewer", repository: "team/demo", projectIDs: []), title: "Issue")
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [step])
        let result = try await run(batch, using: writer)
        #expect(result.outcomes[step.id] == .unconfirmed)
        await #expect(throws: TaskBatchError.unsafeRetry) {
            try await run(batch, using: writer, request: .resume([step.id]))
        }
        #expect(await transport.creates == 1)
    }

    #if DEBUG && targetEnvironment(simulator)
    @Test func jiraSeparatesAnAcceptedPostFromAnUnknownWrite() async throws {
        let network = JiraFixture()
        let source = DemoJira.provider(transport: network)
        let writer = await writer(remote: source)
        let project = try #require(source.catalog.projects.first)
        let target = ConfirmedTaskBatch.Target.jira(accountID: source.account.accountID, projectID: project.id, issueTypeID: "1")
        let invalid = Step(id: UUID(), target: target, title: "Unavailable priority", priority: .p2)
        await #expect(throws: TaskBatchError.unavailable(invalid.id)) {
            try await run(ConfirmedTaskBatch(id: UUID(), steps: [reminder, invalid]), using: writer)
        }
        #expect(store.createCount == 0 && journal.saves == 0)
        let accepted = Step(id: UUID(), target: target, title: "Accepted")
        let unknown = Step(id: UUID(), target: target, title: "Timeout")
        let success = Step(id: UUID(), target: target, title: "Success", estimateMinutes: 25, priority: .p1, load: .low)
        await network.fail("/issue", method: "POST")
        await network.fail("/issue/43")
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [unknown, accepted, success])
        let result = try await run(batch, using: writer)
        #expect(result.outcomes[accepted.id] == .jiraCreated(key: "APP-43"))
        #expect(result.outcomes[unknown.id] == .unconfirmed)
        guard case .created(let id, _, _) = result.outcomes[success.id] else { Issue.record("Missing Jira receipt"); return }
        #expect(TaskLoadStore(context: ModelContext(container)).stored(for: id)?.level == .low)
        #expect(result.retryableIDs.isEmpty)
        #expect(try await run(batch, using: writer) == result)
        #expect(await network.writes().count == 3)
    }
    #endif
}

/// The issue POST succeeds and the subsequent GraphQL lookup fails.
private actor BatchGitHubTransport: GitHubKit.HTTPTransport {
    private(set) var creates = 0

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let output: String
        switch (request.httpMethod, url.path) {
        case ("GET", "/user/repos"):
            output = #"[{"full_name":"team/demo"}]"#
        case ("POST", "/repos/team/demo/issues"):
            creates += 1
            output = #"{"node_id":"I_1"}"#
        case ("POST", "/graphql") where creates == 0:
            output = #"{"data":{"viewer":{"id":"U_1","login":"viewer","projectsV2":{"nodes":[]}},"search":{"nodes":[],"pageInfo":{"hasNextPage":false}}}}"#
        default: throw URLError(.badServerResponse)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badURL)
        }
        return (Data(output.utf8), response)
    }
}
