import Foundation

/// Kind filter of the search sheet.
public enum SearchFilter: Sendable, CaseIterable {
    case all, events, tasks
}

/// Sections of the result list. The declaration order is the display order.
public enum SearchSectionKind: Sendable, Hashable, CaseIterable {
    case upcomingEvents, openTasks, completedTasks, online, pastEvents, books, notes, friends, shopping, githubTargets, settings
}

/// State of a GitHub issue found online; the first applicable one is shown.
public enum OnlineIssueMarker: Sendable, Equatable {
    case closed, unassigned, assignedToOthers, noProject
}

/// A GitHub issue found by the online search. Read-only.
public struct OnlineIssue: Sendable, Hashable, Identifiable {
    public let id: String
    public let number: Int
    public let title: String
    public let repository: String
    public let url: URL
    public let updatedAt: Date
    public let marker: OnlineIssueMarker?
    /// GitHub logins assigned to the issue.
    public let assignees: [String]

    public init(id: String, number: Int, title: String, repository: String, url: URL, updatedAt: Date, marker: OnlineIssueMarker?,
                assignees: [String] = []) {
        self.id = id
        self.number = number
        self.title = title
        self.repository = repository
        self.url = url
        self.updatedAt = updatedAt
        self.marker = marker
        self.assignees = assignees
    }
}

/// A note as the search sees it.
public struct NoteSearchItem: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let text: String
    public let kindLabel: String
    public let updatedAt: Date
    /// "YYYY-MM-DD" of a morning or evening note; `nil` for the user's own notes.
    public let dayKey: String?
    /// The routine day this hit opens instead of a note: a day of "Tagesstart" that only has gratitude. `nil` for notes.
    public let routineDay: PlanDay?
    /// The note is hidden by the lock: `text` holds the title line only and the row shows no passage (NL4a).
    public let isConcealed: Bool
    /// The text recognised in the scans of the note (the app search only; empty for the assistant, which never gets it, and for a hidden note).
    public let scanText: String

    public init(id: UUID, text: String, kindLabel: String, updatedAt: Date, dayKey: String? = nil, routineDay: PlanDay? = nil,
                isConcealed: Bool = false, scanText: String = "") {
        self.isConcealed = isConcealed
        self.scanText = scanText
        self.id = id
        self.text = text
        self.kindLabel = kindLabel
        self.updatedAt = updatedAt
        self.dayKey = dayKey
        self.routineDay = routineDay
    }
}

/// A friend as the search sees it: the name is the only text that is searched; `detail` is shown in the row and never searched
/// (it must not tell more than the name does, see the design of the friends: no notes, no history in the search).
public struct FriendSearchItem: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let name: String
    /// The line under the name in the row ("Enge Freunde"); empty for none.
    public let detail: String

    public init(id: UUID, name: String, detail: String = "") {
        self.id = id
        self.name = name
        self.detail = detail
    }
}

/// An open shopping item as the search sees it.
public struct ShoppingSearchItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let quantity: String?

    public init(id: String, name: String, quantity: String?) {
        self.id = id
        self.name = name
        self.quantity = quantity
    }
}

/// A hit in the settings as the search sees it: the caller matched it with the index of the settings (titles and keywords), so the
/// search does not filter it again. `pathText` names the pages that lead to it ("Erfassen"), empty for a row of the main list.
public struct SettingsSearchItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let pathText: String

    public init(id: String, title: String, pathText: String) {
        self.id = id
        self.title = title
        self.pathText = pathText
    }
}

/// A GitHub repository or project of the signed-in account as a candidate of the search. The search matches it with the text of the
/// query (`SearchResults.make`); it never asks GitHub, the candidates come from the catalog that is stored on the device.
public struct GitHubTargetSearchItem: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case repository, project }

    public let kind: Kind
    /// "owner/name" of a repository, the node ID of a project: stable across renames of the title and what a detail view needs.
    public let targetID: String
    /// The name of the repository (without the owner) or the title of the project.
    public let title: String
    /// The owner or organisation of a repository, the owners of the repositories linked to a project; empty when unknown.
    public let ownerText: String
    /// Number of a project in its owner's list; `nil` for a repository.
    public let projectNumber: Int?

    public var id: String {
        switch kind {
        case .repository: "repository-\(targetID)"
        case .project: "project-\(targetID)"
        }
    }

    public init(kind: Kind, targetID: String, title: String, ownerText: String, projectNumber: Int? = nil) {
        self.kind = kind
        self.targetID = targetID
        self.title = title
        self.ownerText = ownerText
        self.projectNumber = projectNumber
    }

    /// The texts a query has to find: "owner/name" and the name for a repository, the title for a project, the owners for both.
    var searchTexts: [String] {
        switch kind {
        case .repository: [targetID, title, ownerText]
        case .project: [title, ownerText]
        }
    }
}

/// Local metadata only. A title targets the whole planned range, a chapter its own range.
public struct BookSearchItem: Sendable, Hashable, Identifiable {
    public let bookID: String
    public let bookTitle: String
    public let chapterID: UUID?
    public let title: String
    public let pages: ClosedRange<Int>

    public var id: String { "book-\(bookID)-\(chapterID?.uuidString ?? "title")" }

    public init(bookID: String, bookTitle: String, chapterID: UUID? = nil, chapterTitle: String? = nil,
                pages: ClosedRange<Int>) {
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.chapterID = chapterID
        self.title = chapterTitle ?? bookTitle
        self.pages = pages
    }
}

/// Everything the search filters. Events are already prepared (time blocks dropped, duplicates merged).
public struct SearchInput: Sendable {
    /// `nil`: not loaded yet or no calendar access.
    public var events: [CalendarEvent]?
    public var calendarNames: [String: String]
    public var openTasks: [TaskItem]
    public var completed: [CompletedTask]
    /// `nil`: not searched online for the current query.
    public var online: [OnlineIssue]?
    /// Local library order, with the whole book before its chapters.
    public var books: [BookSearchItem]
    /// Any order; the results sort by `updatedAt`, newest first.
    public var notes: [NoteSearchItem]
    /// Every friend, in the order the rows should show (the app search only; the assistant gets none, see `AppTools+Search`).
    public var friends: [FriendSearchItem]
    /// Already in the order of the shopping page.
    public var shopping: [ShoppingSearchItem]
    /// Hits in the settings, best first.
    public var settings: [SettingsSearchItem]
    /// Every repository and project of the signed-in GitHub account (unfiltered, in catalog order); empty while GitHub is not connected.
    public var githubTargets: [GitHubTargetSearchItem]

    public init(events: [CalendarEvent]? = nil, calendarNames: [String: String] = [:], openTasks: [TaskItem] = [],
                completed: [CompletedTask] = [], online: [OnlineIssue]? = nil, notes: [NoteSearchItem] = [],
                shopping: [ShoppingSearchItem] = [], settings: [SettingsSearchItem] = [],
                githubTargets: [GitHubTargetSearchItem] = [], friends: [FriendSearchItem] = [], books: [BookSearchItem] = []) {
        self.events = events
        self.calendarNames = calendarNames
        self.openTasks = openTasks
        self.completed = completed
        self.online = online
        self.notes = notes
        self.shopping = shopping
        self.friends = friends
        self.books = books
        self.settings = settings
        self.githubTargets = githubTargets
    }
}

public enum SearchRow: Sendable, Identifiable {
    case event(EventRow, SearchMatch)
    case task(TaskItem, SearchMatch)
    case completed(CompletedGroup, SearchMatch)
    case online(OnlineIssue)
    case note(NoteSearchItem, SearchMatch)
    case book(BookSearchItem, SearchMatch)
    case friend(FriendSearchItem, SearchMatch)
    case shopping(ShoppingSearchItem, SearchMatch)
    case setting(SettingsSearchItem)
    case githubTarget(GitHubTargetSearchItem)

    public var id: String {
        switch self {
        case .event(let row, _): "event-\(row.id)"
        case .task(let item, _): "task-\(item.id.source.rawValue)-\(item.id.rawValue)"
        case .completed(let group, _): "completed-\(group.id.source.rawValue)-\(group.id.rawValue)"
        case .online(let issue): "online-\(issue.id)"
        case .note(let note, _): "note-\(note.id.uuidString)"
        case .book(let item, _): item.id
        case .friend(let friend, _): "friend-\(friend.id.uuidString)"
        case .shopping(let item, _): "shopping-\(item.id)"
        case .setting(let item): "setting-\(item.id)"
        case .githubTarget(let item): item.id
        }
    }
}

public struct SearchSection: Sendable, Identifiable {
    public var id: SearchSectionKind { kind }
    public let kind: SearchSectionKind
    public let rows: [SearchRow]
}

/// A sheet-local index of the last input for each source. Value snapshots keep edits, reordered
/// rows and newly concealed content distinct even when the underlying identifiers stay the same.
public struct SearchIndex: Sendable {
    fileprivate struct Documents<Record: Equatable & Sendable>: Sendable {
        private var records: [Record] = []
        private var prepared: [SearchDocument] = []

        mutating func documents(for values: [Record], build: (Record) -> SearchDocument) -> [SearchDocument] {
            if records == values { return prepared }
            var documents: [SearchDocument] = []
            documents.reserveCapacity(values.count)
            for value in values {
                if Task.isCancelled { return [] }
                documents.append(build(value))
            }
            records = values
            prepared = documents
            return documents
        }
    }

    fileprivate var events = Documents<CalendarEvent>()
    fileprivate var calendarNames: [String: String] = [:]
    fileprivate var tasks = Documents<TaskItem>()
    fileprivate var completed = Documents<CompletedTask>()
    fileprivate var notes = Documents<NoteSearchItem>()
    fileprivate var books = Documents<BookSearchItem>()
    fileprivate var friends = Documents<FriendSearchItem>()
    fileprivate var shopping = Documents<ShoppingSearchItem>()

    public init() {}
}

public struct SearchResults: Sendable {
    public static let empty = SearchResults(sections: [])

    /// Sections in display order; empty sections are left out.
    public let sections: [SearchSection]

    /// The order in which a view lays out the kinds of `sections` (and the rows it adds for kinds without hits): the declaration order
    /// of `SearchSectionKind`, except that "Repositories & Projekte" moves to the front when the query names a repository or project
    /// (`promotesGitHubTargets`).
    public let sectionOrder: [SearchSectionKind]

    init(sections: [SearchSection], sectionOrder: [SearchSectionKind] = SearchSectionKind.allCases) {
        self.sections = sections
        self.sectionOrder = sectionOrder
    }

    public var isEmpty: Bool { sections.isEmpty }

    public static func make(query: SearchQuery, filter: SearchFilter, includeCompleted: Bool, input: SearchInput,
                            now: Date, calendar: Calendar) -> SearchResults {
        var index = SearchIndex()
        return make(query: query, filter: filter, includeCompleted: includeCompleted, input: input,
                    now: now, calendar: calendar, index: &index)
    }

    public static func make(query: SearchQuery, filter: SearchFilter, includeCompleted: Bool, input: SearchInput,
                            now: Date, calendar: Calendar, index: inout SearchIndex) -> SearchResults {
        var rowsByKind: [SearchSectionKind: [SearchRow]] = [:]

        if filter != .tasks, let events = input.events {
            if index.calendarNames != input.calendarNames {
                index.calendarNames = input.calendarNames
                index.events = .init()
            }
            let documents = index.events.documents(for: events) {
                SearchDocument(event: $0, calendarName: input.calendarNames[$0.calendarID])
            }
            var matches: [String: SearchMatch] = [:]
            var matching: [CalendarEvent] = []
            for (event, document) in zip(events, documents) {
                guard !Task.isCancelled else { return .empty }
                if let match = query.match(document) {
                    matches[event.id] = match
                    matching.append(event)
                }
            }
            let grouped = EventSeriesGrouping.rows(matching, now: now, calendar: calendar)
            rowsByKind[.upcomingEvents] = grouped.upcoming.compactMap { row in matches[row.event.id].map { .event(row, $0) } }
            rowsByKind[.pastEvents] = grouped.past.compactMap { row in matches[row.event.id].map { .event(row, $0) } }
        }

        if filter != .events {
            var taskMatches: [TaskID: SearchMatch] = [:]
            var matching: [TaskItem] = []
            let documents = index.tasks.documents(for: input.openTasks) { SearchDocument(task: $0) }
            for (task, document) in zip(input.openTasks, documents) {
                guard !Task.isCancelled else { return .empty }
                if let match = query.match(document) {
                    taskMatches[task.id] = match
                    matching.append(task)
                }
            }
            rowsByKind[.openTasks] = sortedTasks(matching, calendar: calendar).compactMap { task in
                taskMatches[task.id].map { .task(task, $0) }
            }

            if includeCompleted {
                var completedMatches: [TaskID: SearchMatch] = [:]
                var matchingCompleted: [CompletedTask] = []
                let documents = index.completed.documents(for: input.completed) { SearchDocument(task: $0.item) }
                for (task, document) in zip(input.completed, documents) {
                    guard !Task.isCancelled else { return .empty }
                    if let match = query.match(document) {
                        completedMatches[task.id] = match
                        matchingCompleted.append(task)
                    }
                }
                rowsByKind[.completedTasks] = CompletedGrouping.groups(matchingCompleted).compactMap { group in
                    completedMatches[group.latest.id].map { .completed(group, $0) }
                }
            }

            rowsByKind[.online] = input.online?.map { .online($0) }
        }

        if filter == .all {
            let documents = index.notes.documents(for: input.notes) {
                SearchDocument(noteText: $0.text, kindLabel: $0.kindLabel, scanText: $0.scanText)
            }
            var notes: [(note: NoteSearchItem, match: SearchMatch)] = []
            for (note, document) in zip(input.notes, documents) {
                guard !Task.isCancelled else { return .empty }
                if let match = query.match(document) { notes.append((note, match)) }
            }
            notes.sort {
                if $0.note.updatedAt != $1.note.updatedAt { return $0.note.updatedAt > $1.note.updatedAt }
                return $0.note.id.uuidString > $1.note.id.uuidString
            }
            rowsByKind[.notes] = notes.map { .note($0.note, $0.match) }

            let titles = index.books.documents(for: input.books) { SearchDocument(bookTitle: $0.title) }
            for (item, document) in zip(input.books, titles) {
                guard !Task.isCancelled else { return .empty }
                if let match = query.match(document) { rowsByKind[.books, default: []].append(.book(item, match)) }
            }

            // Only the name is searched, never a note or an entry of the history.
            let names = index.friends.documents(for: input.friends) { SearchDocument(friendName: $0.name) }
            for (friend, document) in zip(input.friends, names) {
                guard !Task.isCancelled else { return .empty }
                if let match = query.match(document) { rowsByKind[.friends, default: []].append(.friend(friend, match)) }
            }
            let products = index.shopping.documents(for: input.shopping) { SearchDocument(shoppingName: $0.name, quantity: $0.quantity) }
            for (item, document) in zip(input.shopping, products) {
                guard !Task.isCancelled else { return .empty }
                if let match = query.match(document) { rowsByKind[.shopping, default: []].append(.shopping(item, match)) }
            }
        }

        if filter == .all {
            // Repositories before projects; within both, hits that start every word of the query come first (as in the pickers).
            let candidates = input.githubTargets.filter { $0.kind == .repository } + input.githubTargets.filter { $0.kind == .project }
            rowsByKind[.githubTargets] = ChoiceFilter.matching(candidates, query: query.text, text: \.searchTexts).map { .githubTarget($0) }
            rowsByKind[.settings] = input.settings.map { .setting($0) }
        }

        var order = SearchSectionKind.allCases
        let githubMatches = (rowsByKind[.githubTargets] ?? []).compactMap { row -> GitHubTargetSearchItem? in
            if case .githubTarget(let item) = row { item } else { nil }
        }
        if promotesGitHubTargets(query: query.text, matches: githubMatches) {
            order.removeAll { $0 == .githubTargets }
            order.insert(.githubTargets, at: 0)
        }
        let sections = order.compactMap { kind -> SearchSection? in
            guard let rows = rowsByKind[kind], !rows.isEmpty else { return nil }
            return SearchSection(kind: kind, rows: rows)
        }
        return SearchResults(sections: sections, sectionOrder: order)
    }
}
