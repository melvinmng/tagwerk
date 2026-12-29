import Foundation
import GitHubKit
import RemindersKit
import SwiftData
import TagwerkCore

extension ProjectProgressSources {
    /// How far back completed reminders are read. EventKit has no count, and a list with years of completed reminders would take long.
    static let reminderHistoryYears = 5

    /// The real sources: GitHub through the signed-in account, Reminders through EventKit, local tasks from the store.
    @MainActor
    static func live(taskList: TaskListModel, settings: AppSettings, reminderStore: any ReminderStore, gitHub: GitHubTaskProvider,
                     estimates: any EstimateStore, time: ProjectTimeReader, activity: @escaping @MainActor () -> [TaskActivityEntry],
                     context: ModelContext, recordActivity: @escaping @MainActor ([TaskActivityEntry]) -> Void,
                     now: @escaping () -> Date = Date.init) -> ProjectProgressSources {
        ProjectProgressSources(
            catalog: {
                var catalog = ProjectCatalog()
                if taskList.provider(for: .github) != nil {
                    catalog.gitHubConnected = true
                    let chosen = settings.selectedProjectIDs.map(Set.init)
                    // The creation catalog only lists owned projects. Use the complete live
                    // directory once available, including shared boards and access removals.
                    let projects: [ProjectInfo]
                    if taskList.sourceStates[.github] == .noAccess {
                        projects = []
                    } else if gitHub.login != nil {
                        projects = gitHub.projects
                    } else {
                        let owned = (await gitHub.catalog(maxAge: AppEnvironment.catalogMaxAge))?.projects ?? []
                        let ownedIDs = Set(owned.map(\.id))
                        projects = gitHub.login == nil ? owned + gitHub.projects.filter { !ownedIDs.contains($0.id) } : gitHub.projects
                    }
                    catalog.references += projects.filter { chosen?.contains($0.id) ?? true }.map {
                        ProjectProgressReference(kind: .gitHubProject, id: $0.id, title: $0.title)
                    }
                    // Repositories of the issues the user has: the whole list of repositories would be hundreds of rows.
                    var seen = Set<String>()
                    for item in taskList.items where item.id.source == .github && seen.insert(item.container.id).inserted {
                        catalog.references.append(ProjectProgressReference(kind: .gitHubRepository, id: item.container.id,
                                                                           title: item.container.name))
                    }
                }
                if reminderStore.accessState == .fullAccess {
                    catalog.remindersAccess = true
                    let chosen = settings.selectedReminderListIDs.map(Set.init)
                    for list in reminderStore.lists() where list.id != settings.shoppingListID && (chosen?.contains(list.id) ?? true) {
                        catalog.references.append(ProjectProgressReference(kind: .remindersList, id: list.id, title: list.title))
                    }
                }
                if ((try? context.fetchCount(FetchDescriptor<LocalTask>())) ?? 0) > 0 {
                    catalog.references.append(.local(title: LocalTaskProvider.container.name))
                }
                return catalog
            },
            facts: { reference in
                switch reference.kind {
                case .jira: throw ProjectLoadFailure.jira(.expired)
                case .gitHubProject, .gitHubRepository:
                    guard taskList.provider(for: .github) != nil else { throw ProjectLoadFailure.notConnected }
                    let keys = Set(taskList.items.filter { $0.id.source == .github }.map(\.id.key))
                    do {
                        if reference.kind == .gitHubProject {
                            // The items and the layout of the board come together: when one fails, the load fails and the older state stays.
                            async let items = gitHub.api.projectItems(projectID: reference.id)
                            async let config = gitHub.api.projectBoardConfig(projectID: reference.id)
                            let (result, boardConfig) = try await (items, config)
                            let priorityOptionIDs = ProjectFactsMapping.priorityOptionIDs(boardConfig)
                            return ProjectFactsLoad(
                                facts: result.items.map {
                                    ProjectFactsMapping.fact($0, loadedTaskKeys: keys, priorityOptionIDs: priorityOptionIDs)
                                },
                                isTruncated: result.isTruncated, fetchedAt: now(), layout: ProjectFactsMapping.layout(boardConfig))
                        }
                        let result = try await gitHub.api.repositoryIssues(reference.id)
                        // A repository has no status: it shows open and completed issues and takes no moves.
                        return ProjectFactsLoad(facts: result.items.map { ProjectFactsMapping.fact($0, loadedTaskKeys: keys) },
                                                isTruncated: result.isTruncated, fetchedAt: now(),
                                                layout: ProjectFactsMapping.completionLayout(for: .gitHubRepository, canMove: false))
                    } catch {
                        throw ProjectFactsMapping.failure(error)
                    }
                case .remindersList:
                    guard reminderStore.accessState == .fullAccess else { throw ProjectLoadFailure.noAccess }
                    let start = Calendar.tagwerk.date(byAdding: .year, value: -reminderHistoryYears, to: now()) ?? .distantPast
                    let interval = DateInterval(start: start, end: now().addingTimeInterval(60))
                    let open = await reminderStore.openReminders(in: [reference.id])
                    let completed = await reminderStore.completedReminders(in: interval, listIDs: [reference.id])
                    guard reminderStore.accessState == .fullAccess else { throw ProjectLoadFailure.noAccess }
                    let records = open + completed
                    let durations = estimates.minutes(for: Set(records.map(\.id)))
                    let facts = records.map { ProjectFactsMapping.fact($0, estimateMinutes: durations[$0.id]) }
                    return ProjectFactsLoad(facts: facts, fetchedAt: now(),
                                            layout: ProjectFactsMapping.completionLayout(for: .remindersList, canMove: true))
                case .local:
                    let tasks = (try? context.fetch(FetchDescriptor<LocalTask>())) ?? []
                    return ProjectFactsLoad(facts: tasks.map(ProjectFactsMapping.fact), fetchedAt: now(),
                                            layout: ProjectFactsMapping.completionLayout(for: .local, canMove: true))
                }
            },
            time: { taskKeys, range in time.inputs(taskKeys: taskKeys, range: range) },
            activity: activity,
            move: { reference, move, layout in
                guard let route = move.route(reference: reference, layout: layout) else { throw ProjectMoveFailure.notAllowed }
                switch route {
                case .jira: throw ProjectMoveFailure.notAllowed
                case .gitHubItem(let itemMove):
                    do {
                        try await gitHub.moveProjectItem(itemMove)
                    } catch {
                        throw ProjectMoveFailure(error)
                    }
                    recordActivity(move.activityEntries(reference: reference, layout: layout, at: now()))
                    // The list of tasks shows the issues assigned to the user; it follows the move without the board waiting for it.
                    if let login = gitHub.login, move.fact.assignees.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
                        Task { await taskList.reload(only: [.github]) }
                    }
                case .complete(let id):
                    _ = taskList.takeLastError()  // an older message is not the reason of this move
                    // A repeating task advances to its next occurrence. The write result covers both kinds of completion.
                    guard await taskList.complete(id)?.id == id else {
                        throw ProjectMoveFailure.other(taskList.takeLastError())
                    }
                    _ = taskList.takeLastError()
                case .reopen(let id):
                    guard let provider = taskList.provider(for: id.source) else { throw ProjectMoveFailure.notAllowed }
                    _ = taskList.takeLastError()
                    let item: TaskItem?
                    do {
                        item = try await provider.task(id: id)
                    } catch {
                        throw ProjectMoveFailure(error)
                    }
                    guard let item, await taskList.reopen(item) != nil else { throw ProjectMoveFailure.other(taskList.takeLastError()) }
                    _ = taskList.takeLastError()
                }
            })
    }
}
