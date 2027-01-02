import Foundation
import TagwerkCore

/// Each card has one location in the outline. Its deck remains an independent filter.
struct LearningTree {
    struct Document {
        let id: UUID
        let title: String
        let folder: UUID?
        var blockIDs: [UUID] = []
        var enrolled = true
        var needsReview = false
    }

    struct Count {
        var total = 0
        var due = 0
        var studied = 0
        var seconds = 0
        var minutes: Int { (seconds + 59) / 60 }

        mutating func add(_ other: Count) {
            total += other.total
            due += other.due
            studied += other.studied
            seconds += other.seconds
        }
    }

    struct Activity {
        struct Day: Identifiable {
            let id: PlanDay
            let count: Int
        }
        let week: [Day]
        let streak: Int
    }

    private var studiedByDay: [PlanDay: Int] = [:]

    func activity(through today: PlanDay, calendar: Calendar) -> Activity? {
        guard !studiedByDay.isEmpty else { return nil }
        let week = (-6...0).map { offset in
            let day = today.adding(days: offset, calendar: calendar)
            return Activity.Day(id: day, count: studiedByDay[day, default: 0])
        }
        var day = studiedByDay[today] == nil ? today.adding(days: -1, calendar: calendar) : today
        var streak = 0
        while studiedByDay[day] != nil {
            streak += 1
            let previous = day.adding(days: -1, calendar: calendar)
            guard previous < day else { break }
            day = previous
        }
        return Activity(week: week, streak: streak)
    }

    struct Row: Identifiable {
        let scope: StudyGoalScope
        let title: String
        let depth: Int
        let count: Count
        var needsReview = false
        var id: StudyGoalScope { scope }
    }

    private struct Branch {
        let id: UUID
        let name: String
        let depth: Int
        let paused: Bool
        let enrolled: Bool
        var end: Int
    }

    private var branches: [Branch] = []
    private var offsets: [UUID: Int] = [:]
    private var documents: [UUID?: [Document]] = [:]
    private var folderDecks: [UUID: [RecallDeck]] = [:]
    private(set) var groupedDecks = Set<UUID>()
    private var counts: [StudyGoalScope: Count] = [:]
    private var direct: [StudyGoalScope: Set<UUID>] = [:]
    private(set) var summary = Count()
    private(set) var all = Set<UUID>()
    private(set) var pausedRows: [Row] = []

    init(folders: [NoteFolderInfo], marked: Set<UUID>, paused: Set<UUID>,
         documents input: [Document], library: RecallLibrary, day: PlanDay) {
        let unique = Dictionary(grouping: folders, by: \.id)
        for node in NoteFolderRules.tree(folders).flatMap(\.flattened) {
            let item = node.folder
            guard item.role == nil, unique[item.id]?.count == 1 else { continue }
            let parent = item.parentID.flatMap { offsets[$0] }.map { branches[$0] }
            guard item.parentID == nil || parent != nil else { continue }
            let isPaused = paused.contains(item.id) || parent?.paused == true
            let enrolled = marked.contains(item.id) || parent?.enrolled == true
            if isPaused && parent?.paused != true {
                pausedRows.append(Row(scope: .folder(item.id), title: item.name, depth: 0, count: Count()))
            }
            offsets[item.id] = branches.count
            branches.append(Branch(id: item.id, name: item.name, depth: node.depth - 1, paused: isPaused,
                                   enrolled: enrolled, end: branches.count + 1))
        }
        let notes = Dictionary(grouping: input, by: \.id)
        let decks = Dictionary(uniqueKeysWithValues: library.decks.map { ($0.id, $0) })
        for card in library.cards where !card.suspended {
            var folder = decks[card.deckID]?.folderID
            let noteID = card.source.flatMap { $0.kind == .note ? $0.id : nil }
            if let noteID {
                guard let matches = notes[noteID], matches.count == 1, let note = matches.first else { continue }
                folder = note.folder
            }
            if let folder {
                guard let index = offsets[folder], !branches[index].paused else { continue }
            }
            var count = Count(total: 1)
            if card.isDue(on: day) {
                count.due = 1
                count.seconds = card.reviews.isEmpty ? 45 : 20
            }
            // Reviews are chronological. Relearning the same card today counts once.
            var last: PlanDay?
            for event in card.reviews where event.day <= day && event.day != last {
                last = event.day
                studiedByDay[event.day, default: 0] += 1
            }
            if last == day { count.studied = 1 }
            summary.add(count)
            all.insert(card.id)
            var scopes: [StudyGoalScope] = [.deck(card.deckID)]
            if let noteID { scopes.append(.note(noteID)) }
            if let folder { scopes.append(.folder(folder)) }
            for scope in scopes {
                counts[scope, default: Count()].add(count)
                direct[scope, default: []].insert(card.id)
            }
        }
        // A mixed deck is an independent filter. Its note cards already appear at their
        // actual document locations and must not inflate a second row in the same folder.
        let linked = Set(library.cards.compactMap { $0.source?.kind == .note ? $0.deckID : nil })
        let manual = Set(library.cards.compactMap { $0.learning?.prompt == nil ? $0.deckID : nil })
        groupedDecks = linked.subtracting(manual)
        for deck in library.decks where !linked.contains(deck.id) {
            guard let folder = deck.folderID, let offset = offsets[folder], !branches[offset].paused else { continue }
            folderDecks[folder, default: []].append(deck)
            groupedDecks.insert(deck.id)
            counts[.folder(folder), default: Count()].add(Count())
        }
        for item in input where notes[item.id]?.count == 1 {
            let branch = item.folder.flatMap { offsets[$0] }.map { branches[$0] }
            guard item.folder == nil || branch?.paused == false else { continue }
            if item.enrolled || branch?.enrolled == true || counts[.note(item.id)] != nil {
                documents[item.folder, default: []].append(item)
            }
        }
        for index in branches.indices.reversed() {
            let branch = branches[index]
            guard let parentID = unique[branch.id]?.first?.parentID, let parent = offsets[parentID] else { continue }
            branches[parent].end = max(branches[parent].end, branch.end)
            if let child = counts[.folder(branch.id)] { counts[.folder(parentID), default: Count()].add(child) }
            if branch.enrolled || counts[.folder(branch.id)] != nil || documents[branch.id] != nil {
                counts[.folder(parentID), default: Count()].add(Count())
            }
        }
    }

    func ids(in scope: StudyGoalScope) -> Set<UUID> {
        guard case .folder(let id) = scope, let index = offsets[id] else { return direct[scope] ?? [] }
        var result = Set<UUID>()
        for item in branches[index..<branches[index].end] {
            if let values = direct[.folder(item.id)] { result.formUnion(values) }
        }
        return result
    }

    /// Match the visible tree, then line order inside each document. Keep stable library
    /// order for directions on one line and for manual cards without a line anchor.
    func orderedIDs(in scope: StudyGoalScope, library: RecallLibrary) -> [UUID] {
        let eligible = ids(in: scope)
        let rows = rows(collapsed: [])
        let ranks = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.element.scope, $0.offset) })
        var blocks: [UUID: [UUID: Int]] = [:]
        for group in documents.values {
            for note in group where !note.blockIDs.isEmpty {
                blocks[note.id] = Dictionary(note.blockIDs.enumerated().map { ($0.element, $0.offset) },
                                              uniquingKeysWith: { first, _ in first })
            }
        }
        let folders = Dictionary(uniqueKeysWithValues: library.decks.map { ($0.id, $0.folderID) })
        var keys: [(row: Int, line: Int, index: Int, id: UUID)] = []
        for (index, card) in library.cards.enumerated() where eligible.contains(card.id) {
            var rank = Int.max
            var line = Int.max
            if let source = card.source, source.kind == .note {
                rank = ranks[.note(source.id)] ?? .max
                if let block = card.learning?.prompt?.blockID { line = blocks[source.id]?[block] ?? .max }
            } else if let folder = folders[card.deckID] ?? nil {
                rank = ranks[.deck(card.deckID)] ?? ranks[.folder(folder)] ?? .max
            }
            keys.append((rank, line, index, card.id))
        }
        return keys.sorted { ($0.row, $0.line, $0.index) < ($1.row, $1.line, $1.index) }.map(\.id)
    }

    func rows(collapsed: Set<UUID>) -> [Row] {
        var rows: [Row] = []
        func appendNotes(_ id: UUID?, depth: Int) {
            for note in documents[id] ?? [] {
                rows.append(Row(scope: .note(note.id), title: note.title, depth: depth,
                                count: counts[.note(note.id)] ?? Count(), needsReview: note.needsReview))
            }
        }
        appendNotes(nil, depth: 0)
        var index = 0
        while index < branches.count {
            let item = branches[index]
            if item.paused { index = item.end; continue }
            if item.enrolled || counts[.folder(item.id)] != nil || documents[item.id] != nil {
                rows.append(Row(scope: .folder(item.id), title: item.name, depth: item.depth,
                                count: counts[.folder(item.id)] ?? Count()))
                if collapsed.contains(item.id) { index = item.end; continue }
                appendNotes(item.id, depth: item.depth + 1)
                for deck in folderDecks[item.id] ?? [] {
                    rows.append(Row(scope: .deck(deck.id), title: deck.name, depth: item.depth + 1,
                                    count: counts[.deck(deck.id)] ?? Count()))
                }
            }
            index += 1
        }
        return rows
    }
}
