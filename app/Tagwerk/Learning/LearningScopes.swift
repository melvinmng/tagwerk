import Foundation
import SwiftData
import TagwerkCore

struct LearningFolder: Codable {
    var version = 1
    var paused = false
}

extension NoteStore {
    func setLearningFolder(_ id: UUID, paused: Bool?) throws {
        guard let folder = folder(id: id), folder.roleRaw == nil,
              !privateFolderIDs().contains(id) else { throw RecallStore.Failure.sourceUnavailable }
        let previous = folder.learningData
        if let previous {
            guard try JSONDecoder().decode(LearningFolder.self, from: previous).version == 1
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
            return .init(id: note.id, title: NoteText.title(note.text), folder: note.folderID,
                         enrolled: note.learningData != nil)
        }
        return LearningTree(folders: folders.filter { $0.roleRaw == nil || $0.role != nil }.map(\.info),
                            marked: marked, paused: paused, documents: documents, library: library, day: day)
    }

    /// The dashboard and exam scheduler share exactly the same membership checks.
    func projectedCards(_ scopes: Set<StudyGoalScope>, day: PlanDay) throws -> StudyPlan.VisibleCards {
        let library = try library(forWidget: true)
        let tree = try tree(in: library, day: day)
        var result: StudyPlan.VisibleCards = [:]
        for scope in scopes {
            let ids: Set<UUID>
            switch scope {
            case .book(let id, let chapterID):
                guard let book = sources?.books.book(id), book.valid else { continue }
                ids = Set(library.cards.compactMap { card in
                    guard let source = card.source, source.kind == .book, source.id == book.recallID,
                          tree.all.contains(card.id) else { return nil }
                    if let chapterID {
                        guard let page = source.page, page <= book.last,
                              book.chapters.last(where: { $0.start <= page })?.id == chapterID else { return nil }
                    }
                    return card.id
                })
            case .task: continue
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
