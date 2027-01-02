import Foundation
import Observation
import SwiftData
import TagwerkCore

/// All writes run synchronously on the shared context. A view passes the value it actually displayed.
@MainActor
@Observable
final class RecallStore {
    enum Failure: Error, Equatable {
        case changed
        case sourceUnavailable
    }

    let context: ModelContext
    let sources: RecallSources?
    private(set) var revision = 0

    init(context: ModelContext, sources: RecallSources? = nil) {
        self.context = context
        self.sources = sources
    }

    func noteExternalChange() { revision &+= 1 }

    private func requireEnabled() throws {
        if let sources, !sources.settings.recallModuleEnabled { throw Failure.sourceUnavailable }
    }

    func canDetach(_ source: RecallSource) -> Bool {
        (try? RecallSources.Lookup(sources, exporting: true).target(source)) != nil
    }

    func target(for source: RecallSource) throws -> RecallTarget? {
        try RecallSources.Lookup(sources).target(source)
    }

    /// Missing and concealed sources must not expose linked card text, even via a due count.
    func library(forWidget: Bool = false) throws -> RecallLibrary {
        try requireEnabled()
        _ = revision
        let current = try RecallStorage(context)
        // Even a temporarily unlocked private note must never contribute to a persisted count.
        let lookup = RecallSources.Lookup(sources, exporting: forWidget)
        var hidden = Set<UUID>()
        let paused = try pausedCards(in: current.library)
        for card in current.library.cards {
            if paused.contains(card.id) { hidden.insert(card.id); continue }
            if try !lookup.isCurrent(card) { hidden.insert(card.id) }
        }
        guard !hidden.isEmpty else { return current.library }
        var visible = current.archive
        visible.cards.removeAll { hidden.contains($0.id) }
        return try visible.library()
    }

    func dueCards(on day: PlanDay, deckID: UUID? = nil) throws -> [RecallCard] {
        try library().dueCards(on: day, deckID: deckID)
    }

    private func change<T>(_ edit: (inout RecallArchive, RecallLibrary) throws -> T) throws -> T {
        try requireEnabled()
        let current = try RecallStorage(context)
        var next = current.archive
        let result = try edit(&next, current.library)
        try current.save(next)
        revision &+= 1
        return result
    }

    private func checkDestination(_ folderID: UUID?) throws {
        guard let folderID else { return }
        guard let sources, sources.settings.notesModuleEnabled != false,
              LearningFolders.choices(sources.notes.folders()).contains(where: { $0.id == folderID })
        else { throw Failure.sourceUnavailable }
    }

    @discardableResult
    func createDeck(name: String, folderID: UUID? = nil) throws -> UUID {
        try checkDestination(folderID)
        var incoming = RecallLibrary()
        let id = try incoming.addDeck(name: name, folderID: folderID)
        try insert(incoming)
        return id
    }

    func renameDeck(_ expected: RecallDeck, name: String) throws {
        try updateDeck(expected, name: name, folderID: expected.folderID)
    }

    func updateDeck(_ expected: RecallDeck, name: String, folderID: UUID?) throws {
        if folderID != expected.folderID { try checkDestination(folderID) }
        try change { archive, library in
            guard library.decks.contains(expected),
                  let index = archive.decks.firstIndex(where: { $0.id == expected.id }) else { throw Failure.changed }
            let original = archive.decks[index]
            archive.decks[index] = RecallDeckBackup(id: original.id, position: original.position, name: name,
                                                   folderID: folderID, importBatchID: original.importBatchID)
        }
    }

    /// Compare the entire displayed deck before cascading a deletion to its cards.
    func deleteDeck(_ expected: RecallDeck, cards: [RecallCard]) throws {
        try change { archive, library in
            guard library.decks.contains(expected), library.cards.filter({ $0.deckID == expected.id }) == cards
            else { throw Failure.changed }
            let lookup = RecallSources.Lookup(sources)
            for card in cards { try lookup.requireAccess(to: card) }
            archive.decks.removeAll { $0.id == expected.id }
            archive.cards.removeAll { $0.deckID == expected.id }
        }
    }

    @discardableResult
    func createCard(deckID: UUID, front: String, back: String, source: RecallSource? = nil,
                    learning: RecallLearning = LearningPreferences().newCard) throws -> UUID {
        guard learning.occlusion == nil else { throw RecallLibraryError.invalidLearningData }
        try RecallSources.Lookup(sources).requireAccess(source)
        return try change { archive, _ in
            let position = (archive.cards.map(\.position).max() ?? -1) + 1
            let id = UUID()
            archive.cards.append(try RecallCardBackup(id: id, position: position, deckID: deckID,
                                                       front: front, back: back, source: source, reviews: [], learning: learning))
            return id
        }
    }

    /// All siblings enter the archive in one save, after a fresh check of the selected bytes.
    func saveMasks(_ items: [LearningMask], on selection: LearningImage, deckID explicitDeck: UUID?, hideAll: Bool) throws {
        try change { archive, library in
            guard RecallSources.Lookup(sources).image(selection) != nil else { throw Failure.sourceUnavailable }
            let deckID: UUID
            if let explicitDeck {
                guard library.decks.contains(where: { $0.id == explicitDeck }) else { throw Failure.changed }
                deckID = explicitDeck
            } else {
                guard let note = availableDocument(selection.source.id), let data = note.learningData,
                      !LearningDocument.needsReview(data, text: note.text) else { throw Failure.changed }
                deckID = try JSONDecoder().decode(LearningDocument.self, from: data).deckID
                if !library.decks.contains(where: { $0.id == deckID }) {
                    var incoming = RecallLibrary()
                    try incoming.addDeck(id: deckID, name: String(localized: "Karten aus Notizen"), folderID: note.folderID)
                    try archive.append(incoming)
                }
            }
            let defaults = LearningPreferences()
            let masks = items.map(\.rect)
            guard RecallOcclusion.accepts(masks) else { throw RecallLibraryError.invalidLearningData }
            var position = archive.cards.map(\.position).max() ?? -1
            for item in items {
                guard position < Int.max - 1 else { throw RecallArchive.Failure.invalidPosition }
                position += 1
                let value = RecallOcclusion(attachmentID: selection.attachmentID, digest: selection.digest,
                                            masks: masks, targetID: item.id, hideAll: hideAll)
                archive.cards.append(try RecallCardBackup(id: UUID(), position: position, deckID: deckID,
                    front: item.front, back: item.back, source: selection.source, reviews: [],
                    learning: RecallLearning(scheduler: defaults.scheduler, retentionPercent: defaults.retention,
                                             occlusion: value)))
            }
        }
    }

    private func check(_ expected: RecallCard, in library: RecallLibrary) throws {
        guard library.card(id: expected.id) == expected else { throw Failure.changed }
        guard try RecallSources.Lookup(sources).isCurrent(expected) else { throw Failure.sourceUnavailable }
    }

    func editCard(_ expected: RecallCard, deckID: UUID, front: String, back: String, source: RecallSource?) throws {
        try change { archive, library in
            try check(expected, in: library)
            // Detaching or replacing a protected reference must not turn its text into a plain export.
            if expected.source != source {
                guard expected.learning?.occlusion == nil else { throw Failure.sourceUnavailable }
                try RecallSources.Lookup(sources, exporting: true).requireAccess(expected.source)
            }
            try RecallSources.Lookup(sources).requireAccess(source)
            try archive.replace(expected.id, deckID: deckID, front: front, back: back, source: source, reviews: expected.reviews, learning: expected.learning)
        }
    }

    func deleteCard(_ expected: RecallCard) throws {
        try change { archive, library in
            try check(expected, in: library)
            archive.cards.removeAll { $0.id == expected.id }
        }
    }

    /// A duplicate tap with a fresh ID still fails the displayed-card check. A replay with a
    /// previous ID also fails against the complete history, even on a different card.
    @discardableResult
    func review(_ expected: RecallCard, event: RecallReview) throws -> RecallSchedule {
        try change { archive, library in
            try check(expected, in: library)
            guard !expected.suspended, try !pausedCards(in: library).contains(expected.id) else { throw Failure.changed }
            var updated = library
            let schedule = try updated.review(cardID: expected.id, event: event)
            try archive.replace(expected.id, deckID: expected.deckID, front: expected.front, back: expected.back,
                                source: expected.source, reviews: expected.reviews + [event], learning: expected.learning)
            return schedule
        }
    }

    /// Full imports append atomically. Duplicate identities never overwrite existing work.
    func importArchive(_ data: Data, as format: RecallExchange.Format) throws {
        try insert(RecallExchange.decode(data, as: format))
    }

    /// Preflight against the complete archive, including IDs hidden from the visible library.
    func validateAppend(_ incoming: RecallLibrary) throws {
        try requireEnabled()
        try requireImages(in: incoming)
        var archive = try RecallStorage(context).archive
        try archive.append(incoming)
        _ = try archive.library()
    }

    private func requireImages(in incoming: RecallLibrary) throws {
        let lookup = RecallSources.Lookup(sources)
        for card in incoming.cards where card.learning?.occlusion != nil { try lookup.requireAccess(to: card) }
    }

    private func insert(_ incoming: RecallLibrary) throws {
        try requireImages(in: incoming)
        try change { archive, _ in try archive.append(incoming) }
    }

    @discardableResult
    func importSides(_ data: Data, as format: RecallStudyText, deckName: String) throws -> UUID {
        let incoming = try format.importSides(data, deckName: deckName)
        guard let deck = incoming.decks.first else { throw RecallExchangeError.emptyDeck }
        try insert(incoming)
        return deck.id
    }

    /// The card-only formats share the plaintext boundary with the full learning archive.
    /// They cannot describe exclusions, so reject an unsafe selection as a whole.
    private func exportableLibrary(deckID: UUID? = nil) throws -> RecallLibrary {
        try requireEnabled()
        let current = try RecallStorage(context)
        let lookup = RecallSources.Lookup(sources, exporting: true)
        let decks = current.library.decks.filter { deckID == nil || deckID == $0.id }
        var allowed = Set<UUID>()
        if decks.contains(where: { $0.folderID != nil }) {
            guard let sources, sources.settings.notesModuleEnabled != false else { throw Failure.sourceUnavailable }
            let rows = try context.fetch(FetchDescriptor<NoteFolderRecord>())
            allowed = Set(LearningFolders.choices(rows, includePaused: true).map(\.id))
        }
        for deck in decks {
            guard LearningPackage.safe(deck.name), deck.folderID.map(allowed.contains) ?? true
            else { throw Failure.sourceUnavailable }
        }
        for row in current.archive.cards where deckID == nil || row.deckID == deckID {
            guard let card = current.library.card(id: row.id) else { throw Failure.changed }
            try lookup.requireAccess(to: card)
            let links = LearningPackage.documentLinks(card.front).union(LearningPackage.documentLinks(card.back))
            guard links.allSatisfy({ availableDocument($0) != nil }),
                  try LearningPackage.safeFields(row.content, notes: links) else { throw Failure.sourceUnavailable }
            if let source = card.source, source.kind == .note {
                guard let note = sources?.notes.note(id: source.id), LearningPackage.safe(note.text)
                else { throw Failure.sourceUnavailable }
            }
        }
        return current.library
    }

    func exportArchive(as format: RecallExchange.Format) throws -> Data {
        try RecallExchange.encode(exportableLibrary(), as: format)
    }

    func exportSides(deckID: UUID, as format: RecallStudyText) throws -> Data {
        try format.exportSides(from: exportableLibrary(deckID: deckID), deckID: deckID)
    }
}

extension RecallArchive {
    mutating func replace(_ id: UUID, deckID: UUID, front: String, back: String,
                          source: RecallSource?, reviews: [RecallReview], learning: RecallLearning?) throws {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { throw RecallLibraryError.missingCard(id) }
        cards[index] = try RecallCardBackup(id: id, position: cards[index].position, deckID: deckID,
                                            front: front, back: back, source: source, reviews: reviews, learning: learning)
    }
}
