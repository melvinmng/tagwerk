#if DEBUG && targetEnvironment(simulator)
import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct JiraProviderTests {
    private let network = JiraFixture()
    private var site: JiraSite { DemoJira.site }

    @Test func selectionCommitPersistsChangesAndReloadsOnlyOnce() {
        let fixture = DemoJira.provider(transport: network)
        var saved: [Set<String>?] = []
        var reloads = 0
        let source = JiraTaskProvider(api: fixture.api, cache: fixture.cache, persistSelection: { saved.append($0) })
        let selection: Set<String> = ["\(site.id):project:10", "\(site.id):board:10", "\(site.id):filter:10"]

        JiraSelectionCommit.apply(nil, to: source) { reloads += 1 }
        #expect(saved.isEmpty && reloads == 0)
        JiraSelectionCommit.apply(selection, to: source) { reloads += 1 }
        JiraSelectionCommit.apply(selection, to: source) { reloads += 1 }
        #expect(source.selection == selection && saved.count == 1 && saved[0] == selection && reloads == 1)
        JiraSelectionCommit.apply([], to: source) { reloads += 1 }
        JiraSelectionCommit.apply(nil, to: source) { reloads += 1 }
        JiraSelectionCommit.apply(nil, to: source) { reloads += 1 }
        #expect(source.selection == nil && saved.count == 3 && saved[1] == [] && saved[2] == nil && reloads == 3)
    }

    @Test func automaticDiscoveryUsesFreshAssignmentsBetweenDirectoryRefreshes() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let foreign = DemoJira.Service.project.replacing("id", with: .string("91")).replacing("key", with: .string("TEAM"))
        let issue = DemoJira.Service.issue(id: "91")
        let updated = issue.replacing("fields", with: issue["fields"].replacing("project", with: foreign))
        let unassigned = DemoJira.Service.issue(id: "92", changes: ["assignee": .null])
        try await network.respond("/search/jql", .issueList([updated, unassigned]), method: "POST")
        let tasks = try await source.openTasks()
        #expect(tasks.map(\.container.id) == ["\(site.id):project:91"])
        #expect(source.projectReferences.map(\.id) == ["\(site.id):project:91"])
        let calls = await network.recorded()
        #expect(calls.filter { $0.path.hasSuffix("/project/search") }.count == 1)
        #expect(calls.filter { $0.path.hasSuffix("/board") }.count == 1)
        #expect(calls.filter { $0.path.hasSuffix("/filter/search") }.count == 1)
        #expect(calls.compactMap { $0.body["jql"].text } == Array(repeating: "(\(JiraAPI.mine))", count: 2))
        source.invalidateDirectory()
        _ = try await source.openTasks()
        #expect(!source.catalog.projects.contains { $0.number == "91" })
        #expect(source.projectReferences.map(\.id) == ["\(site.id):project:10"])
    }

    @Test func anEmptyManualSelectionWinsAgainstAnInFlightAutomaticSearch() async throws {
        let source = DemoJira.provider(transport: network)
        await network.pause("/search/jql")
        let loading = Task { try await source.openTasks() }
        try await network.waitForPause()
        source.choose([])
        await network.resume()
        let late = try await loading.value
        let current = try await source.openTasks()
        #expect(late.isEmpty && current.isEmpty && source.cachedTasks.isEmpty)
        #expect(source.cache.load()?.selection == [])
        let calls = await network.recorded()
        #expect(calls.filter { $0.path.hasSuffix("/search/jql") }.count == 1)
    }

    @Test func manualProjectRejectsAnIssueMovedToAnotherProject() async throws {
        let source = DemoJira.provider(transport: network, selection: ["\(site.id):project:10"])
        let moved = DemoJira.Service.issue()
        let project = DemoJira.Service.project.replacing("id", with: .string("91"))
        let fields = moved["fields"].replacing("project", with: project)
        try await network.respond("/search/jql", .issueList([moved.replacing("fields", with: fields)]), method: "POST")
        let tasks = try await source.openTasks()
        #expect(tasks.isEmpty && source.cachedTasks.isEmpty)
        #expect(source.selection == ["\(site.id):project:10"])
    }

    @Test func cloudScopedKeysKeepGitHubProjectAndTaskIdentitiesIntact() async throws {
        let source = DemoJira.provider(transport: network)
        let items = try await source.openTasks()
        let item = try #require(items.first)
        #expect(item.id.key == "jira:\(site.id):42")
        #expect(item.jiraKey == "APP-42")
        #expect(item.url?.absoluteString == "https://team.example.invalid/browse/APP-42")
        #expect(item.priority == .p3)
        #expect(item.estimateMinutes == 30)
        #expect(item.canToggleCompletion)
        #expect(item.statuses.first?.current == "Offen")
        let sameID = TaskID(source: .github, rawValue: item.id.rawValue)
        #expect(sameID != item.id)
        #expect(TaskID(key: "github:abc:123")?.rawValue == "abc:123")
        #expect(TaskID(key: item.id.key) == item.id)
        #expect(throws: JiraFailure.invalidInput) { try source.issueID(sameID) }
        #expect(throws: JiraFailure.invalidInput) { try source.issueID(TaskID(source: .jira, rawValue: "another-cloud:42")) }
        #expect(throws: JiraFailure.invalidInput) { try source.issueID(TaskID(source: .jira, rawValue: "\(site.id):42/other")) }
        #expect(Set(source.catalog.scopes.map(\.id)).count == 3)
        #expect(Set(source.catalog.scopes.map(\.number)) == ["10"])
        #expect(source.projectReferences.map(\.key) == ["jira:\(site.id):project:10"])
        #expect(ProjectProgressReference.keys(of: item) == source.projectReferences.map(\.key))
        #expect(BlockPlanner.blockTitle(for: item) == "APP-42 Beispielvorgang")
        #expect(SearchQuery("app-42")?.match(SearchDocument(task: item)) != nil)
        #expect(SearchQuery("#42")?.match(SearchDocument(task: item)) == nil)
    }

    @Test func multiSelectionUsesBoardEndpointAndDeduplicatesOverlappingViews() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let selection = Set(source.catalog.scopes.map(\.id))
        source.choose(selection)
        let items = try await source.openTasks()
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(Set(ProjectProgressReference.keys(of: item)) == Set(selection.map { "jira:" + $0 }))
        let calls = await network.recorded()
        let board = try #require(calls.first { $0.path.hasSuffix("/software/1.0/board/10/issue") })
        #expect(board.query.contains { $0.name == "jql" && $0.value?.contains("currentUser()") == true })
        let queries = calls.compactMap { $0.body["jql"].text }
        #expect(queries.contains { $0.contains("project = 10") && $0.contains("statusCategory != Done") })
        #expect(queries.contains { $0.contains("filter = 10") && $0.contains("currentUser()") })
        let before = calls.count
        source.choose([])
        let none = try await source.openTasks()
        #expect(none.isEmpty)
        #expect(source.cachedTasks.isEmpty)
        let extra = await network.recorded().dropFirst(before)
        #expect(!extra.contains { $0.path.hasSuffix("/search/jql") || $0.path.hasSuffix("/issue") })
    }

    @Test func boardEstimatesAreIndependentOfTimeAndUseTheConfiguredField() async throws {
        let source = DemoJira.provider(transport: network, selection: ["\(site.id):board:10"])
        let items = try await source.openTasks()
        let original = try #require(items.first)
        let metric = try #require(original.boardEstimates.first)
        #expect(metric.id == "customfield_12001" && metric.name == "Story Points")
        #expect(metric.value == 3.5 && metric.isWritable)
        #expect(original.estimateMinutes == 30)
        let board = try #require(source.projectReferences.first)
        let page = try await source.projectFacts(board, loaded: [original.id], now: testNow())
        let field = try #require(page.facts.first?.values.first { $0.fieldID == metric.id })
        #expect(field.content == .number(3.5))

        var edited = original
        edited.boardEstimates[0].value = 8.5
        let edit = TaskEdit.diff(from: original, to: edited)
        #expect(!edit.isEmpty && edit.estimateMinutes.isUnchanged)
        let updated = try await source.apply(edit, to: original.id, expectedVersion: original.version)
        #expect(updated.boardEstimates.first?.value == 8.5 && updated.estimateMinutes == 30)
        let writes = await network.writes()
        #expect(writes.first?.body["fields"] == .object([metric.id: .decimal(8.5)]))
        var another = original
        another.boardEstimates[0].value = 2
        let conflict = ConflictChange.changes(original: original, draft: edited, current: another)
        #expect(conflict.first?.field == metric.name && conflict.first?.mine != nil)

        let project = try #require(source.catalog.projects.first)
        let form = JiraCreationModel()
        await form.select(project, in: source)
        #expect(form.boardEstimates.first?.id == metric.id)
        var new = TaskDraft(title: "Bericht")
        form.boardEstimates = [metric]
        form.configure(&new)
        let created = try await source.create(new)
        #expect(created.boardEstimates.first?.value == 3.5)
        let requests = await network.writes()
        #expect(requests.last?.body["fields"][metric.id] == .decimal(3.5))
        #expect(requests.last?.body["fields"].fields?["timetracking"] == nil)
    }

    @Test func changedBoardEstimateConfigurationRejectsTheOldFieldBeforeWriting() async throws {
        let source = DemoJira.provider(transport: network, selection: ["\(site.id):board:10"])
        let items = try await source.openTasks()
        let original = try #require(items.first)
        var metric = try #require(original.boardEstimates.first)
        metric.value = 13
        var edit = TaskEdit()
        edit.boardEstimates = [metric]
        try await network.respond("/configuration", .object(["estimation": .object(["type": .string("issueCount")])]))
        do {
            _ = try await source.apply(edit, to: original.id, expectedVersion: original.version)
            Issue.record("An obsolete board field was accepted")
        } catch TaskWriteError.conflict { }
        let writes = await network.writes()
        #expect(writes.isEmpty)
        let record = try #require(source.record(for: original.id))
        edit.boardEstimates = [.init(id: "summary", name: "Story Points", value: 3, isWritable: true)]
        #expect(throws: JiraFailure.readOnly) {
            try JiraWrite.edit(edit, current: record, site: site, priorities: source.catalog.priorities)
        }
    }

    @Test func missingOrRevokedScopeNeverExpandsToAllIssues() async throws {
        let source = DemoJira.provider(transport: network, selection: ["\(site.id):project:999"])
        let tasks = try await source.openTasks()
        #expect(tasks.isEmpty)
        #expect(source.scopeWarning != nil)
        let calls = await network.recorded()
        #expect(!calls.contains { $0.path.hasSuffix("/search/jql") })
        try await network.respond("/board", status: 403)
        source.choose(nil)
        let unfiltered = try await source.openTasks()
        #expect(unfiltered.count == 1)
        #expect(source.catalog.unavailable == [.board])
        #expect(source.catalog.projects.count == 1)
    }

    @Test func issueAccessRevokedWhileBoardRemainsInTheDirectoryPurgesItsContents() async throws {
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: temp) }
        let cache = JiraCache(account: DemoJira.account, directory: temp)
        let source = DemoJira.provider(transport: network, cache: cache, selection: ["\(site.id):board:10"])
        let tasks = try await source.openTasks()
        let board = try #require(source.projectReferences.first)
        let load = try await source.projectFacts(board, loaded: Set(tasks.map(\.id)), now: testNow())
        cache.storeBoard(load, key: board.key)
        try await network.respond("/board/10/issue", status: 403)
        let refreshed = try await source.openTasks()
        #expect(refreshed.isEmpty)
        #expect(source.scopeWarning != nil && source.projectReferences.isEmpty)
        #expect(cache.board(board.key) == nil && cache.load()?.records.isEmpty == true)
        #expect(source.catalog.projects.count == 1)
        let restored = try await source.openTasks()
        #expect(restored.count == 1 && source.scopeWarning == nil)
    }

    @Test func permissionLossEvictsTheBoardAndItsIssuesEvenWhenCached() async throws {
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: temp) }
        let cache = JiraCache(account: DemoJira.account, directory: temp)
        let source = DemoJira.provider(transport: network, cache: cache, selection: ["\(site.id):board:10"])
        let before = try await source.openTasks()
        let board = try #require(source.projectReferences.first)
        let load = try await source.projectFacts(board, loaded: Set(before.map(\.id)), now: testNow())
        cache.storeBoard(load, key: board.key)
        #expect(!before.isEmpty && cache.board(board.key) != nil)
        await network.disconnect()
        let offline = try await source.openTasks()
        #expect(offline == before && source.offlineSince != nil)
        #expect(cache.board(board.key) != nil)

        await network.disconnect(false)
        try await network.respond("/board", status: 403)
        let refreshed = try await source.openTasks()
        #expect(refreshed.isEmpty && source.scopeWarning != nil && source.offlineSince == nil)
        #expect(source.projectReferences.isEmpty && cache.board(board.key) == nil)
        #expect(cache.load()?.records.isEmpty == true)
        #expect(source.selection == ["\(site.id):board:10"])
        #expect(!source.catalog.projects.isEmpty)
    }

    @Test func resolutionDatesCountEachIssueOnceAcrossViewsAndRespectBothTimeBoundaries() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        source.choose(Set(source.catalog.scopes.map(\.id)))
        let start = try #require(JiraRecord.instant("2026-03-28T23:00:00Z"))
        let end = try #require(JiraRecord.instant("2026-03-29T22:00:00Z"))
        func resolution(_ id: String, _ date: String) -> JiraJSON {
            .object(["id": .string(id), "fields": .object(["resolutiondate": .string(date)])])
        }
        let first = resolution("42", "2026-03-29T00:00:00.000+0100")
        let last = resolution("43", "2026-03-29T23:59:59.000+0200")
        let page = JiraJSON.issueList([first, last, resolution("44", "2026-03-28T22:59:59Z"),
                                       resolution("45", "2026-03-29T22:00:00Z"), resolution("46", "unknown")])
        try await network.respond("/search/jql", page, method: "POST")
        try await network.respond("/search/jql", page, method: "POST")
        try await network.respond("/software/1.0/board/10/issue", page)
        let dates = try await source.closedIssueDates(in: DateInterval(start: start, end: end))
        #expect(dates == [start, end.addingTimeInterval(-1)])
        let requests = await network.recorded().suffix(3)
        #expect(requests.count == 3)
        for request in requests {
            let jql = request.body["jql"].text ?? request.query.first { $0.name == "jql" }?.value ?? ""
            #expect(jql.contains("assignee = currentUser() AND statusCategory = Done"))
            #expect(jql.contains("resolved >= \"") && jql.contains("resolved < \""))
            #expect(!request.isWrite)
        }
    }

    @Test func localActivityRecordsOneTransitionForAllJiraMembershipsAndRejectsCrossProviderPairs() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        source.choose(Set(source.catalog.scopes.map(\.id)))
        let items = try await source.openTasks()
        let before = try #require(items.first)
        var closed = try JiraRecord(DemoJira.Service.issue(done: true, changes: ["duedate": .string("2027-01-02")]), site: site)
        closed.memberships = source.catalog.scopes
        let after = source.item(closed)
        let entries = TaskActivityRules.entries(before: before, after: after, at: testNow())
        #expect(entries.map(\.kind) == [.completed, .statusChanged, .rescheduled])
        let expected = Set(source.catalog.scopes.map { "jira:" + $0.id })
        #expect(entries.allSatisfy { $0.taskKey == before.id.key && Set($0.projectKeys) == expected })
        let github = makeTask(before.id.rawValue, source: .github)
        #expect(TaskActivityRules.entries(before: github, after: after, at: testNow()).isEmpty)
        let reopened = TaskActivityRules.entries(before: after, after: before, at: testNow())
        #expect(reopened.map(\.kind) == [.reopened, .statusChanged, .rescheduled])
    }

    @Test func workflowPermissionLossDoesNotDisableAnUnrelatedField() async throws {
        let source = DemoJira.provider(transport: network)
        let items = try await source.openTasks()
        let task = try #require(items.first)
        try await network.respond("/transitions", status: 403)
        let read = try await source.fresh(task.id)
        #expect(!source.item(read).canToggleCompletion)
        #expect(source.item(read).editableFields.contains(.title))
        try await network.respond("/mypermissions", status: 403)
        let restricted = try await source.fresh(task.id)
        #expect(source.item(restricted).editableFields.isEmpty)
        let actions = await network.writes()
        #expect(actions.isEmpty)
    }

    @Test func parentDeadlineAndBlockingLinksAreResolvedWithoutMutatingTheParent() async throws {
        let source = DemoJira.provider(transport: network)
        let blockedBy: JiraJSON = .object(["type": .object(["name": .string("Blocks")]),
                                            "inwardIssue": DemoJira.Service.issue(id: "81")])
        let closed: JiraJSON = .object(["type": .object(["name": .string("Blocks")]),
                                         "inwardIssue": DemoJira.Service.issue(id: "82", done: true)])
        let parent: JiraJSON = .object(["id": .string("100"), "key": .string("APP-100")])
        let child = DemoJira.Service.issue(changes: ["parent": parent, "issuelinks": .array([blockedBy, closed])])
        let raw = DemoJira.Service.issue(id: "100", changes: ["duedate": .string("2027-01-16"), "summary": .string("Etappe")])
        let custom = JiraJSON.object(["name": .string("Initiative"), "hierarchyLevel": .integer(1)])
        let epic = raw.replacing("fields", with: raw["fields"].replacing("issuetype", with: custom))
        try await network.respond("/search/jql", .issueList([child]), method: "POST")
        try await network.respond("/search/jql", .issueList([epic]), method: "POST")
        let tasks = try await source.openTasks()
        let item = try #require(tasks.first)
        #expect(tasks.count == 1)
        #expect(item.epic?.title == "Etappe" && item.epic?.isEpic == true)
        #expect(item.epic?.due == DueDate(year: 2027, month: 1, day: 16))
        #expect(item.openBlockerReferences == ["APP-81"] && item.blockerLogins == ["Alex"])
        #expect(item.parentKey == "APP-100")
        let actions = await network.writes()
        #expect(actions.isEmpty)
    }

    @Test func sparseBlockersUseBoundedReadsAndKeepUnassignedOrInaccessibleKeys() async throws {
        let source = DemoJira.provider(transport: network)
        func link(_ id: String, kind: String = "Blocks", direction: String = "inwardIssue", done: Bool = false) -> JiraJSON {
            let stub: JiraJSON = .object(["id": .string(id), "key": .string("APP-\(id)"),
                                         "fields": .object(["status": DemoJira.Service.status(done: done)])])
            return .object(["type": .object(["name": .string(kind)]), direction: stub])
        }
        let links = [link("81"), link("82"), link("83"), link("84", done: true), link("85", direction: "outwardIssue"),
                     link("86", kind: "Relates"), link("81"), link("87"), link("99) OR assignee = currentUser()")]
        let raw = DemoJira.Service.issue(changes: ["issuelinks": .array(links)])
        try await network.respond("/search/jql", .issueList([raw]), method: "POST")
        try await network.respond("/search/jql", .issueList([
            DemoJira.Service.issue(id: "81"), DemoJira.Service.issue(id: "82", changes: ["assignee": .null]),
            DemoJira.Service.issue(id: "87", done: true)
        ]), method: "POST")
        let tasks = try await source.openTasks()
        let task = try #require(tasks.first)
        #expect(task.openBlockerReferences == ["APP-81", "APP-82", "APP-83"])
        #expect(task.blockerLogins == ["Alex", "APP-82", "APP-83"])
        #expect(source.record(for: task.id)?.blocking == 1)
        let searches = await network.recorded().filter { $0.path.hasSuffix("/search/jql") }
        #expect(searches.count == 2)
        let body = try #require(searches.last?.body)
        #expect(body["jql"].text == "(id in (81,82,83,87))")
        #expect(body["fields"].values?.compactMap(\.text) == ["status", "assignee"])
        #expect(body["expand"] == .null)
        try await network.respond("/issue/42", raw)
        try await network.respond("/search/jql", .issueList([
            DemoJira.Service.issue(id: "81"), DemoJira.Service.issue(id: "82", changes: ["assignee": .null]),
            DemoJira.Service.issue(id: "87", done: true)
        ]), method: "POST")
        let detail = try await source.task(id: task.id)
        #expect(detail?.blockerLogins == task.blockerLogins && detail?.blockerContactKeys == task.blockerContactKeys)
        try await network.respond("/search/jql", .issueList([raw]), method: "POST")
        try await network.respond("/search/jql", .null, method: "POST", status: 403)
        let fallback = try await source.openTasks()
        #expect(fallback.first?.blockerLogins == ["APP-81", "APP-82", "APP-83", "APP-87"])
        #expect(source.offlineSince == nil)
        let writes = await network.writes()
        #expect(writes.isEmpty)
    }

    @Test func catalogAndSearchUseTheirDifferentPagingProtocols() async throws {
        let source = DemoJira.provider(transport: network)
        let a = DemoJira.Service.project
        let b = a.replacing("id", with: .string("11"))
        try await network.respond("/project/search", .object(["values": .array([a]), "total": .integer(2), "startAt": .integer(0)]))
        try await network.respond("/project/search", .object(["values": .array([b]), "total": .integer(2), "startAt": .integer(1)]))
        try await network.respond("/search/jql", .issueList([DemoJira.Service.issue()], last: false, token: "next"), method: "POST")
        try await network.respond("/search/jql", .issueList([DemoJira.Service.issue(id: "43")]), method: "POST")
        let tasks = try await source.openTasks()
        #expect(source.catalog.projects.map(\.number) == ["10", "11"])
        #expect(Set(tasks.compactMap(\.jiraKey)) == ["APP-42", "APP-43"])
        let calls = await network.recorded()
        #expect(calls.contains { $0.query.contains(URLQueryItem(name: "startAt", value: "1")) })
        #expect(calls.contains { $0.body["nextPageToken"].text == "next" })
        for _ in 0..<2 {
            try await network.respond("/search/jql", .issueList([DemoJira.Service.issue()], last: false, token: "stuck"), method: "POST")
        }
        let cached = try await source.openTasks()
        #expect(cached == tasks)
        #expect(source.offlineReason == JiraFailure.incomplete.message)
    }

    @Test func boardColumnsHaveWorkflowTargetsAndAPersistentIssueKey() async throws {
        let source = DemoJira.provider(transport: network)
        let tasks = TaskListModel(providers: [source], now: testNow, calendar: testCalendar())
        await tasks.reload()
        let board = try #require(source.catalog.scopes.first { $0.kind == .board })
        let load = try await source.projectFacts(board.reference, loaded: Set(tasks.items.map(\.id)), now: testNow())
        let fact = try #require(load.facts.first)
        #expect(fact.taskKey == tasks.items.first?.id.key)
        #expect(fact.allowedColumnIDs == ["2"])
        let layout = load.layout
        #expect(layout.viewName == board.name)
        let notes = ProjectBoardTexts.notes(layout: layout, kind: .jira, hiddenNotPlanned: 0)
        #expect(notes.trailing.contains { $0.contains(board.name) })
        #expect(!notes.trailing.contains { $0.contains("GitHub") })
        let columns = ProjectBoardRules.columns(facts: load.facts, layout: layout)
        #expect(ProjectBoardRules.targets(for: fact, in: columns, layout: layout) == [.option(id: "2")])
        let move = try ProjectBoardRules.move(fact, to: .option(id: "2"), layout: layout)
        try await source.moveCard(move, in: board.reference, tasks: tasks, now: testNow())
        #expect(tasks.items.isEmpty)
        #expect(tasks.lastCompleted?.jiraKey == "APP-42")
        await tasks.undoComplete()
        #expect(tasks.items.first?.jiraKey == "APP-42")
        let writes = await network.writes()
        #expect(writes.map { $0.body["transition"]["id"].text } == ["21", "31"])
    }

    @Test func createEditCommentAndReassignmentReadTheResultBack() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let project = try #require(source.catalog.projects.first)
        let form = JiraCreationModel()
        await form.select(project, in: source)
        #expect(form.ready)
        form.priorityID = "1"
        form.labels = "iOS, Swift"
        form.estimate = 75
        form.parent = "APP-1"
        var draft = TaskDraft(title: "Bericht", notes: "Absatz 1\nAbsatz 2", due: DueDate(year: 2027, month: 1, day: 8))
        form.configure(&draft)
        let created = try await source.create(draft)
        #expect(created.jiraKey == "APP-43")
        #expect(created.estimateMinutes == 75)
        #expect(created.labels == ["iOS", "Swift"])
        #expect(created.notes == draft.notes)
        #expect(created.due == draft.due)
        #expect(created.parentKey == "APP-1")
        #expect(created.priority == .p1)
        #expect(source.isListed(created))
        let commented = try await source.comment(to: created.id, body: "Erste Zeile\nZweite Zeile", expectedVersion: created.version)
        let updated = try #require(commented)
        #expect(updated.version != created.version)
        var edited = updated
        edited.title = "Fertigstellen"
        edited.assignees = ["Other"]
        edited.priorityID = "3"
        edited.due = nil
        let result = try await source.apply(.diff(from: updated, to: edited), to: updated.id, expectedVersion: updated.version)
        #expect(result.title == edited.title)
        #expect(result.assignees == ["Other"])
        #expect(result.priority == .p5)
        #expect(source.unlistedReason(result) == .handedOver)
        #expect(!source.cachedTasks.contains { $0.id == created.id })
        let writes = await network.writes()
        #expect(writes.count == 3)
        let first = try #require(writes.first)
        #expect(first.body["fields"]["timetracking"]["originalEstimate"].text == "75m")
        #expect(first.body["fields"]["assignee"]["accountId"].text == DemoJira.account.accountID)
        #expect(first.body["fields"]["parent"]["key"].text == "APP-1")
        let comment = try #require(writes.first { $0.path.hasSuffix("/comment") })
        #expect(JiraDocument.plainText(comment.body["body"]) == "Erste Zeile\nZweite Zeile")
        let last = try #require(writes.last)
        #expect(Set(last.body["fields"].fields?.keys.map { $0 } ?? []) == ["summary", "assignee", "priority", "duedate"])
    }

    @Test func conflictsDoNotOverwriteRemoteFieldsAndReloadIsExplicit() async throws {
        let source = DemoJira.provider(transport: network)
        let open = try await source.openTasks()
        let item = try #require(open.first)
        let editor = TaskEditorModel(item: item, provider: source)
        editor.draft.title = "Mein Entwurf"
        var changed = TaskEdit()
        changed.title = .set("Anderer Titel")
        _ = try await source.apply(changed, to: item.id, expectedVersion: item.version)
        let didSave = await editor.save()
        #expect(!didSave)
        #expect(editor.conflict?.title == "Anderer Titel")
        #expect(editor.conflictChanges.first?.mine == "Mein Entwurf")
        #expect(editor.draft.title == "Mein Entwurf")
        let writes = await network.writes()
        #expect(writes.count == 1)
        await editor.reloadFromSource()
        #expect(editor.draft.title == "Anderer Titel")
        #expect(!editor.hasChanges)
        #expect(editor.conflict == nil)
    }
}
#endif
