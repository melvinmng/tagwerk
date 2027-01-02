import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct LearningTreeTests {
    @Test func weeklyActivityCountsCardsOnceAcrossRelearningAndDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let today = PlanDay(year: 2028, month: 3, day: 27)
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Terms")
        let card = try library.addCard(deckID: deck, front: "One", back: "1")
        let second = try library.addCard(deckID: deck, front: "Two", back: "2")
        for offset in [-5, -2, -1, -1] {
            try library.review(cardID: card, event: .init(day: today.adding(days: offset, calendar: calendar), rating: .again))
        }
        try library.review(cardID: second, event: .init(day: today.adding(days: -1, calendar: calendar), rating: .good))
        let tree = LearningTree(folders: [], marked: [], paused: [], documents: [], library: library, day: today)
        let activity = try #require(tree.activity(through: today, calendar: calendar))
        #expect(activity.week.map(\.count) == [0, 1, 0, 0, 1, 2, 0])
        #expect(activity.streak == 2)
        #expect(tree.activity(through: today.adding(days: 1, calendar: calendar), calendar: calendar)?.streak == 0)
    }

    @Test func orderedReviewFollowsDocumentLinesInsteadOfCardCreationOrder() throws {
        let term = NoteFolderInfo(id: UUID(), name: "Semester")
        let note = UUID()
        let day = PlanDay(year: 2028, month: 3, day: 1)
        let blocks = LearningOutline.blocks(markdown: "One == 1\nTwo == 2")
        let prompts = LearningOutline.parse(blocks)
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Terms")
        let source = try RecallSource(kind: .note, id: note)
        for prompt in prompts.reversed() {
            try library.addCard(deckID: deck, front: prompt.front, back: prompt.back, source: source,
                                learning: .init(prompt: prompt))
        }
        let document = LearningTree.Document(id: note, title: "Test", folder: term.id, blockIDs: blocks.map(\.id))
        let tree = LearningTree(folders: [term], marked: [term.id], paused: [], documents: [document],
                                library: library, day: day)
        let order = tree.orderedIDs(in: .folder(term.id), library: library)
        #expect(order.compactMap { library.card(id: $0)?.front } == ["One", "Two"])
        #expect(tree.orderedIDs(in: .note(note), library: library) == order)
    }

    @Test func nestedDocumentsAndDecksCountOnceAndStartingASectionIncludesDescendants() throws {
        let term = NoteFolderInfo(id: UUID(), name: "Semester")
        let subject = NoteFolderInfo(id: UUID(), name: "Statistics", parentID: term.id)
        let note = UUID()
        let other = UUID()
        let day = PlanDay(year: 2028, month: 3, day: 1)
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Terms", folderID: subject.id)
        let first = try library.addCard(deckID: deck, front: "One", back: "1", source: RecallSource(kind: .note, id: note))
        let second = try library.addCard(deckID: deck, front: "Two", back: "2", source: RecallSource(kind: .note, id: other))
        let third = try library.addCard(deckID: deck, front: "Three", back: "3")
        try library.review(cardID: first, event: .init(day: day, rating: .easy))
        let tree = LearningTree(folders: [term, subject], marked: [term.id], paused: [], documents: [
            .init(id: note, title: "Chapter", folder: subject.id), .init(id: other, title: "Exercises", folder: term.id)
        ], library: library, day: day)
        #expect(tree.ids(in: .folder(term.id)) == [first, second, third])
        #expect(tree.ids(in: .folder(subject.id)) == [first, third])
        #expect(tree.ids(in: .note(note)) == [first])
        #expect(tree.ids(in: .deck(deck)) == [first, second, third])
        #expect(tree.summary.due == 2)
        #expect(tree.summary.studied == 1)
        #expect(tree.summary.minutes == 2)
        #expect(tree.rows(collapsed: [term.id]).map(\.scope) == [.folder(term.id)])
    }

    @Test func pausedOrPrivateAncestryCannotLeakIntoParentTotals() throws {
        let top = NoteFolderInfo(id: UUID(), name: "Course")
        let old = NoteFolderInfo(id: UUID(), name: "Previous", parentID: top.id)
        let hidden = NoteFolderInfo(id: UUID(), name: "Hidden", role: .journal)
        let note = UUID()
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "D")
        try library.addCard(deckID: deck, front: "Q", back: "A", source: RecallSource(kind: .note, id: note))
        let tree = LearningTree(folders: [top, old, hidden], marked: [top.id, hidden.id], paused: [old.id],
            documents: [.init(id: note, title: "Title", folder: old.id)], library: library,
            day: PlanDay(year: 2028, month: 3, day: 1))
        #expect(tree.summary.due == 0)
        #expect(tree.ids(in: .folder(top.id)).isEmpty)
        #expect(tree.ids(in: .deck(deck)).isEmpty)
        #expect(!tree.rows(collapsed: []).contains { $0.scope == .folder(hidden.id) })
        #expect(tree.pausedRows.map(\.scope) == [.folder(old.id)])
    }
}
