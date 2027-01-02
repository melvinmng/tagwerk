import Foundation
import SwiftData
import TagwerkCore

struct LearningFolder: Codable {
    var version = 1
    var paused = false
}

extension NoteStore {
    func setLearningFolder(_ id: UUID, paused: Bool?) throws {
        let items = try context.fetch(FetchDescriptor<NoteFolderRecord>())
        let byID = Dictionary(grouping: items, by: \.id)
        var next: UUID? = id
        var visited = Set<UUID>()
        while let current = next {
            guard visited.insert(current).inserted, let matches = byID[current], matches.count == 1,
                  let item = matches.first, item.roleRaw == nil else { throw RecallStore.Failure.sourceUnavailable }
            next = item.parentID
        }
        guard let folder = byID[id]?.first else { throw RecallStore.Failure.sourceUnavailable }
        let previous = folder.learningData
        if let previous {
            guard try JSONDecoder().decode(LearningFolder.self, from: previous).version == 1,
                  let fields = try JSONSerialization.jsonObject(with: previous) as? [String: Any], fields.count == 2
            else { throw RecallStore.Failure.changed }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        folder.learningData = try paused.map { try encoder.encode(LearningFolder(paused: $0)) }
        guard save(affectsHabits: false) else {
            folder.learningData = previous
            throw RecallStore.Failure.changed
        }
    }
}

extension RecallStore {
    func pausedCards(in library: RecallLibrary) throws -> Set<UUID> {
        guard let notes = sources?.notes else { return [] }
        _ = notes.revision
        let folders = notes.folders()
        let roots = try folders.compactMap { folder -> UUID? in
            guard let data = folder.learningData else { return nil }
            let state = try JSONDecoder().decode(LearningFolder.self, from: data)
            guard state.version == 1 else { throw Failure.changed }
            return state.paused ? folder.id : nil
        }
        guard !roots.isEmpty else { return [] }
        let paused = NoteFolderRules.subtreeIDs(of: roots, in: folders.map(\.info))
        let documents = Set(notes.allNotes().filter { $0.folderID.map(paused.contains) == true }.map(\.id))
        let decks = Set(library.decks.filter { $0.folderID.map(paused.contains) == true }.map(\.id))
        return Set(library.cards.compactMap { card in
            if let source = card.source, source.kind == .note {
                return documents.contains(source.id) ? card.id : nil
            }
            return decks.contains(card.deckID) ? card.id : nil
        })
    }

    func tree(in library: RecallLibrary, day: PlanDay) throws -> LearningTree {
        guard let sources, sources.settings.notesModuleEnabled != false else {
            return LearningTree(folders: [], marked: [], paused: [], documents: [], library: library, day: day)
        }
        let notes = sources.notes
        _ = notes.revision
        let folders = notes.folders()
        var marked = Set<UUID>()
        var paused = Set<UUID>()
        for item in folders {
            guard let data = item.learningData else { continue }
            let state = try JSONDecoder().decode(LearningFolder.self, from: data)
            guard state.version == 1 else { throw Failure.changed }
            marked.insert(item.id)
            if state.paused { paused.insert(item.id) }
        }
        let documents = notes.notes().compactMap { note -> LearningTree.Document? in
            guard note.kindRaw == NoteKind.free.rawValue, !note.isLocked, !notes.isPrivate(note),
                  !sources.lock.isConcealed(note, in: notes) else { return nil }
            let metadata = note.learningData.flatMap { try? JSONDecoder().decode(LearningDocument.self, from: $0) }
            let stale = note.learningData != nil && (metadata?.version != 1 || metadata?.digest != CloudSnapshot.digest(Data(note.text.utf8)))
            return .init(id: note.id, title: NoteText.title(note.text), folder: note.folderID,
                         blockIDs: stale ? [] : metadata?.lines.map(\.id) ?? [],
                         enrolled: note.learningData != nil, needsReview: stale)
        }
        return LearningTree(folders: folders.filter { $0.roleRaw == nil || $0.role != nil }.map(\.info),
                            marked: marked, paused: paused, documents: documents, library: library, day: day)
    }

    /// Resolve explicit links only. The note never stores a task title.
    func taskDocuments(in tree: LearningTree) -> [TaskID: Set<UUID>] {
        guard let sources, sources.settings.notesModuleEnabled != false else { return [:] }
        var result: [TaskID: Set<UUID>] = [:]
        for note in sources.notes.notes() {
            let cards = tree.ids(in: .note(note.id))
            guard !cards.isEmpty, let data = note.learningData,
                  let value = try? JSONDecoder().decode(LearningDocument.self, from: data),
                  value.version == 1, let id = value.taskID, !id.rawValue.isEmpty else { continue }
            result[id, default: []].formUnion(cards)
        }
        return result
    }

    /// The dashboard and exam scheduler share exactly the same membership checks.
    func projectedCards(_ scopes: Set<StudyGoalScope>, day: PlanDay,
                        taskAvailable: (TaskID) -> Bool = { _ in false }) throws -> StudyPlan.VisibleCards {
        let library = try library(forWidget: true)
        let tree = try tree(in: library, day: day)
        var taskCards: [TaskID: Set<UUID>]?
        var result: StudyPlan.VisibleCards = [:]
        for scope in scopes {
            let ids: Set<UUID>
            switch scope {
            case .book(let id, let chapterID):
                guard sources?.settings.booksModuleEnabled == true, let book = sources?.books.book(id), book.valid else { continue }
                var anchors: [UUID: RecallSource] = [:]
                for note in sources?.notes.notes() ?? [] {
                    guard let data = note.learningData, let value = try? JSONDecoder().decode(LearningDocument.self, from: data),
                          value.version == 1, let anchor = value.pdfSource, anchor.kind == .book,
                          anchor.id == book.recallID, anchor.page != nil else { continue }
                    anchors[note.id] = anchor
                }
                ids = Set(library.cards.compactMap { card in
                    guard let reference = card.source, tree.all.contains(card.id),
                          let source = reference.kind == .book ? reference : anchors[reference.id],
                          source.id == book.recallID else { return nil }
                    if let chapterID {
                        guard let page = source.page, page <= book.last,
                              book.chapters.last(where: { $0.start <= page })?.id == chapterID else { return nil }
                    }
                    return card.id
                })
            case .task(let id):
                guard taskAvailable(id) else { continue }
                if taskCards == nil { taskCards = taskDocuments(in: tree) }
                ids = taskCards?[id] ?? []
            default: ids = tree.ids(in: scope)
            }
            result[scope] = ids.sorted().compactMap { id in
                guard let card = library.card(id: id) else { return nil }
                if card.learning?.scheduler == .fsrs6 {
                    return StudyPlan.Card(id: id, fsrsState: card.fsrsState,
                                          lastReviewDay: card.schedule?.lastReviewDay, retention: card.retention)
                }
                return StudyPlan.Card(id: id, schedule: card.schedule)
            }
        }
        return result
    }
}
