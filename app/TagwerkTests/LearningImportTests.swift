import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct LearningImportTests {
    @Test func markdownTreePreservesNotesAndUsesOnlyReferencedLocalMedia() throws {
        let body = """
        - Physics
          - Force <> Mass × acceleration
          - Unit {{newton}}
          - ![graph](../images/Force%20diagram.png)
          - ![remote](https://example.invalid/secret)
          - ![lost](missing.png)
        """
        let entries = [
            "Term/Notes/Class.md": Data(body.utf8),
            "Term/Notes/Empty.md": Data(),
            "Term/images/Force diagram.png": Data([1, 2]),
            "unused.pdf": Data([3])
        ]
        let preview = try LearningImport.markdown(entries)
        #expect(preview.documents.count == 2)
        #expect(preview.documents.first?.text == body)
        #expect(preview.deckPaths.values.contains(["Term", "Notes", "Class"]))
        #expect(preview.library.cards.count == 3)
        #expect(preview.kindCounts[.bidirectional] == 2)
        #expect(preview.kindCounts[.cloze] == 1)
        #expect(preview.issueCounts[.missingMedia] == 1)
        #expect(preview.issueCounts[.remoteMedia] == 1)
        #expect(preview.issueCounts[.missingHistory] == 3)
        #expect(preview.media == ["Term/images/Force diagram.png": Data([1, 2])])
        #expect(preview.library.cards.allSatisfy { $0.schedule == nil && $0.learning?.externalID != nil })
        let exported = try preview.exportIssues()
        #expect(!String(decoding: exported, as: UTF8.self).contains("secret"))
        #expect(try JSONDecoder().decode([LearningImportPreview.Issue].self, from: exported) == preview.issues)
    }

    @Test func markdownNeverResolvesDuplicatePromptsByPosition() throws {
        func load(_ text: String) throws -> LearningImportPreview {
            try LearningImport.markdown(["Quiz.md": Data(text.utf8)])
        }
        let first = try load("A >> B")
        let moved = try load("Plain text\nA >> B")
        #expect(first.library == moved.library)
        #expect(first.conflicts(in: moved.library).count == 1)
        let duplicate = try load("A >> B\nA >> B")
        #expect(duplicate.library.cards.isEmpty)
        #expect(duplicate.issueCounts[.duplicateIdentity] == 2)
        #expect(try load("A >> C").conflicts(in: first.library).isEmpty)
    }

    @Test func rejectsUnsafeLoosePathsAndAmbiguousNames() throws {
        for name in ["../a.md", "/a.md", "C:/a.md", "a\\b.md", "a//b.md", "a./b.md"] {
            #expect(throws: LearningArchive.ReadError.unsafePath) { try LearningImport.markdown([name: Data()]) }
        }
        #expect(throws: LearningArchive.ReadError.duplicatePath) {
            try LearningImport.markdown(["A.md": Data(), "a.md": Data()])
        }
        #expect(throws: LearningArchive.ReadError.duplicatePath) {
            try LearningImport.markdown(["A": Data(), "a/b.md": Data()])
        }
        let body = "![escape](%2e%2e/file.png)"
        let preview = try LearningImport.markdown(["a.md": Data(body.utf8), "file.png": Data([1])])
        #expect(preview.media.isEmpty)
        #expect(preview.issueCounts[.unsafeMedia] == 1)
    }
}

extension LearningImportTests {
    @Test func remNoteRequiresExplicitCardsAndPreservesParentAndHistory() throws {
        let json = #"""
        {"docs":[
          {"_id":"child","parent":"root","key":["Question"],"value":["Answer"]},
          {"_id":"root","parent":null,"key":["Subject"]},
          {"_id":"disabled","parent":"root","key":["Inactive"],"value":["Text"]}
        ],"cards":[
          {"_id":"c1","remId":"child","cardType":"f","history":[
            {"date":1700000000100,"score":1},{"date":1700000000000,"score":0.5}]},
          {"_id":"c2","remId":"child","type":"backward"}
        ]}
        """#
        let preview = try RemNoteReader.read(Data(json.utf8))
        #expect(preview.documents.count == 3)
        #expect(preview.library.decks.map(\.name) == ["Subject"])
        #expect(preview.library.cards.map(\.front) == ["Question", "Answer"])
        #expect(preview.library.cards.first?.reviews.map(\.rating) == [.hard, .good])
        #expect(preview.cardsWithHistory == 1)
        #expect(preview.newCards == 1)
        #expect(preview.issueCounts[.missingHistory] == 1)
        let archive = try RemNoteReader.read(entries: ["Backup/rem.json": Data(json.utf8)])
        #expect(archive.library == preview.library)
    }

    @Test func remNoteSkipsAmbiguousSourcesAndDiagnosesUnsupportedRichText() throws {
        let docs = #"""
        [{"_id":"same","key":["A"]},{"_id":"same","key":["B"]},
         {"_id":"bad","key":["C"],"parent":"same"},
         {"_id":"p","key":["Portal"],"type":6},
         {"_id":"img","key":[{"i":"i","url":"https://example.invalid/a","blocks":[{}]}]},
         {"_id":"loop","key":["Cycle"],"parent":"loop"},
         {"_id":"n","text":["Front"],"backText":["Back"]}]
        """#
        let cards = #"""
        [{"_id":"a","remId":"n","type":"forward","repetitionHistory":[
            {"date":1700000000000,"score":1},{"date":1700000000001,"score":3}]},
         {"_id":"b","remId":"same","cardType":"b"}]
        """#
        let result = try RemNoteReader.read(entries: ["docs.json": Data(docs.utf8), "cards.json": Data(cards.utf8)])
        #expect(result.library.cards.count == 1)
        #expect(result.library.cards.first?.schedule == nil)
        #expect(result.issueCounts[.duplicateIdentity] == 2)
        #expect(result.issueCounts[.invalidHistory] == 1)
        #expect(result.issueCounts[.remoteMedia] == 1)
        #expect(result.issueCounts[.unsupportedMask] == 1)
        #expect(result.issueCounts[.portal] == 1)
        #expect(result.issueCounts[.missingParent] != nil)
    }

    @Test func ambiguousOrUnrecognizedRemNoteDataFailsClosed() throws {
        for raw in [#"{"docs":[],"docs":[]}"#, #"{"unknown":[]}"#, #"{"docs":[],"version":888}"#] {
            #expect(throws: LearningImport.Failure.self) { try RemNoteReader.read(Data(raw.utf8)) }
        }
        #expect(throws: LearningImport.Failure.ambiguousPackage) {
            try RemNoteReader.read(entries: ["rem.json": Data(), "other/rem.json": Data()])
        }
    }
}
