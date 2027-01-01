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
                                due: DueDate(year: 2027, month: 2, day: 1, hour: 9), estimateMinutes: 10, priority: .p2, load: .low,
                                sourceAccountID: "source-A")
    private let store = InMemoryReminderStore(lists: [
        ListInfo(id: "work", title: "Work", colorHex: nil, kind: .other, sourceID: "source-A")
    ])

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
        let agenda = try #require(items.first)
        let call = try #require(items.last)
        #expect(activity.map(\.taskKey) == [call.id.key])
        let localEntries = TaskActivityStore(context: ModelContext(container)).entries()
        #expect(localEntries.map(\.taskKey) == [agenda.id.key])
        #expect(agenda.notes == "- [ ] Review" && agenda.estimateMinutes == 45)
        #expect(call.container.id == "work" && call.due == reminder.due && call.estimateMinutes == 10 && call.priority == .p2)
        let ratings = TaskLoadStore(context: ModelContext(container)).all()
        #expect(ratings[agenda.id]?.level == .high && ratings[call.id]?.level == .low)
        #expect(ratings.values.allSatisfy { $0.source == .manual })
        await writer.model.reload()
        #expect(Set(writer.model.items.map(\.id)) == Set(items.map(\.id)))
    }

    @MainActor
    private final class CommitLog {
        var snapshots: [[TaskActivityEntry]] = []

        func observe(_ container: ModelContainer) -> NSObjectProtocol {
            NotificationCenter.default.addObserver(forName: TaskBatchAppWriter.didCommit,
                                                   object: container.mainContext, queue: nil) { _ in
                MainActor.assumeIsolated {
                    self.snapshots.append(TaskActivityStore(context: ModelContext(container)).entries())
                }
            }
        }
    }

    @Test func localBatchCommitsActivityOnceWithoutSavingPendingMainContextChanges() async throws {
        let writer = await writer()
        let main = container.mainContext
        main.autosaveEnabled = false
        let activity = TaskActivityStore(context: main)
        writer.model.onActivity = { activity.record($0) }
        let pending = WaitingMark(taskKey: TaskID(source: .local, rawValue: UUID().uuidString).key)
        main.insert(pending)
        let commits = CommitLog()
        let observer = commits.observe(container)
        defer { NotificationCenter.default.removeObserver(observer) }

        let other = Step(id: UUID(), target: .local, title: "Minutes")
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, other])
        let first = try await run(batch, using: writer)
        #expect(try await run(batch, using: writer) == first)

        let reader = ModelContext(container)
        #expect(main.hasChanges)
        let pendingMarks = try main.fetch(FetchDescriptor<WaitingMark>())
        #expect(pendingMarks.first === pending)
        #expect(try reader.fetchCount(FetchDescriptor<WaitingMark>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<LocalTask>()) == 2)
        let entries = try reader.fetch(FetchDescriptor<TaskActivityRecord>()).map(\.entry)
        #expect(entries.count == 2)
        #expect(commits.snapshots.count == 1)
        let snapshot = try #require(commits.snapshots.first)
        #expect(snapshot.count == 2 && Set(snapshot) == Set(entries))
        for step in batch.steps {
            let reservation = try #require(first.reservations[step.id])
            let item = try #require(writer.model.items.first { $0.id == reservation.taskID })
            #expect(entries.contains(TaskActivityRules.created(item, at: reservation.date)))
        }
    }

    @Test func stagingFailureRollsBackTasksLoadsAndActivityAndNeverWritesToReminders() async throws {
        let commits = CommitLog()
        let observer = commits.observe(container)
        defer { NotificationCenter.default.removeObserver(observer) }
        var writer = await writer()
        let other = Step(id: UUID(), target: .local, title: "Minutes", load: .medium)
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [reminder, local, other])
        var stagedCount = 0
        writer.stageLocal = { context, ids in
            #expect(ids.count == 2 && context.hasChanges)
            let staged = try context.fetch(FetchDescriptor<TaskActivityRecord>())
            stagedCount = staged.count
            #expect(Set(staged.map(\.taskKey)) == Set(ids.values.map(\.key)))
            throw TestTaskBatchJournal.Failure.storage
        }
        let failed = try await run(batch, using: writer)
        #expect(stagedCount == 2)
        #expect(failed.retryableIDs == [local.id, other.id] && failed.pendingIDs == [reminder.id])
        #expect(writer.model.items.isEmpty && store.createCount == 0)
        let reader = ModelContext(container)
        #expect(try reader.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<TaskLoadRecord>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<TaskActivityRecord>()) == 0)
        #expect(commits.snapshots.isEmpty)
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

    @Test func playbookRechecksTheSameListUnderAnotherSourceBeforeDispatchAndRetry() async throws {
        let writer = await writer()
        let list = try #require(store.lists().first)
        let replacement = ListInfo(id: list.id, title: list.title, colorHex: nil, kind: .other, sourceID: "source-B")
        let destination = PlaybookDestination(target: .reminders(listID: list.id), name: list.title, sourceAccountID: list.sourceID)
        let row = PlaybookStep(title: "Call", source: .reminders)
        let review = try PlaybookReview(template: PlaybookTemplate(title: "Release", steps: [row]),
                                        target: PlanDay(year: 2027, month: 2, day: 1), calendar: writer.model.calendar,
                                        excluded: [], destinations: [row.id: destination], previous: [])
        store.listInfos = [replacement]
        await #expect(throws: TaskBatchError.unavailable(row.id)) { try await run(review.batch, using: writer) }
        #expect(journal.saves == 0 && store.createCount == 0)

        store.listInfos = [list]
        let result = try await run(review.batch, using: writer) { progress in
            if progress.active == [row.id] { store.listInfos = [replacement] }
        }
        #expect(result.outcomes[row.id] == .notCreated(.unavailable))
        let saved = try #require(try journal.load(review.id))
        #expect(saved.batch.steps.first?.sourceAccountID == "source-A")
        await #expect(throws: TaskBatchError.unavailable(row.id)) {
            try await run(saved.batch, using: writer, request: .resume([row.id]))
        }
        var legacy = try #require(saved.batch.steps.first)
        legacy.sourceAccountID = nil
        #expect(await writer.createExternal(legacy) == .notCreated(.unavailable))
        #expect(store.createCount == 0 && writer.model.items.isEmpty)
    }

    @Test func confirmedUndoAfterRestartDeletesOnlyUnchangedLocalRowsAndRatings() async throws {
        let writer = await writer()
        let activity = TaskActivityStore(context: container.mainContext)
        writer.model.onActivity = { activity.record($0) }
        let second = Step(id: UUID(), target: .local, title: "Second", load: .low)
        let changed = Step(id: UUID(), target: .local, title: "Changed", load: .medium)
        let planned = Step(id: UUID(), target: .local, title: "Planned")
        let edited = Step(id: UUID(), target: .local, title: "Edited")
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, reminder, second, changed, planned, edited])
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        var encodedKey: String?
        func reopen() -> DeviceTaskBatchJournal {
            DeviceTaskBatchJournal(directory: folder, readKey: { encodedKey }, storeKey: { encodedKey = $0 })
        }
        let first = try await writer.model.confirmedBatches.run(batch, journal: reopen(), writer: writer,
                                                               calendar: writer.model.calendar)
        let changedID = try #require(first.reservations[changed.id]?.taskID)
        let plannedID = try #require(first.reservations[planned.id]?.taskID)
        let editedID = try #require(first.reservations[edited.id]?.taskID)
        let context = container.mainContext
        TaskLoadStore(context: context).setManual(.high, for: changedID)
        context.insert(WaitingMark(taskKey: plannedID.key))
        try context.save()
        var edit = TaskEdit()
        edit.title = .set("Keep this edit")
        _ = try await writer.model.applyReturning(edit, to: editedID)

        let restarted = await self.writer()
        let storage = LocalTaskBatchStorage(model: restarted.model, container: container, calendarStore: FakeCalendarStore())
        var deleted = Set<TaskID>()
        restarted.model.onDeleted = { deleted.insert($0) }
        let service = restarted.model.confirmedBatches
        let journal = reopen()
        #expect(try service.restore(batch.id, journal: journal, local: storage) == first)
        let preview = try service.previewUndo(batch.id, journal: journal, local: storage)
        #expect(preview.steps == [second, local])
        #expect(restarted.model.items.count == 6 && deleted.isEmpty)
        let result = try service.undoConfirmed(preview, journal: journal, local: storage)
        #expect(result.outcomes[second.id] == .undone && result.outcomes[local.id] == .undone)
        #expect(try reopen().load(batch.id) == result)
        #expect(deleted == Set([local.id, second.id].compactMap { first.reservations[$0]?.taskID }))
        #expect(result.outcomes[reminder.id] == first.outcomes[reminder.id] && store.records.count == 1)
        let reader = ModelContext(container)
        let retained = try await LocalTaskProvider(context: reader).openTasks()
        #expect(Set(retained.map(\.id)) == [changedID, plannedID, editedID])
        #expect(restarted.model.items.count == 4)
        let ratings = TaskLoadStore(context: reader).all()
        #expect(ratings.count == 2 && ratings[changedID]?.level == .high)
        #expect(TaskActivityStore(context: reader).entries().allSatisfy { !deleted.map(\.key).contains($0.taskKey) })
        #expect(throws: TaskBatchError.staleUndo) { try service.undoConfirmed(preview, journal: journal, local: storage) }
    }

    @Test func changedRatingAfterPreviewAbortsEntireConfirmedUndo() async throws {
        let writer = await writer()
        let other = Step(id: UUID(), target: .local, title: "Other", load: .medium)
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, other])
        let original = try await run(batch, using: writer)
        let storage = LocalTaskBatchStorage(model: writer.model, container: container, calendarStore: FakeCalendarStore())
        let service = writer.model.confirmedBatches
        let preview = try service.previewUndo(batch.id, journal: journal, local: storage)
        #expect(preview.steps.count == 2)
        let id = try #require(original.reservations[other.id]?.taskID)
        TaskLoadStore(context: container.mainContext).setManual(.medium, for: id, at: .distantFuture)
        #expect(throws: TaskBatchError.staleUndo) { try service.undoConfirmed(preview, journal: journal, local: storage) }
        #expect(try journal.load(batch.id) == original)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LocalTask>()) == 2)
        #expect(TaskLoadStore(context: ModelContext(container)).all().count == 2)
        #expect(writer.model.items.count == 2)
    }

    enum Reference: CaseIterable, Sendable { case lockedDecision, studyGoal }

    @Test(arguments: Reference.allCases)
    func newReferenceInvalidatesUndoAndOnlyUnlinkedTasksRemainEligible(_ reference: Reference) async throws {
        let writer = await writer()
        let other = Step(id: UUID(), target: .local, title: "Other", load: .medium)
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [other, local])
        let original = try await run(batch, using: writer)
        let storage = LocalTaskBatchStorage(model: writer.model, container: container, calendarStore: FakeCalendarStore())
        let service = writer.model.confirmedBatches
        let preview = try service.previewUndo(batch.id, journal: journal, local: storage)
        #expect(preview.steps == [local, other])
        let reservation = try #require(original.reservations[local.id])
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let day = PlanDay(year: 2028, month: 5, day: 1)
        let lock = DecisionLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        switch reference {
        case .lockedDecision:
            settings.decisionsModuleEnabled = true
            let decisions = DecisionStore(container: container, lock: lock)
            let card = DecisionCard(id: UUID(), createdAt: testNow(), question: "Private question", options: ["A", "B"],
                                    choice: 0, assumptions: "Private assumption", confidence: 60, prediction: "Private forecast",
                                    reviewDay: day, links: DecisionLinks(localTaskID: reservation.id))
            try decisions.create(card)
            settings.decisionLockEnabled = true
            lock.lockNow()
            #expect(throws: DecisionStoreError.unavailable) { try decisions.cards() }
        case .studyGoal:
            settings.studyGoalsModuleEnabled = true
            let goals = StudyGoalStore(context: context, settings: settings)
            let unit = StudyUnit(title: "Private unit", initialMinutes: 45, reviewMinutes: 5)
            try goals.save(StudyGoal(title: "Private exam", exam: .manual(day), units: [unit]), replacing: nil)
            let goal = try #require(try goals.load().first)
            try goals.link(.task(reservation.taskID), to: unit.id, in: goal, taskAvailable: { $0 == reservation.taskID })
            settings.studyGoalsModuleEnabled = false
        }
        try context.save()
        #expect(throws: TaskBatchError.staleUndo) { try service.undoConfirmed(preview, journal: journal, local: storage) }
        #expect(try journal.load(batch.id) == original)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LocalTask>()) == 2)
        let refreshed = try service.previewUndo(batch.id, journal: journal, local: storage)
        #expect(refreshed.steps == [other])
        let result = try service.undoConfirmed(refreshed, journal: journal, local: storage)
        #expect(result.outcomes[local.id] == original.outcomes[local.id] && result.outcomes[other.id] == .undone)
        let reader = ModelContext(container)
        #expect(try reader.fetch(FetchDescriptor<LocalTask>()).map(\.id) == [reservation.id])
        #expect(TaskLoadStore(context: reader).stored(for: reservation.taskID)?.level == .high)
        #expect(!lock.canRead)
        let encoded = try #require(journal.data)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("Private"))
    }

    @Test(arguments: Reference.allCases)
    func unreadableReferenceBlocksUndoWithoutExposingPayloadErrors(_ reference: Reference) async throws {
        let writer = await writer()
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local])
        let original = try await run(batch, using: writer)
        let service = writer.model.confirmedBatches
        let storage = LocalTaskBatchStorage(model: writer.model, container: container, calendarStore: FakeCalendarStore())
        let preview = try service.previewUndo(batch.id, journal: journal, local: storage)
        let context = container.mainContext
        switch reference {
        case .lockedDecision:
            let card = DecisionCard(id: UUID(), createdAt: testNow(), question: "Private question", options: ["A", "B"],
                                    choice: 0, assumptions: "Dry", confidence: 60, prediction: "No rain",
                                    reviewDay: PlanDay(year: 2028, month: 5, day: 1), links: DecisionLinks())
            let row = try DecisionRecord(card: card)
            row.formatVersion = 2
            context.insert(row)
        case .studyGoal:
            context.insert(StudyGoalRecord(id: UUID(), payload: Data("Private".utf8)))
        }
        try context.save()
        #expect(throws: TaskBatchError.staleUndo) { try service.undoConfirmed(preview, journal: journal, local: storage) }
        #expect(throws: TaskBatchError.staleUndo) { try service.previewUndo(batch.id, journal: journal, local: storage) }
        #expect(try journal.load(batch.id) == original)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LocalTask>()) == 1)
    }

    private func githubProvider(_ transport: BatchGitHubTransport) throws -> GitHubTaskProvider {
        let credentials = MemoryCredentials()
        try credentials.save(GitHubCredentials(accessToken: "fixture", refreshToken: "refresh", accessExpiresAt: nil, refreshExpiresAt: nil))
        let tokens = TokenManager(store: credentials, client: DeviceFlowClient(clientID: "fixture", transport: transport))
        return GitHubTaskProvider(api: GitHubAPI(transport: transport, tokens: tokens), tokens: tokens,
                                  cache: SwiftDataGitHubCache(context: container.mainContext),
                                  catalogStore: SwiftDataGitHubCatalogStore(context: container.mainContext),
                                  selectedProjectIDs: { nil })
    }

    @Test func playbookRejectsSameGitHubLoginWithDifferentViewerBeforeAnyRequest() async throws {
        let transport = BatchGitHubTransport()
        let github = try githubProvider(transport)
        let writer = await writer(remote: github)
        let login = try #require(github.login)
        let target = ConfirmedTaskBatch.Target.github(login: login, repository: "team/demo", projectIDs: ["board"])
        let destination = PlaybookDestination(target: target, name: "Team", sourceAccountID: github.viewerID)
        let row = PlaybookStep(title: "Publish", source: .github)
        let review = try PlaybookReview(template: PlaybookTemplate(title: "Release", steps: [row]),
                                        target: PlanDay(year: 2027, month: 2, day: 1), calendar: writer.model.calendar,
                                        excluded: [], destinations: [row.id: destination], previous: [])
        await transport.changeViewer()
        await writer.model.reload(only: [.github])
        #expect(github.login == login && github.viewerID == "U_2")
        let requests = await transport.requests
        await #expect(throws: TaskBatchError.unavailable(row.id)) { try await run(review.batch, using: writer) }
        var step = try #require(review.batch.steps.first)
        #expect(step.sourceAccountID == "U_1")
        #expect(await writer.createExternal(step) == .notCreated(.unavailable))
        step.sourceAccountID = nil
        #expect(await writer.createExternal(step) == .notCreated(.unavailable))
        #expect(await transport.requests == requests)
        #expect(journal.saves == 0)
    }

    @Test func githubCreationChecksLiveViewerEvenWithoutAProjectOrReload() async throws {
        let transport = BatchGitHubTransport()
        let github = try githubProvider(transport)
        let writer = await writer(remote: github)
        let step = Step(id: UUID(), target: .github(login: "viewer", repository: "team/demo", projectIDs: []),
                        title: "Issue", sourceAccountID: "U_1")
        try await writer.validate(step)
        await transport.changeViewer()
        #expect(github.viewerID == "U_1")
        #expect(await writer.createExternal(step) == .notCreated(.unavailable))
        #expect(await transport.creates == 0)
    }

    @Test func githubViewerChangedDuringUnauthorizedPostCannotReceiveTheRetry() async throws {
        let transport = BatchGitHubTransport()
        let github = try githubProvider(transport)
        let writer = await writer(remote: github)
        let step = Step(id: UUID(), target: .github(login: "viewer", repository: "team/demo", projectIDs: []),
                        title: "Issue", sourceAccountID: "U_1")
        try await writer.validate(step)
        await transport.rejectNextIssuePost { await transport.changeViewer() }
        _ = await writer.createExternal(step)
        #expect(github.viewerID == "U_1")
        #expect(await transport.refreshes == 1)
        #expect(await transport.creates == 1)
    }

    @Test(arguments: [false, true])
    func githubProjectRevokedWhilePostIsInFlightStopsRetryAfterRefresh(staleGrantOnRetry: Bool) async throws {
        let transport = BatchGitHubTransport()
        await transport.setProjectWritable(true)
        let github = try githubProvider(transport)
        let writer = await writer(remote: github)
        let step = Step(id: UUID(), target: .github(login: "viewer", repository: "team/demo", projectIDs: ["board"]),
                        title: "Issue", sourceAccountID: "U_1")
        try await writer.validate(step)
        await transport.rejectNextIssuePost {
            await transport.setProjectWritable(false)
            _ = try await github.openTasks()
            // Even a conflicting grant from the retry lookup cannot override the live list revocation.
            if staleGrantOnRetry { await transport.setProjectWritable(true) }
        }
        _ = await writer.createExternal(step)
        #expect(github.viewerID == "U_1")
        #expect(github.projects.first?.canWrite == false)
        #expect(await transport.refreshes == 1)
        #expect(await transport.creates == 1)
    }

    @Test func githubOnlyRetriesTheLookupTimeoutAfterExplicitApproval() async throws {
        let transport = BatchGitHubTransport()
        let writer = await writer(remote: try githubProvider(transport))
        let step = Step(id: UUID(), target: .github(login: "viewer", repository: "team/demo", projectIDs: []), title: "Issue", sourceAccountID: "U_1")
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [step])
        try await writer.validate(step) // Warm the catalog. Creation still reads current projects.
        await transport.onNextLookup { throw URLError(.timedOut) }
        let first = try await run(batch, using: writer)
        #expect(first.outcomes[step.id] == .notCreated(.unavailable))
        #expect(first.retryableIDs == [step.id])
        #expect(try await run(batch, using: writer) == first)
        #expect(await transport.creates == 0)

        await transport.timeOutIssuePost()
        let second = try await run(batch, using: writer, request: .resume([step.id]))
        #expect(second.outcomes[step.id] == .unconfirmed)
        #expect(second.retryableIDs.isEmpty)
        await #expect(throws: TaskBatchError.unsafeRetry) {
            try await run(batch, using: writer, request: .resume([step.id]))
        }
        #expect(await transport.creates == 1)
    }

    @Test func githubRemoteDisabledDuringProjectLookupPreventsIssuePost() async throws {
        let transport = BatchGitHubTransport()
        let initial = await writer(remote: try githubProvider(transport))
        var enabled = true
        let writer = TaskBatchAppWriter(model: initial.model, container: container, remoteAllowed: { _ in enabled },
                                        reminderAllowed: { _ in false })
        let step = Step(id: UUID(), target: .github(login: "viewer", repository: "team/demo", projectIDs: []), title: "Issue", sourceAccountID: "U_1")
        try await writer.validate(step)
        await transport.onNextLookup { enabled = false }
        #expect(await writer.createExternal(step) == .notCreated(.unavailable))
        #expect(!enabled)
        #expect(await transport.creates == 0)
    }

    @Test func githubFailedReadbackIsNeverResent() async throws {
        let transport = BatchGitHubTransport()
        let github = try githubProvider(transport)
        let writer = await writer(remote: github)
        let other = Step(id: UUID(), target: .github(login: "other", repository: "team/demo", projectIDs: []),
                         title: "Issue", sourceAccountID: "U_1")
        await #expect(throws: TaskBatchError.unavailable(other.id)) {
            try await run(ConfirmedTaskBatch(id: UUID(), steps: [local, other]), using: writer)
        }
        #expect(writer.model.items.isEmpty && journal.saves == 0)
        let step = Step(id: UUID(), target: .github(login: "viewer", repository: "team/demo", projectIDs: []),
                         title: "Issue", sourceAccountID: "U_1")
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [step])
        let result = try await run(batch, using: writer)
        #expect(result.outcomes[step.id] == .unconfirmed)
        await #expect(throws: TaskBatchError.unsafeRetry) {
            try await run(batch, using: writer, request: .resume([step.id]))
        }
        #expect(await transport.creates == 1)
    }

    #if DEBUG && targetEnvironment(simulator)
    @Test func jiraSuspendedDuringCreateFieldsNeverSendsTheIssue() async throws {
        let network = JiraFixture()
        let source = DemoJira.provider(transport: network)
        let writer = await writer(remote: source)
        let project = try #require(source.catalog.projects.first)
        let target = ConfirmedTaskBatch.Target.jira(accountID: source.account.accountID, projectID: project.id, issueTypeID: "1")
        let step = Step(id: UUID(), target: target, title: "Suspended")
        try await writer.validate(step)
        await network.pause("/issuetypes/1")
        let pending = Task { await writer.createExternal(step) }
        try await network.waitForPause()
        await writer.model.unregister(.jira)
        await network.resume()
        #expect(source.api.session.active)
        #expect(await pending.value == .notCreated(.unavailable))
        #expect(await network.writes().isEmpty)
    }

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

/// By default the issue POST succeeds and the subsequent GraphQL lookup fails.
private actor BatchGitHubTransport: GitHubKit.HTTPTransport {
    private(set) var creates = 0
    private(set) var refreshes = 0
    private(set) var requests = 0
    private var createdIssue = false
    private var viewerID = "U_1"
    private var projectWritable: Bool?
    private var beforeUnauthorized: (@MainActor @Sendable () async throws -> Void)?

    func changeViewer() { viewerID = "U_2" }
    func setProjectWritable(_ writable: Bool) { projectWritable = writable }
    func rejectNextIssuePost(after action: @escaping @MainActor @Sendable () async throws -> Void) {
        beforeUnauthorized = action
    }

    private var lookup: (@MainActor @Sendable () throws -> Void)?
    private var postTimeout = false

    func onNextLookup(_ action: @escaping @MainActor @Sendable () throws -> Void) { lookup = action }
    func timeOutIssuePost() { postTimeout = true }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests += 1
        guard let url = request.url else { throw URLError(.badURL) }
        let output: String
        var status = 200
        switch (request.httpMethod, url.path) {
        case ("GET", "/user/repos"):
            output = #"[{"full_name":"team/demo"}]"#
        case ("POST", "/login/oauth/access_token"):
            refreshes += 1
            output = #"{"access_token":"rotated","expires_in":28800,"refresh_token":"next"}"#
        case ("POST", "/repos/team/demo/issues"):
            creates += 1
            if postTimeout { throw URLError(.timedOut) }
            if let action = beforeUnauthorized {
                beforeUnauthorized = nil
                try await action()
                status = 401
                output = "{}"
            } else {
                createdIssue = true
                output = #"{"node_id":"I_1"}"#
            }
        case ("POST", "/graphql") where !createdIssue:
            let action = lookup
            lookup = nil
            try await action?()
            let project = projectWritable.map {
                #"{"id":"board","number":1,"title":"Team","closed":false,"viewerCanUpdate":\#($0),"fields":{"nodes":[]}}"#
            } ?? ""
            output = #"{"data":{"viewer":{"id":"\#(viewerID)","login":"viewer","projectsV2":{"nodes":[\#(project)]}},"search":{"nodes":[],"pageInfo":{"hasNextPage":false}},"nodes":[]}}"#
        default: throw URLError(.badServerResponse)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badURL)
        }
        return (Data(output.utf8), response)
    }
}
