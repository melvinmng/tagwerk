import Foundation
import TagwerkCore
import Testing

struct RecallOcclusionTests {
    private let mask = RecallOcclusion.Mask(left: 500, top: 750, right: 3_000, bottom: 10_000)

    @Test func rejectsInvalidGeometryTargetsOwnersAndDigests() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Diagrams")
        let note = try RecallSource(kind: .note, id: UUID())
        let book = try RecallSource(kind: .book, id: UUID())
        let paged = try RecallSource(kind: .note, id: UUID(), page: 1)
        func add(_ masks: [RecallOcclusion.Mask], source: RecallSource?, bytes: Int = 32) throws {
            let value = RecallOcclusion(attachmentID: UUID(), digest: Data(repeating: 1, count: bytes),
                                        masks: masks, targetID: mask.id, hideAll: true)
            try library.addCard(deckID: deck, front: "Question", back: "Answer", source: source,
                                learning: .init(occlusion: value))
        }
        let other = RecallOcclusion.Mask(left: 2_500, top: 0, right: 8_000, bottom: 4_000)
        for masks in [[], [other], [mask, mask], [mask, other],
                      [mask, .init(left: 4_000, top: 0, right: Int.max, bottom: 1)]] {
            #expect(throws: RecallLibraryError.invalidLearningData) { try add(masks, source: note) }
        }
        for source in [nil, book, paged] {
            #expect(throws: RecallLibraryError.invalidLearningData) { try add([mask], source: source) }
        }
        #expect(throws: RecallLibraryError.invalidLearningData) { try add([mask], source: note, bytes: 31) }
        #expect(library.cards.isEmpty)
    }

    @Test func archiveRejectsFractionalMaskEdges() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Diagrams")
        let value = RecallOcclusion(attachmentID: UUID(), digest: Data(repeating: 2, count: 32),
                                    masks: [mask], targetID: mask.id, hideAll: false)
        try library.addCard(deckID: deck, front: "Question", back: "Answer", source: RecallSource(kind: .note, id: UUID()),
                            learning: .init(occlusion: value))
        let encoded = try RecallExchange.encode(library, as: .json)
        let damaged = String(decoding: encoded, as: UTF8.self)
            .replacingOccurrences(of: #""left":500"#, with: #""left":500.0000000000000001"#)
        #expect(throws: RecallExchangeError.invalidJSON) {
            try RecallExchange.decode(Data(damaged.utf8), as: .json)
        }
    }
}
