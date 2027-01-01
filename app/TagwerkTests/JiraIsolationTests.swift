#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct JiraIsolationTests {
    private let network = JiraFixture()
    private let github = FakeTaskProvider(source: .github, tasks: [makeTask("Build", source: .github)])

    @Test func jiraBlockersSurviveOfflineRefreshAndLeaveTheQueueOnlyAfterLiveResolution() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let calendar = testCalendar()
        let store = WaitingStore(context: container.mainContext, now: testNow, calendar: calendar)
        let jira = DemoJira.provider(transport: network)
        let list = TaskListModel(providers: [github, jira], now: testNow, calendar: calendar)
        list.blockerContact = { $0 == "alex" ? ("github", "GitHub-Kontakt") : nil }
        WaitingWiring.connect(store: store, taskList: list, defaultDays: { 3 })
        let link: JiraJSON = .object(["type": .object(["name": .string("Blocks")]),
                                     "inwardIssue": DemoJira.Service.issue(id: "81")])
        let issue = DemoJira.Service.issue(changes: ["issuelinks": .array([link])])
        try await network.respond("/search/jql", .issueList([issue]), method: "POST")
        await list.reload()
        let item = try #require(list.items.first { $0.id.source == .jira })
        let initial = try #require(store.mark(for: item.id))
        #expect(initial.isGitHubFollowUp && initial.personName == "APP-81")
        #expect(initial.followUp == list.waitingToday.adding(days: 3, calendar: calendar))
        #expect(store.recentPersonNames(limit: 10).isEmpty)
        #expect(list.waitingDisplayInfo(for: item)?.personName == "Alex")
        #expect(list.waitingBadge(for: item)?.text == WaitingText.waitingLabel(person: "Alex"))
        #expect(list.activeItems.contains { $0.id == item.id })
        #expect(list.waitsForDayPlan(item) && list.waitingItems.isEmpty && list.followUpItems.isEmpty)
        #expect(list.followUpReminders.map(\.taskID) == [item.id])
        store.setFollowUp(list.waitingToday, for: item.id)
        #expect(list.waitingBadge(for: item)?.isDue == true)
        #expect(list.waitingBadge(for: item)?.spoken.contains("Alex") == true)
        #expect(list.followUpItems.map(\.id) == [item.id])
        list.filter = .remote
        list.remoteFilter = .github
        #expect(list.followUpItems.isEmpty)
        list.remoteFilter = .jira
        #expect(list.followUpItems.map(\.id) == [item.id])
        await network.disconnect()
        await list.reload()
        #expect(jira.offlineSince != nil)
        #expect(list.followUpItems.map(\.id) == [item.id])
        #expect(store.mark(for: item.id)?.followUp == list.waitingToday)
        await network.disconnect(false)
        await list.reload()
        let released = try #require(list.items.first { $0.id == item.id })
        #expect(jira.offlineSince == nil && !list.waitsForDayPlan(released))
        #expect(store.mark(for: item.id) == nil && list.followUpReminders.isEmpty)
        #expect(list.waitingBadge(for: released) == nil && list.followUpItems.isEmpty)
        let writes = await network.writes()
        #expect(writes.isEmpty)
    }

    @Test func jiraAndGitHubKeepBlockerIdentitiesAndActionsSeparate() {
        var issue = makeTask("Test", source: .jira)
        var other = makeTask("Test", source: .github)
        issue.blockerLogins = ["Alex Weber", "APP-10"]
        other.blockerLogins = ["Octo"]
        let saved: [String: RemoteContactLink] = ["mira": .friend(UUID())]
        let accounts = RemoteContactAccount.accounts(in: [issue, other], links: saved, includeGitHub: true,
                                                      githubViewer: nil, jira: DemoJira.account)
        #expect(Set(accounts.map(\.id)) == ["octo", "mira"])
        #expect(WaitingText.openDependency(for: .jira).contains("Jira"))
        #expect(WaitingText.openDependency(for: .github).contains("GitHub"))
        #expect(ProjectBoardTexts.openTitle(for: .jira).contains("Jira"))
        #expect(ProjectBoardTexts.openTitle(for: .github).contains("GitHub"))
        let list = TaskListModel(providers: [], now: testNow, calendar: testCalendar())
        issue.blockerLogins = nil
        issue.statuses = [SubContainerStatus(subContainerID: "board", subContainerName: "Board", current: "  Blockiert ",
                                            options: ["Offen", "Blockiert"], isWritable: false)]
        #expect(list.waitsForDayPlan(issue) && list.waitingMarks.isEmpty)
        #expect(list.waitingBadge(for: issue)?.text == WaitingText.waitingLabel(person: ""))
        issue.statuses[0].current = "Nicht blockiert"
        #expect(!list.waitsForDayPlan(issue) && list.waitingBadge(for: issue) == nil)
    }

    @Test func oneContactCanJoinTwoServicesWhileNamesAndOtherSitesRemainIndependent() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let friends = FriendsStore(context: container.mainContext)
        let list = TaskListModel(providers: [], now: testNow, calendar: testCalendar())
        list.blockerContact = { settings.remoteContactLinks[$0]?.resolve(in: friends) }
        var git = makeTask("Test", source: .github)
        git.blockerLogins = ["Alex", "ANOTHER"]
        func jiraTask(_ name: String) throws -> TaskItem {
            let blockers = ["user-a", "user-b", "user-a"].enumerated().map { index, id -> JiraJSON in
                let person: JiraJSON = .object(["accountId": .string(id), "displayName": .string(name)])
                let issue = DemoJira.Service.issue(id: String(81 + index), changes: ["assignee": person])
                return .object(["type": .object(["name": .string("Blocks")]), "inwardIssue": issue])
            }
            let record = try JiraRecord(DemoJira.Service.issue(changes: ["issuelinks": .array(blockers)]), site: DemoJira.site)
            return record.item(site: DemoJira.site, priorities: [])
        }
        let task = try jiraTask("Alex")
        #expect(list.blockerPeople(for: task) == "Alex (APP-81), Alex (APP-82)")
        let key = try #require(RemoteContactAccount.jiraKey(cloud: DemoJira.site.id, accountID: "user-a"))
        let secondKey = try #require(RemoteContactAccount.jiraKey(cloud: DemoJira.site.id, accountID: "user-b"))
        let otherSite = try #require(RemoteContactAccount.jiraKey(cloud: UUID().uuidString, accountID: "user-a"))
        #expect(key != otherSite && key != secondKey)
        #expect(key != RemoteContactAccount.jiraKey(cloud: DemoJira.site.id, accountID: "USER-A"))
        let link = RemoteContactLink.addressBook(identifier: "123", name: "Alex Weber")
        settings.gitHubContactLinks["alex"] = link
        #expect(list.blockerPeople(for: task) == "Alex (APP-81), Alex (APP-82)")
        settings.remoteContactLinks[key] = link
        settings.remoteContactLinks[otherSite] = .addressBook(identifier: "456", name: "Andere Person")
        settings.gitHubContactLinks["another"] = link
        #expect(list.blockerPeople(for: git) == "Alex Weber")
        let renamed = try jiraTask("Neu")
        #expect(list.blockerPeople(for: renamed) == "Alex Weber, Neu")
        #expect(settings.gitHubContactLinks.count == 2 && settings.remoteContactLinks.count == 4)
        let entries = RemoteContactAccount.accounts(in: [git, task], links: settings.remoteContactLinks, includeGitHub: true,
                                                     githubViewer: nil, jira: DemoJira.account)
        #expect(Set(entries.map(\.id)) == ["alex", "another", key, secondKey])
        let groups = RemoteContactAccount.grouped(entries, links: settings.remoteContactLinks, friends: friends)
        #expect(groups.count == 1 && groups.first?.accounts.count == 3)
        #expect(Set(groups.flatMap { $0.accounts.map(\.source) }) == [.jira, .github])
        try container.mainContext.save()
        let context = ModelContext(container)
        let reloaded = try AppSettings.current(in: context)
        #expect(reloaded.remoteContactLinks[key] == link && reloaded.gitHubContactLinks["alex"] == link)
        let data = try #require(reloaded.gitHubContactLinksData)
        #expect(!String(decoding: data, as: UTF8.self).contains("user-a"))
        settings.remoteContactLinks[key] = nil
        #expect(list.blockerPeople(for: git) == "Alex Weber")
        #expect(list.blockerPeople(for: task) == "Alex (APP-81), Alex (APP-82)")
        #expect(settings.remoteContactLinks[otherSite] != nil)
    }

    @Test func directoryAndWaitingSuggestionsReuseExplicitAliasesWithoutChangingTheAssignment() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let friends = FriendsStore(context: container.mainContext)
        let list = TaskListModel(providers: [], now: testNow, calendar: testCalendar())
        let cloud = DemoJira.site.id
        let project = JiraScope(cloud: cloud, kind: .project, number: "10", name: "Team", key: "APP")
        let choice = JiraChoice(id: "user-1", name: "Kim")
        let ambiguous = [JiraChoice(id: "user-2", name: "Alex"), JiraChoice(id: "user-3", name: " ALEX ")]
        let viewer = JiraChoice(id: DemoJira.account.accountID, name: "Me")
        let candidates = RemoteContactAccount.candidates(ambiguous + [choice, viewer], in: project, viewer: DemoJira.account)
        let key = try #require(RemoteContactAccount.jiraKey(cloud: cloud, accountID: choice.id))
        #expect(candidates.map(\.id) == [key])
        let foreign = JiraScope(cloud: UUID().uuidString, kind: .project, number: "10", name: "Team")
        #expect(RemoteContactAccount.candidates([choice], in: foreign, viewer: DemoJira.account).isEmpty)
        let logins = RemoteContactAccount.candidates(["me", "Kim", "KIM", key], viewer: "ME")
        #expect(logins.map(\.id) == ["kim"])
        let link = RemoteContactLink.addressBook(identifier: "shared", name: "Kim Weber")
        let links = ["kim": link, key: link]
        list.blockerContact = { links[$0]?.resolve(in: friends) }
        #expect(choice.assignmentLabel(cloud: cloud, list: list) == "Kim Weber · Kim")
        #expect(choice.assignmentLabel(cloud: foreign.cloud, list: list) == "Kim")
        var jira = makeTask("\(cloud):1", source: .jira)
        jira.assignees = [choice.id]
        jira.assigneeNames[choice.id] = choice.name
        var git = makeTask("1", source: .github)
        git.assignees = ["me", "Kim"]
        func people(_ item: TaskItem) -> [WaitingPersonSuggestions.Suggestion] {
            WaitingPersonSuggestions.remotePeople(item, viewer: "ME", jiraAccount: viewer.id, links: links, friends: friends)
        }
        let suggestions = WaitingPersonSuggestions.make(recent: [], friends: [], assignees: [], viewer: "me", query: "",
                                                         remote: people(jira) + people(git))
        #expect(suggestions.map(\.name) == ["Kim Weber"])
        #expect(jira.assignees == [choice.id] && git.assignees == ["me", "Kim"])
    }

    @Test func waitingSuggestionsDistinguishLinkedAccountsFromSharedFriendNames() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = FriendsStore(context: container.mainContext)
        let first = try #require(store.addFriend(givenName: "Kim", circle: .friends))
        let second = try #require(store.addFriend(givenName: "Kim", circle: .friends))
        let cloud = DemoJira.site.id
        let jiraID = "user-1"
        let jiraKey = try #require(RemoteContactAccount.jiraKey(cloud: cloud, accountID: jiraID))
        let links: [String: RemoteContactLink] = ["kim": .friend(first.id), jiraKey: .friend(second.id)]
        var git = makeTask("1", source: .github)
        git.assignees = ["Kim"]
        var jira = makeTask("\(cloud):1", source: .jira)
        jira.assignees = [jiraID]
        jira.assigneeNames[jiraID] = "Kim W."

        let remote: [WaitingPersonSuggestions.Suggestion] = [git, jira].flatMap {
            WaitingPersonSuggestions.remotePeople($0, viewer: nil, jiraAccount: nil, links: links, friends: store)
        }
        let suggestions = WaitingPersonSuggestions.make(recent: ["Kim"], friends: store.friends().map { ($0.id, $0.displayName) },
                                                        assignees: [], viewer: nil, query: "", remote: remote)
        #expect(suggestions.map(\.label) == ["Kim", "Kim · GitHub · @Kim", "Kim · Jira · Kim W."])
        #expect(suggestions.map(\.friendID) == [nil, first.id, second.id])
    }

    @Test func oneOrBothServicesShareOneFilterAndPersistSeparateSelections() async throws {
        let jira = DemoJira.provider(transport: network)
        let model = TaskListModel(providers: [github], now: testNow, calendar: testCalendar())
        await model.reload()
        model.filter = .remote
        #expect(model.availableFilters == [.all, .remote])
        #expect(model.sections.flatMap(\.1).map(\.title) == ["Build"])
        #expect(model.creationTarget(available: [.github]) == .github)
        await model.register(jira, reloadOnlySource: true)
        #expect(model.availableFilters == [.all, .remote])
        #expect(model.remoteSources == [.github, .jira])
        #expect(Set(model.sections.flatMap(\.1).map(\.title)) == ["Build", "Beispielvorgang"])
        model.remoteFilter = .jira
        #expect(model.sections.flatMap(\.1).map(\.title) == ["Beispielvorgang"])
        #expect(model.creationTarget(available: [.github, .jira]) == .jira)
        #expect(model.creationTarget(available: [.github, .local]) == .local)
        model.remoteFilter = .github
        #expect(model.sections.flatMap(\.1).map(\.title) == ["Build"])
        let beforeDisconnect = await network.recorded().count
        await model.unregister(.github)
        let afterDisconnect = await network.recorded().count
        #expect(beforeDisconnect == afterDisconnect)
        #expect(model.filter == .remote)
        #expect(model.remoteFilter == nil)
        #expect(model.creationTarget(available: [.jira]) == .jira)
        #expect(model.items.map(\.title) == ["Beispielvorgang"])
        await model.unregister(.jira)
        #expect(model.filter == .all)
        #expect(model.items.isEmpty)
    }

    @Test func errorsNameOnlyTheAffectedServiceAndRespectJiraVisibility() {
        let offline = TaskWriteError.offline
        #expect(TaskListModel.message(for: offline, from: .github).contains("GitHub"))
        #expect(TaskListModel.message(for: offline, from: .jira) == JiraFailure.network.message)
        #expect(TaskListModel.message(for: TaskWriteError.notFound, from: .jira) == JiraFailure.missing.message)
        #expect(TaskListModel.message(for: TaskWriteError.signedOut, from: .jira) == JiraFailure.expired.message)
        #expect(TaskListModel.message(for: offline, from: .local) == TaskListModel.message(for: offline))
    }

    @Test func readOnlyJiraAllowsPlanningAndBoardReadsWithoutPrivilegedOrWriteRequests() async throws {
        let scopes = DemoJira.scopes.subtracting(["write:jira-work", "read:board-scope.admin:jira-software"])
        let site = try #require(JiraSite(id: DemoJira.site.id, name: "Team", url: DemoJira.site.url,
                                        grant: JiraGrant(scopes: scopes)))
        let account = try JiraAccount.profile(DemoJira.Service.person, site: site)
        let jira = DemoJira.provider(transport: network, selection: ["\(site.id):board:10"], account: account)
        let tasks = TaskListModel(providers: [jira, github], now: testNow, calendar: testCalendar())
        await tasks.reload()
        let item = try #require(jira.cachedTasks.first)
        #expect(item.editableFields.isEmpty && !item.canToggleCompletion && item.boardEstimates.isEmpty)
        #expect(item.priority == .p3 && item.estimateMinutes == 30)
        #expect(BlockPlanner.blockTitle(for: item) == "APP-42 Beispielvorgang")
        #expect(!NewTaskSheet.availableTargets(in: tasks).contains(.jira))
        #expect(NewTaskSheet.availableTargets(in: tasks).contains(.github))
        let board = try #require(jira.projectReferences.first)
        let page = try await jira.projectFacts(board, loaded: [item.id], now: testNow())
        #expect(page.facts.first?.allowedColumnIDs?.isEmpty == true)
        let record = try await jira.fresh(item.id)
        #expect(record.permissions?.isEmpty == true && record.transitions.isEmpty)
        var edit = TaskEdit()
        edit.title = .set("Change")
        await #expect(throws: TaskWriteError.failed(JiraFailure.access.message)) {
            try await jira.apply(edit, to: item.id, expectedVersion: item.version)
        }
        await #expect(throws: JiraFailure.access) { try await jira.api.request("rest/api/3/issue", method: "POST") }
        let calls = await network.recorded()
        #expect(calls.contains { $0.path.hasSuffix("/board/10/issue") })
        #expect(!calls.contains { $0.isWrite || $0.path.hasSuffix("/configuration") || $0.path.hasSuffix("/priority/search") })
        #expect(!calls.contains { $0.path.hasSuffix("/mypermissions") || $0.path.hasSuffix("/transitions") })
    }

    @Test func platformOnlyGrantKeepsProjectsAndFiltersWithoutBoardRequests() async throws {
        let grant = JiraGrant(scopes: ["read:jira-work", "read:jira-user"])
        let site = try #require(JiraSite(id: DemoJira.site.id, name: "Team", url: DemoJira.site.url, grant: grant))
        let account = try JiraAccount.profile(DemoJira.Service.person, site: site)
        let jira = DemoJira.provider(transport: network, account: account)
        let items = try await jira.openTasks()
        #expect(items.count == 1 && jira.catalog.unavailable == [.board])
        #expect(Set(jira.catalog.scopes.map(\.kind)) == [.project, .filter])
        let calls = await network.recorded()
        #expect(!calls.contains { $0.path.contains("/board") || $0.path.hasSuffix("/priority/search") })
    }

    @Test func jiraOfflineStateCannotDisableGitHubOrChangeTheLastSnapshot() async throws {
        let jira = DemoJira.provider(transport: network)
        let tasks = TaskListModel(providers: [jira, github], now: testNow, calendar: testCalendar())
        await tasks.reload()
        let before = try #require(jira.cachedTasks.first)
        await network.disconnect()
        await tasks.reload()
        #expect(tasks.sourceStates[.github] == .loaded)
        #expect(tasks.sourceStates[.jira]?.isOffline == true)
        #expect(jira.cachedTasks == [before])
        #expect(!NewTaskSheet.availableTargets(in: tasks).contains(.jira))
        #expect(NewTaskSheet.availableTargets(in: tasks).contains(.github))
        var edit = TaskEdit()
        edit.title = .set("Lokal")
        await #expect(throws: TaskWriteError.offline) { try await jira.apply(edit, to: before.id, expectedVersion: before.version) }
        let writes = await network.writes()
        #expect(writes.isEmpty)
        let existing = try #require(github.tasks.first)
        let result = try await tasks.applyReturning(edit, to: existing.id)
        #expect(result.title == "Lokal")
        await network.disconnect(false)
        await tasks.reload(only: [.jira])
        #expect(tasks.sourceStates[.jira] == .loaded)
        #expect(tasks.items.contains { $0.id == existing.id && $0.title == "Lokal" })
        #expect(jira.cachedTasks == [before])
    }

    @Test func cacheAndBoardFilesAreScopedBySiteAndUserAndSurviveOnlyWhileConnected() async throws {
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: temp) }
        let account = DemoJira.account
        let first = JiraCache(account: account, directory: temp)
        let source = DemoJira.provider(transport: network, cache: first)
        let items = try await source.openTasks()
        let project = try #require(source.projectReferences.first)
        let result = try await source.projectFacts(project, loaded: Set(items.map(\.id)), now: testNow())
        first.storeBoard(result, key: project.key)
        let secondSession = JiraCache(account: account, directory: temp)
        #expect(secondSession.load()?.records.first?.key == "APP-42")
        let storedBoard = try #require(secondSession.board(project.key))
        #expect(storedBoard.facts.first?.id == result.facts.first?.id)
        #expect(storedBoard.facts.first?.assignees.isEmpty == true)
        #expect(storedBoard.layout == result.layout)
        let otherUser = JiraAccount(site: account.site, accountID: "different", displayName: "Alex")
        let site = try #require(JiraSite(id: "99999999-2222-3333-4444-555555555555", name: "Team", url: account.site.url))
        let otherSite = JiraAccount(site: site, accountID: account.accountID, displayName: "Alex")
        for isolated in [otherUser, otherSite] {
            let cache = JiraCache(account: isolated, directory: temp)
            #expect(cache.load() == nil)
            #expect(cache.board(project.key) == nil)
            cache.storeBoard(result, key: project.key)
        }
        let alternative = DemoJira.provider(transport: network, cache: secondSession, selection: [])
        #expect(alternative.cachedTasks.isEmpty)
        let folder = temp.appending(path: "jira-v1/\(account.namespace)", directoryHint: .isDirectory)
        let encoded = try String(contentsOf: folder.appending(path: "tasks.json"), encoding: .utf8)
        #expect(!encoded.contains("fixture"))
        #expect(!encoded.contains(account.accountID) && !encoded.contains(account.displayName))
        #expect(!encoded.contains("access_token"))
        #expect(!encoded.contains("refresh_token"))
        source.clear()
        #expect(first.load() == nil)
        #expect(first.board(project.key) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        for isolated in [otherUser, otherSite] {
            let remaining = try #require(JiraCache(account: isolated, directory: temp).board(project.key))
            #expect(remaining == storedBoard)
            #expect(remaining.facts.allSatisfy { $0.assignees.isEmpty })
        }
    }

    @Test(arguments: [403, 404])
    func deniedIssueIsRemovedFromTheListAndBoardsWithoutCompletingOrHandingItOver(_ status: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = JiraCache(account: DemoJira.account, directory: directory)
        let source = DemoJira.provider(transport: network, cache: cache)
        let model = TaskListModel(providers: [github, source], now: testNow)
        let sources = ProjectProgressSources.demo(now: testNow).includingJira(taskList: model)
        let boards = ProjectProgressStore(sources: sources, now: testNow)
        model.onIssueAccessLost = { boards.removeInaccessibleIssue($0) }
        var changes: [TaskID] = []
        model.onCompletionChanged = { id, _ in changes.append(id) }
        model.onHandedOver = { id in changes.append(id) }
        await model.reload()
        let item = try #require(source.cachedTasks.first)
        let project = try #require(source.projectReferences.first)
        await boards.load(project)
        #expect(boards.facts(of: project)?.facts.first?.id == item.id.rawValue)
        #expect(cache.board(project.key)?.facts.first?.id == item.id.rawValue)
        try await network.respond("/issue/42", status: status)
        do {
            _ = try await source.task(id: item.id)
            Issue.record("The issue should no longer be readable")
        } catch let failure as TaskWriteError {
            let expected: TaskWriteError = status == 403 ? .failed(JiraFailure.access.message) : .notFound
            #expect(failure == expected)
        }
        #expect(changes.isEmpty && model.items.map(\.title) == ["Build"])
        #expect(source.cachedTasks.isEmpty && source.record(for: item.id) == nil)
        #expect(boards.facts(of: project)?.facts.isEmpty == true)
        let restored = JiraCache(account: DemoJira.account, directory: directory)
        #expect(restored.load()?.records.isEmpty == true)
        #expect(restored.board(project.key)?.facts.isEmpty == true)
        #expect(model.sourceStates[.github] == .loaded && model.sourceStates[.jira] == .loaded)
    }

    @Test func aRevokedTaskDoesNotReappearWhenAnOptimisticCompletionFails() async throws {
        let source = DemoJira.provider(transport: network)
        let model = TaskListModel(providers: [github, source], now: testNow)
        await model.reload()
        let item = try #require(source.cachedTasks.first)
        try await network.respond("/issue/42", status: 404)
        let result = await model.complete(item.id)
        #expect(result == nil && model.lastCompleted == nil)
        #expect(model.items.map(\.title) == ["Build"])
        #expect(await network.writes().isEmpty)
    }

    @Test func disconnectingJiraWithdrawsOnlyTheMatchingUndoOffer() async throws {
        let jira = DemoJira.provider(transport: network)
        let model = TaskListModel(providers: [github, jira], now: testNow)
        var withdrawn: [UUID] = []
        model.onUndoWithdrawn = { withdrawn.append($0) }
        await model.reload()
        let item = try #require(jira.cachedTasks.first)
        _ = await model.complete(item.id)
        let token = try #require(model.undoOffer)
        await model.unregister(.github)
        #expect(withdrawn.isEmpty && model.undoOffer == token)
        await model.unregister(.jira)
        #expect(withdrawn == [token])
        #expect(model.undoOffer == nil && model.lastCompleted == nil)
    }

    @Test func undoHonorsTheNewJiraSelectionWithoutEnrollingTheReopenedTask() async throws {
        let source = DemoJira.provider(transport: network)
        let model = TaskListModel(providers: [github, source], now: testNow)
        await model.reload()
        let item = try #require(source.cachedTasks.first)
        _ = await model.complete(item.id)
        #expect(model.lastCompleted?.id == item.id)
        source.choose([])
        await model.reload(only: [.jira])
        await model.undoComplete()
        #expect(model.items.map(\.title) == ["Build"])
        #expect(model.lastHandedOver?.reason == .noProject(others: []))
        #expect(source.record(for: item.id)?.done == false)
    }

    @Test func expiredSessionDetectedBySearchIsRevokedWithoutWaitingForAnotherListLoad() async throws {
        let source = DemoJira.provider(transport: network)
        let model = TaskListModel(providers: [github, source], now: testNow)
        var lost: [TaskSource] = []
        model.onSignedOut = { lost.append($0) }
        await model.reload()
        try await network.respond("/search/jql", method: "POST", status: 401)
        try await network.respond("/refresh", method: "POST", status: 401)
        await #expect(throws: JiraFailure.expired) {
            try await source.searchOnline("APP-42", excluding: [])
        }
        #expect(lost == [.jira])
        #expect(source.cache.load() == nil && source.cachedTasks.isEmpty)
        #expect(model.items.map(\.title) == ["Build"] && model.sourceStates[.github] == .loaded)
    }

    @Test(arguments: [true, false])
    func anExpiredJiraSessionLeavesTheGitHubConnectionAndRowsAlone(refreshDirectory: Bool) async throws {
        let jira = DemoJira.provider(transport: network)
        let model = TaskListModel(providers: [github, jira], now: testNow)
        var lost: [TaskSource] = []
        model.onSignedOut = { lost.append($0) }
        await model.reload()
        // A warm directory skips project discovery. In both paths the first live request must detect expiry.
        if refreshDirectory {
            jira.invalidateDirectory()
            try await network.respond("/project/search", status: 401)
        } else {
            try await network.respond("/search/jql", method: "POST", status: 401)
        }
        try await network.respond("/refresh", method: "POST", status: 401)
        await model.reload(only: [.jira])
        #expect(lost == [.jira])
        #expect(model.sourceStates[.jira] == .signedOut)
        #expect(model.sourceStates[.github] == .loaded)
        #expect(model.items.map(\.title) == ["Build"])
        #expect(model.remoteSources == [.github])
        #expect(model.availableFilters.contains(.remote))
    }

    @Test func changingFiltersWhileReconcilingAnEditDoesNotReplayItOrRestoreAnExcludedTask() async throws {
        let filter = "\(DemoJira.site.id):filter:10"
        let source = DemoJira.provider(transport: network, selection: [filter])
        let tasks = try await source.openTasks()
        let item = try #require(tasks.first)
        var edit = TaskEdit()
        edit.title = .set("Geänderter Titel")
        await network.pause("/search/jql")
        let saving = Task { try await source.apply(edit, to: item.id, expectedVersion: item.version) }
        try await network.waitForPause()
        source.choose([])
        _ = try await source.openTasks()
        await network.resume()
        let updated = try await saving.value
        #expect(updated.title == "Geänderter Titel")
        #expect(!source.isListed(updated))
        #expect(source.cachedTasks.isEmpty)
        #expect(source.record(for: item.id)?.memberships.isEmpty == true)
        let writes = await network.writes()
        #expect(writes.map(\.method) == ["PUT"])
    }

    @Test func revokingOneSearchHitSuppressesThatHitAndItsOlderInFlightReads() async throws {
        let jira = DemoJira.provider(transport: network)
        _ = try await jira.openTasks()
        let probe = SearchProbe()
        var sources = probe.sources()
        sources.jira = { jira }
        let model = SearchModel(sources: sources, now: testNow, calendar: testCalendar(), sleep: { _ in })
        let rows = [DemoJira.Service.issue(), DemoJira.Service.issue(id: "43")]
        try await network.respond("/search/jql", .object(["issues": .array(rows)]), method: "POST")
        model.text = "Beispiel"
        await model.searchJira()
        let first = try #require(model.jiraHits.first)
        #expect(model.jiraHits.map(\.jiraKey) == ["APP-42", "APP-43"])
        await network.pause("/issue/42")
        let earlier = Task { try? await jira.task(id: first.id) }
        try await network.waitForPause()
        try await network.respond("/issue/42", status: 403)
        _ = try? await jira.task(id: first.id)
        await network.resume()
        let lateResult = await earlier.value
        #expect(lateResult == nil)
        #expect(jira.record(for: first.id) == nil)
        #expect(model.jiraHits.map(\.jiraKey) == ["APP-43"])
        await model.searchJira()
        #expect(model.jiraHits.map(\.jiraKey) == ["APP-42"])
    }

    @Test func aLateResponseAfterLogoutCannotRefillTheCache() async throws {
        let jira = DemoJira.provider(transport: network)
        let model = TaskListModel(providers: [github, jira], now: testNow)
        await network.pause("/search/jql")
        let loading = Task { await model.reload() }
        try await network.waitForPause()
        jira.clear()
        await model.unregister(.jira)
        await network.resume()
        await loading.value
        #expect(jira.cachedTasks.isEmpty)
        #expect(jira.cache.load() == nil)
        #expect(model.items.map(\.title) == ["Build"])
        #expect(model.sourceStates[.jira] == nil)
    }

    @Test func searchIsExplicitAndASecondQueryDiscardsAnEarlierResponse() async throws {
        let jira = DemoJira.provider(transport: network)
        _ = try await jira.openTasks()
        let probe = SearchProbe()
        probe.online = .success([])
        var sources = probe.sources()
        sources.jira = { jira }
        let model = SearchModel(sources: sources, now: testNow, calendar: testCalendar(), sleep: { _ in })
        let initialCount = await network.recorded().count
        model.text = "Entwicklung"
        #expect(model.jiraTargets.map(\.kind) == [.project])
        #expect(model.showsOnlineSearchRow)
        #expect(model.showsJiraSearch)
        let currentCount = await network.recorded().count
        #expect(initialCount == currentCount)
        await network.pause("/search/jql")
        let search = Task { await model.searchJira() }
        try await network.waitForPause()
        model.text = "APP-42"
        await network.resume()
        await search.value
        #expect(model.jiraState == .idle)
        #expect(model.jiraHits.isEmpty)
        await model.searchJira()
        #expect(model.jiraHits.map(\.jiraKey) == ["APP-42"])
        #expect(probe.onlineTexts.isEmpty)
        await model.searchOnline()
        #expect(probe.onlineTexts == ["APP-42"])
        #expect(model.jiraHits.map(\.jiraKey) == ["APP-42"])
        model.filter = .events
        #expect(!model.showsJiraSearch)
        #expect(model.jiraHits.isEmpty)
        model.close()
        #expect(model.jiraTargets.isEmpty)
        #expect(model.jiraHits.isEmpty)
    }

    @Test func jqlInputIsOnlyAnExactKeyOrEscapedWords() {
        #expect(JiraAPI.searchCondition(" app-42 ") == #"key = "APP-42""#)
        #expect(JiraAPI.searchCondition(#"x" OR assignee = currentUser()"#) == #"text ~ "\"x OR assignee currentUser\"""#)
        #expect(JiraAPI.searchCondition("\\\"*") == nil)
    }

    @Test func planningPreservesCalendarAndManualLinksWithoutRemoteChanges() async throws {
        let source = DemoJira.provider(transport: network)
        let items = try await source.openTasks()
        let task = try #require(items.first)
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.planCalendarID = "plan"
        let plans = PlanStore(context: context)
        let planner = BlockPlanner(store: FakeCalendarStore(), planStore: plans, links: EventLinkStore(context: context),
                                   settings: settings, calendar: testCalendar())
        let block = try planner.createBlock(for: task, start: testNow(), minutes: 45)
        let link = try #require(block.url)
        #expect(TaskLinkURL.parse(link) == task.id)
        #expect(block.title == "APP-42 Beispielvorgang")
        #expect(plans.assignment(for: task.id) == PlanDay(date: testNow(), calendar: testCalendar()))
        let githubID = TaskID(source: .github, rawValue: "42")
        let sameTitle = makeTask("APP-42", source: .local)
        let titleEvent = searchEvent("APP-42", start: testNow())
        #expect(resolveLinks(events: [titleEvent], tasks: [sameTitle], manual: [:]).first?.taskID == sameTitle.id)
        for candidates in [[task, sameTitle], [sameTitle, task]] {
            #expect(resolveLinks(events: [titleEvent], tasks: candidates, manual: [:]).isEmpty)
            #expect(resolveLinks(events: [titleEvent], tasks: candidates, manual: [titleEvent.id: sameTitle.id]).first?.taskID == sameTitle.id)
        }
        #expect(resolveLinks(events: [titleEvent], tasks: [task], manual: [:]).first?.taskID == task.id)
        #expect(resolveLinks(events: [titleEvent], tasks: [task], manual: [titleEvent.id: githubID]).first?.taskID == githubID)
        #expect(resolveLinks(events: [block], tasks: [], manual: [block.id: githubID]).first?.taskID == task.id)
        let writes = await network.writes()
        #expect(writes.isEmpty)
    }
}
#endif
