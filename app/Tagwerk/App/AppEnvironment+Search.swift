import Foundation
import GitHubKit
import RemindersKit
import TagwerkCore

extension AppEnvironment {
    // MARK: Search

    /// Opens the search sheet with a fresh model; the previous one is closed.
    func openSearch() {
        activeSearch?.close()
        activeSearch = makeSearchModel()
        isSearchPresented = true
    }

    /// Closes the sheet and stops the model; what it loaded is dropped.
    func closeSearch() {
        isSearchPresented = false
        activeSearch?.close()
    }

    /// Folder names by id, the label of a note in a folder.
    static func folderNames(_ notes: NoteStore) -> [UUID: String] {
        Dictionary(notes.folders().map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// The friends of the app search: the name and the name of the circle, in alphabetical order. Only the search sheet reads them;
    /// the assistant builds its own sources (`AppTools+Search`) and gets no friends.
    static func searchFriendsSource(store: FriendsStore) -> @MainActor () -> [FriendSearchItem] {
        let cache = RevisionCache<Int, [FriendSearchItem]>(context: store.context)
        return {
            cache.value(for: store.revision) {
                store.friends()
                    .sorted { $0.sortName.localizedStandardCompare($1.sortName) == .orderedAscending }
                    .map { FriendSearchItem(id: $0.id, name: $0.displayName, detail: FriendText.circleName($0.circle)) }
            }
        }
    }

    /// Open items of a list that is set up; completed ones stay out (spec F7). Shared by the search sheet and the assistant.
    static func searchShoppingSource(shopping: ShoppingModel) -> @MainActor () -> [ShoppingSearchItem] {
        {
            guard shopping.state == .ready else { return [] }
            return shopping.openItems.map { ShoppingSearchItem(id: $0.id, name: $0.name, quantity: $0.quantity) }
        }
    }

    /// The online issue search of the search sheet and the assistant; reads the GitHub provider when it runs, so a
    /// sign-in after the start counts. Throws `IssueSearchError.signedOut` without one.
    static func searchOnlineSource(taskList: TaskListModel) -> @MainActor (String) async throws -> [OnlineIssue] {
        { [weak taskList] text in
            guard let taskList, let gitHub = taskList.provider(for: .github) as? GitHubTaskProvider else {
                throw IssueSearchError.signedOut
            }
            // Issues that are among the tasks already stay out; the search adds closed and unassigned ones.
            let loaded = Set(taskList.items.filter { $0.id.source == .github }.map(\.id.rawValue))
            return try await gitHub.searchOnline(text, excluding: loaded)
        }
    }

    /// A note as the search sees it. The search reads the plain text only: no Markdown, no HTML, no attachment references.
    /// `gratitude` is the gratitude of the day of a morning note; the app search appends it to the text, the assistant never gets it.
    /// A hidden note (`isConcealed`: protected and not unlocked) carries its title line only, and no gratitude and no scan text, so the
    /// search finds it by its title and nothing of the note stays in the search model (NL4a).
    /// `scanText` is the text recognised in the scans of the note; the app search passes it, the assistant never does.
    static func searchItem(for note: NoteRecord, folderNames: [UUID: String], gratitude: [String] = [], scanText: String = "",
                           isConcealed: Bool = false) -> NoteSearchItem {
        let folderName = note.kind == .free ? note.folderID.flatMap { folderNames[$0] } : nil
        let text = isConcealed ? NoteText.title(note.text)
            : ([MarkdownText.plainText(note.text)] + gratitude).joined(separator: "\n")
        return NoteSearchItem(id: note.id, text: text, kindLabel: folderName ?? kindLabel(of: note.kind),
                              updatedAt: note.updatedAt, dayKey: note.kind == .free || note.kind == .bibleStudy ? nil : note.dayKey,
                              isConcealed: isConcealed, scanText: isConcealed ? "" : scanText)
    }

    /// The notes the assistant's `search` may read: only what `NoteToolAccess` shows, never the gratitude of a day.
    static func assistantSearchNotes(store: NoteStore) -> [NoteSearchItem] {
        let access = NoteToolAccess(store: store)
        let folderNames = folderNames(store)
        return access.visibleNotes().map { searchItem(for: $0, folderNames: folderNames) }
    }

    /// What the app search reads (not the assistant): the live notes, the gratitude of a day with a morning note appended to that
    /// note's text, and every day that only has gratitude as an item of its own. `scanTexts` gives the text recognised in the
    /// scans of a note (by note ID); the search finds a scan by it.
    static func appSearchNotes(live: [NoteRecord], folderNames: [UUID: String], gratitudeDays: [PlanDay: [String]],
                               calendar: Calendar, scanTexts: [UUID: String] = [:],
                               isConcealed: (NoteRecord) -> Bool = { _ in false }) -> [NoteSearchItem] {
        var morningDays = Set<PlanDay>()
        var items = live.map { note -> NoteSearchItem in
            var gratitude: [String] = []
            let concealed = isConcealed(note)
            if note.kind == .morning, let day = note.dayKey.flatMap(NoteDayKey.day) {
                morningDays.insert(day)
                gratitude = concealed ? [] : gratitudeDays[day] ?? []
            }
            return searchItem(for: note, folderNames: folderNames, gratitude: gratitude, scanText: scanTexts[note.id] ?? "",
                              isConcealed: concealed)
        }
        items += gratitudeSearchItems(gratitudeDays: gratitudeDays, morningNoteDays: morningDays, calendar: calendar)
        return items
    }

    /// The text recognised in the scans of each note that has any, by note ID.
    static func scanTexts(of notes: [NoteRecord], attachments: NoteAttachmentStore?,
                          isConcealed: (NoteRecord) -> Bool = { _ in false }) -> [UUID: String] {
        guard let attachments else { return [:] }
        let index = attachments.index()
        return notes.reduce(into: [:]) { result, note in
            guard !isConcealed(note) else { return }
            let text = NoteAttachmentStore.scanText(text: note.text, index: index)
            if !text.isEmpty { result[note.id] = text }
        }
    }

    /// The days that only have gratitude, one search item each: "Dankbar für: A · B", labelled "Tagesstart", with an id derived
    /// from the day so it stays the same between two searches. Days with a morning note are left out (their gratitude is part of
    /// the note's item). Only the app search uses these items.
    static func gratitudeSearchItems(gratitudeDays: [PlanDay: [String]], morningNoteDays: Set<PlanDay>,
                                     calendar: Calendar) -> [NoteSearchItem] {
        gratitudeDays.filter { !morningNoteDays.contains($0.key) && !$0.value.isEmpty }
            .sorted { $0.key > $1.key }
            .map { day, entries in
                NoteSearchItem(id: gratitudeItemID(for: day), text: NotesListView.gratitudeLine(entries),
                               kindLabel: kindLabel(of: .morning), updatedAt: day.startDate(in: calendar), dayKey: day.dayKey,
                               routineDay: day)
            }
    }

    /// A fixed prefix plus year, month and day: the same day always gives the same id.
    static func gratitudeItemID(for day: PlanDay) -> UUID {
        let year = UInt16(clamping: day.year)
        return UUID(uuid: (0x54, 0x57, 0x47, 0x52, 0x41, 0x54, 0x49, 0x54, UInt8(year >> 8), UInt8(year & 0xFF),
                           UInt8(clamping: day.month), UInt8(clamping: day.day), 0, 0, 0, 0))
    }

    /// "Tagesstart" of the day in "Aufgaben": the page of a day that only has gratitude, on top of the folder.
    func showMorningDay(_ day: PlanDay) {
        guard let folder = notes.folder(role: .morningRoutine) else { return }
        pluginPath = [.notes, .notesFolder(.folder(folder.id)), .morningDay(day)]
        requestedTab = 4
    }

    /// Name of a note's kind in a search row.
    static func kindLabel(of kind: NoteKind) -> String {
        switch kind {
        case .free: String(localized: "Notiz")
        case .morning: String(localized: "Tagesstart")
        case .evening: String(localized: "Tagesabschluss")
        case .dream: String(localized: "Dream Log")
        case .journal: String(localized: "Tagebuch")
        case .bibleStudy: String(localized: "Bible Study")
        }
    }

    /// Events for the search sheet and the assistant: the calendars "Planen" reads, fetched off the main thread,
    /// time blocks dropped, duplicates merged like in "Planen". `nil` without calendar access.
    static func searchEventSource(searcher: any EventSearching, store: any ReminderStore, planning: PlanningModel,
                                          settings: AppSettings) -> @MainActor (DateInterval) async -> [CalendarEvent]? {
        { interval in
            guard store.calendarAccessState == .fullAccess else { return nil }
            let selected = planning.readableCalendarIDs()
            let raw = await searcher.events(in: interval, calendarIDs: selected)
            guard store.calendarAccessState == .fullAccess else { return nil }
            let current = planning.readableCalendarIDs()
            let visible = current == selected ? raw : raw.filter { current?.contains($0.calendarID) ?? true }
            return SearchEvents.prepare(visible, planCalendarID: settings.planCalendarID, merge: settings.mergeDuplicateEvents)
        }
    }

    static func searchCalendarNames(planning: PlanningModel) -> @MainActor () -> [String: String] {
        { Dictionary(planning.eventCalendars.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }) }
    }

    /// Completed reminders of the last 12 months plus all completed local tasks.
    static func searchCompletedSource(reminders: RemindersTaskProvider, taskList: TaskListModel) -> @MainActor () async -> [CompletedTask] {
        {
            let now = Date.now
            let start = Calendar.tagwerk.date(byAdding: .month, value: -12, to: now) ?? now
            // The end lies slightly ahead, so a reminder completed this very moment is not cut off.
            let interval = DateInterval(start: start, end: now.addingTimeInterval(60))
            let local = (taskList.provider(for: .local) as? LocalTaskProvider)?.completedTasks() ?? []
            return await reminders.completedTasks(in: interval) + local
        }
    }

    /// Wires a search model to the app's sources. Tasks are read from the loaded list, events through the
    /// search reader in the calendars "Planen" reads, completed reminders of the last 12 months and all
    /// completed local tasks on demand.
    private struct NoteSearchCacheKey: Equatable {
        var notesRevision: Int
        var attachmentsRevision: Int
        var routinesRevision: Int
        var isUnlocked: Bool
        var isEnabled: Bool
        var locksPrivateFolders: Bool
        var canAuthenticate: Bool
        var calendarID: Calendar.Identifier
        var timeZoneID: String
        var notesModule: Bool
        var journalModule: Bool
        var bibleStudyModule: Bool
        var shoppingModule: Bool
    }

    func makeSearchModel() -> SearchModel {
        let planning = self.planning
        let taskList = self.taskList
        let settings = self.settings
        let reminderStore = self.reminderStore
        let searcher = self.eventSearcher
        let reminders = self.remindersProvider
        let searchOnline = isGitHubActive ? Self.searchOnlineSource(taskList: taskList) : nil
        let account = gitHub.account
        var githubTargets = isGitHubActive ? GitHubTargetSearch.source(provider: gitHub, hasCredentials: { [gitHubSession] in
            try await gitHubSession.tokens.hasCredentials()
        }) : nil
        // UI tests have no GitHub account: with `-TagwerkUITestGitHubCatalog` the search finds invented repositories and projects.
        let testCatalog = UITestMode.githubCatalog
        if let testCatalog { githubTargets = { GitHubTargetSearch.items(from: testCatalog) } }
        let notes = self.notes
        let noteLock = self.noteLock
        let routines = self.routines
        let shopping = self.shopping
        var cachedNoteKey: NoteSearchCacheKey?
        var cachedNoteItems: [NoteSearchItem] = []
        let modules = self.modules!
        let library = self.books
        let friends = friendsStore
        let friendItems = Self.searchFriendsSource(store: friends)
        let noteKey: @MainActor () -> NoteSearchCacheKey = {
            let protection = noteLock.protection
            let notesOn = modules.isEnabled(.notes)
            let journalOn = modules.isEnabled(.journal)
            let bibleOn = modules.isEnabled(.bibleStudy)
            let shoppingOn = modules.isEnabled(.shopping)
            return NoteSearchCacheKey(
                notesRevision: notes.revision,
                attachmentsRevision: notes.attachments?.revision ?? 0,
                routinesRevision: routines.revision,
                isUnlocked: noteLock.isUnlocked,
                isEnabled: protection.isEnabled,
                locksPrivateFolders: protection.locksPrivateFolders,
                canAuthenticate: protection.canAuthenticate,
                calendarID: planning.calendar.identifier,
                timeZoneID: planning.calendar.timeZone.identifier,
                notesModule: notesOn,
                journalModule: journalOn,
                bibleStudyModule: bibleOn,
                shoppingModule: shoppingOn
            )
        }
        var sources = SearchSources(
            openTasks: { taskList.items },
            events: Self.searchEventSource(searcher: searcher, store: reminderStore, planning: planning, settings: settings),
            calendarNames: Self.searchCalendarNames(planning: planning),
            completedTasks: Self.searchCompletedSource(reminders: reminders, taskList: taskList),
            deadlineEventIDs: { planning.deadlineEventIDs(among: $0) },
            plannedTaskIDs: { planning.planStore.assignedTaskIDs() },
            books: { modules.isEnabled(.books) ? library.books.flatMap(\.searchItems) : [] },
            notes: {
                let key = noteKey()
                let notesOn = key.notesModule
                let journalOn = key.journalModule
                let bibleOn = key.bibleStudyModule
                let shoppingOn = key.shoppingModule
                if let cachedNoteKey, cachedNoteKey == key {
                    return cachedNoteItems
                }
                // A note in a folder shows the folder name as its label; the trash is not searched. The gratitude of the
                // morning routine is searched here and nowhere else (never by the assistant).
                let folderNames = Self.folderNames(notes)
                // Hidden notes are found by their title only, until the lock is open (NL4a).
                let privateFolderIDs = notes.privateFolderIDs()
                let isConcealed: (NoteRecord) -> Bool = { noteLock.isConcealed($0, privateFolderIDs: privateFolderIDs) }
                let journalFolderID = notes.folder(role: .journal)?.id
                let bibleFolderID = notes.folder(role: .bibleStudy)?.id
                let recipeFolderID = notes.folder(role: .recipes)?.id
                let live = notes.notes().filter { note in
                    if note.kind == .journal || (journalFolderID != nil && note.folderID == journalFolderID) { return journalOn }
                    if note.kind == .bibleStudy || (bibleFolderID != nil && note.folderID == bibleFolderID) { return bibleOn }
                    if recipeFolderID != nil && note.folderID == recipeFolderID { return shoppingOn }
                    return notesOn
                }
                let items = Self.appSearchNotes(
                    live: live,
                    folderNames: folderNames,
                    gratitudeDays: routines.gratitudeDays(),
                    calendar: planning.calendar,
                    scanTexts: Self.scanTexts(of: live, attachments: notes.attachments, isConcealed: isConcealed),
                    isConcealed: isConcealed
                )
                cachedNoteKey = key
                cachedNoteItems = items
                return items
            },
            shopping: { modules.isEnabled(.shopping) ? Self.searchShoppingSource(shopping: shopping)() : [] },
            friends: { modules.isEnabled(.friends) ? friendItems() : [] },
            settings: { SettingsSearchIndex.searchItems(for: $0) },
            githubTargets: githubTargets,
            jira: { [weak taskList] in taskList?.provider(for: .jira) as? JiraTaskProvider },
            searchOnline: searchOnline)
        if testCatalog == nil {
            sources.githubTargetsEnabled = { [weak self] in
                guard let self else { return false }
                return modules.isEnabled(.remote) && isGitHubActive && gitHub.account == account
            }
        }
        sources.forgetNotes = {
            cachedNoteKey = nil
            cachedNoteItems = []
        }
        sources.calendarAccess = { reminderStore.calendarAccessState == .fullAccess }
        sources.remindersAccess = { reminderStore.accessState == .fullAccess }
        sources.selectedCalendars = { planning.readableCalendarIDs() }
        sources.snapshotValidator = {
            let key = noteKey()
            let items = taskList.items
            let friendRevision = friends.revision
            let friendsEnabled = modules.isEnabled(.friends)
            let shoppingState = shopping.state
            let shoppingItems = shopping.openItems
            let calendarAccess = reminderStore.calendarAccessState
            let reminderAccess = reminderStore.accessState
            let calendars = planning.readableCalendarIDs()
            return {
                noteKey() == key && modules.isEnabled(.friends) == friendsEnabled && items == taskList.items && friends.revision == friendRevision
                    && shopping.state == shoppingState && shopping.openItems == shoppingItems
                    && reminderStore.calendarAccessState == calendarAccess && reminderStore.accessState == reminderAccess
                    && planning.readableCalendarIDs() == calendars
            }
        }
        if settings.shoppingListID != nil {
            #if DEBUG && targetEnvironment(simulator)
            var failNextWrite = UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestFailFirstSearchCheckOff")
            #endif
            sources.checkOffShopping = { id in
                #if DEBUG && targetEnvironment(simulator)
                if failNextWrite {
                    failNextWrite = false
                    throw CocoaError(.fileWriteUnknown)
                }
                #endif
                try await shopping.checkOff(id: id)
            }
        }
        return SearchModel(sources: sources, calendar: planning.calendar)
    }

}
