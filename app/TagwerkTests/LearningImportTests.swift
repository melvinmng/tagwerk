import CryptoKit
import Foundation
import SQLite3
import zlib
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

    @Test func markdownRejectsOversizedLinesAndCannotAttachUnrelatedFiles() throws {
        let body = "[Slides](slides.pdf) ![data](notes.json) ![escape](/../slides.pdf)"
        let preview = try LearningImport.preview(entries: [
            "Term/page.md": Data(body.utf8), "Term/slides.pdf": Data([42]), "Term/notes.json": Data([1])
        ])
        #expect(preview.media == ["Term/slides.pdf": Data([42])])
        #expect(preview.issueCounts[.unsafeMedia] == 2)
        #expect(throws: LearningArchive.ReadError.limitExceeded) {
            try LearningImport.markdown(["a.md": Data(repeating: 65, count: 32_769)])
        }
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
    @Test func nestedDocumentsUseAggregateBudgetsInsteadOfDepthLimits() throws {
        var docs: [[String: Any]] = []
        for index in 0..<180 {
            var row: [String: Any] = ["_id": String(index), "key": ["Unit"]]
            if index > 0 { row["parent"] = String(index - 1) }
            docs.append(row)
        }
        let data = try JSONSerialization.data(withJSONObject: ["docs": docs])
        let preview = try RemNoteReader.read(data)
        #expect(preview.documents.last?.path.count == 180)
        let markdown = String(repeating: "  ", count: 180) + "Question == Answer"
        let path = String(repeating: "a/", count: 180) + "Unit.md"
        let tree = try LearningImport.markdown([path: Data(markdown.utf8)])
        #expect(tree.deckPaths.values.first?.count == 181)
        #expect(tree.library.cards.count == 1)
    }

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
        #expect(result.issueCounts[.missingHistory] == nil)
        #expect(result.issueCounts[.remoteMedia] == 1)
        #expect(result.issueCounts[.unsupportedMask] == 1)
        #expect(result.issueCounts[.portal] == 1)
        #expect(result.issueCounts[.missingParent] != nil)
    }

    @Test func remNoteDoesNotPromoteUnlinkedAnswerTextToAFlashcard() throws {
        let data = Data(#"{"docs":[{"_id":"a","key":["Word"],"value":["Meaning"]}]}"#.utf8)
        let preview = try LearningImport.preview(data, filename: "Notes.rem")
        #expect(preview.library.cards.isEmpty)
        #expect(preview.documents.first?.back == "Meaning")
        #expect(preview.issueCounts[.missingCardMetadata] == 1)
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

extension LearningImportTests {
    @Test func legacyAnkiPackageMapsReviewsIndependentOfMedia() throws {
        let database = try collection("""
            CREATE TABLE revlog(id INTEGER PRIMARY KEY, cid, ease, time, type);
            INSERT INTO revlog VALUES (1700000000002,10,4,300,1),(1700000000001,10,3,200,1);
            UPDATE cards SET type=2,queue=2,due=500,reps=2;
            """)
        let bytes = zip(["collection.anki21": database, "collection.anki2": Data([0]), "meta": Data([8, 2]),
                         "media": Data(#"{"0":"fig.png"}"#.utf8), "0": Data([42])])
        let preview = try LearningImport.preview(bytes, filename: "Study.apkg", timeZone: .gmt)
        #expect(preview.format == .anki)
        let card = try #require(preview.library.cards.first)
        #expect(preview.deckPaths[card.deckID] == ["Term", "Topic"])
        #expect(card.reviews.map(\.rating) == [.good, .easy])
        #expect(card.reviews.first?.durationMilliseconds == 200)
        #expect(card.reviews.first?.day == PlanDay(year: 2023, month: 11, day: 14))
        #expect(preview.issueCounts[.missingHistory] == nil)
        #expect(preview.issueCounts[.scheduleNotImported] == 1)
        #expect(preview.media["fig.png"] == Data([42]))
        let bare = try AnkiReader.read(entries: ["collection.anki21": database], timeZone: .gmt)
        #expect(preview.library == bare.library)
        #expect(bare.issueCounts[.missingMedia] == 1)
    }

    @Test func legacyAnkiWithoutReviewsDoesNotInferProgressFromDueOrReps() throws {
        let database = try collection("UPDATE cards SET reps=8,due=500,queue=-1,type=2;")
        let preview = try AnkiReader.read(entries: ["collection.anki2": database])
        #expect(preview.newCards == 1)
        #expect(preview.issueCounts[.missingHistory] == 1)
        #expect(preview.library.cards.first?.schedule == nil)
        #expect(preview.library.cards.first?.suspended == true)
    }

    @Test func ankiRejectsUnsupportedTemplatesMasksAndDuplicateGuids() throws {
        let database = try collection("""
            INSERT INTO cards VALUES (11,1,1,1,0,0,0,0),(12,2,1,0,0,0,0,0);
            INSERT INTO notes VALUES (2,'mask',2,'image');
            """)
        let preview = try AnkiReader.read(entries: ["collection.anki2": database])
        #expect(preview.library.cards.count == 1)
        #expect(preview.issueCounts[.unsupportedTemplate] == 1)
        #expect(preview.issueCounts[.unsupportedMask] == 1)
        let duplicate = try collection("""
            INSERT INTO notes SELECT 2,guid,mid,flds FROM notes;
            INSERT INTO cards VALUES (11,2,1,0,0,0,0,0);
            """)
        let conflict = try AnkiReader.read(entries: ["collection.anki2": duplicate])
        #expect(conflict.library.cards.isEmpty)
        #expect(conflict.issueCounts[.duplicateIdentity] == 2)
    }

    @Test func ankiClozeUsesCardOrdinalAndSkipsAmbiguousReviews() throws {
        let database = try collection("""
            UPDATE notes SET mid=3,flds='{{c1::One}} and {{c2::Two::hint}}';
            UPDATE cards SET ord=1;
            CREATE TABLE revlog(id INTEGER PRIMARY KEY, cid, ease, time, type);
            INSERT INTO revlog VALUES (1700000000001,10,2,100,0);
            """)
        let preview = try AnkiReader.read(entries: ["collection.anki2": database])
        #expect(preview.library.cards.first?.front == "One and [hint]")
        #expect(preview.library.cards.first?.back == "One and Two")
        #expect(preview.kindCounts[.cloze] == 1)
        #expect(preview.issueCounts[.invalidHistory] == 1)
        #expect(preview.cardsWithHistory == 0)
    }

    @Test func ankiRejectsViewsUnsafeMediaAndCompressedVersionPlaceholders() throws {
        let database = try collection("ALTER TABLE notes RENAME TO originals; CREATE VIEW notes AS SELECT * FROM originals;")
        #expect(throws: LearningImport.Failure.invalidDatabase) {
            try AnkiReader.read(entries: ["collection.anki2": database])
        }
        #expect(throws: LearningImport.Failure.unsupportedVersion) {
            try AnkiReader.read(entries: ["collection.anki21b": Data(), "collection.anki2": database])
        }
        #expect(throws: LearningImport.Failure.unsupportedVersion) {
            try AnkiReader.read(entries: ["collection.anki2": database, "meta": Data([8, 3])])
        }
        #expect(throws: LearningArchive.ReadError.duplicatePath) {
            let manifest = Data(#"{"0":"Fig.png","1":"fig.png"}"#.utf8)
            try AnkiReader.read(entries: ["collection.anki2": database, "media": manifest])
        }
        #expect(throws: LearningArchive.ReadError.unsafePath) {
            try AnkiReader.read(entries: ["collection.anki2": database, "media": Data(#"{"0":"../a"}"#.utf8)])
        }
        #expect(throws: LearningImport.Failure.invalidDatabase) {
            try AnkiReader.read(entries: ["collection.anki2": Data([1])])
        }
    }

    @Test func archiveRoutingNeverSelectsOneOfSeveralCandidateFormats() throws {
        let data = Data(#"{"docs":[{"_id":"a","key":["Title"]}]}"#.utf8)
        let raw = try LearningImport.preview(data, filename: "Deck.json")
        let wrapped = try LearningImport.preview(zip(["Folder/rem.json": data]), filename: "Deck.rem")
        #expect(raw.documents.first?.externalID == wrapped.documents.first?.externalID)
        #expect(throws: LearningImport.Failure.ambiguousPackage) {
            try LearningImport.preview(entries: ["rem.json": data, "Quiz.md": Data()])
        }
    }

    // Only literal synthetic DDL and data are supplied here. No database or archive is written.
    private func collection(_ additionalSQL: String) throws -> Data {
        var handle: OpaquePointer?
        let status = sqlite3_open(":memory:", &handle)
        defer { sqlite3_close(handle) }
        try #require(status == SQLITE_OK)
        let schema = """
        CREATE TABLE col(ver, decks, models);
        CREATE TABLE notes(id INTEGER PRIMARY KEY, guid, mid, flds);
        CREATE TABLE cards(id INTEGER PRIMARY KEY, nid, did, ord, type, queue, due, reps);
        INSERT INTO col VALUES(11,'{"1":{"name":"Term::Topic"}}',
          '{"1":{"type":0,"flds":[{"name":"Front","ord":0},{"name":"Back","ord":1}],
          "tmpls":[{"ord":0,"qfmt":"{{Front}}","afmt":"{{FrontSide}}<hr id=answer>{{Back}}"},
                   {"ord":1,"qfmt":"<script>{{Back}}</script>","afmt":"{{Front}}"}]},
          "2":{"type":1,"name":"Image Occlusion","flds":[],"tmpls":[]},
          "3":{"type":1,"flds":[{"name":"Text","ord":0}],
          "tmpls":[{"ord":0,"qfmt":"{{cloze:Text}}","afmt":"{{cloze:Text}}"}]}}');
        INSERT INTO notes VALUES(1,'stable',1,'Question <img src="fig.png">' || char(31) || 'Answer');
        INSERT INTO cards VALUES(10,1,1,0,0,0,1,0);
        """
        try #require(sqlite3_exec(handle, schema + "\n" + additionalSQL, nil, nil, nil) == SQLITE_OK)
        var size: Int64 = 0
        let buffer = try #require(sqlite3_serialize(handle, "main", &size, 0))
        defer { sqlite3_free(buffer) }
        return Data(bytes: buffer, count: Int(size))
    }

    private func zip(_ files: [String: Data]) -> Data {
        func le(_ number: Int, _ length: Int = 4) -> Data {
            Data((0..<length).map { UInt8(truncatingIfNeeded: number >> (8 * $0)) })
        }
        var result = Data()
        var directory = Data()
        for name in files.keys.sorted() {
            guard let body = files[name] else { continue }
            let filename = Data(name.utf8)
            let crc = body.withUnsafeBytes { bytes in
                crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, UInt32(bytes.count))
            }
            var header = le(20, 2) + Data(repeating: 0, count: 8)
            header += le(Int(crc)) + le(body.count) + le(body.count)
            header += le(filename.count, 2) + le(0, 2)
            directory += le(0x02014b50) + le(20, 2) + header
            directory += Data(repeating: 0, count: 10) + le(result.count) + filename
            result += le(0x04034b50) + header + filename + body
        }
        var end = le(0x06054b50) + le(0) + le(files.count, 2) + le(files.count, 2)
        end += le(directory.count) + le(result.count) + le(0, 2)
        return result + directory + end
    }
}

extension LearningImportTests {
    // A synthetic 16×16 RGB PNG with two colored halves.
    static let maskImage = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGElEQVR4nGP4z8CAFWEXxYNGNYxqGPoaABF5/wGgyWJsAAAAAElFTkSuQmCC")
    static let firstMask = "{{c1::image-occlusion:rect:left=.0000:top=0:width=.5:height=1.:oi=1}}<br>"
    static let thirdMask = "{{c3::image-occlusion:rect:left=.5:top=.125:width=.5:height=.75:oi=1}}<br>"

    func imageEntries(masks: String = LearningImportTests.firstMask + LearningImportTests.thirdMask,
                      image: String = #"<img src="diagram.png">"#,
                      header: String = "Question", additionalSQL: String = "") throws -> [String: Data] {
        let database = try collection("""
            UPDATE col SET models='{"2":{"type":1,"originalStockKind":6,"name":"Diagramme",
                "flds":[{"ord":0,"name":"Bild","tag":1},{"ord":1,"name":"Abdeckung","tag":0},
                        {"ord":2,"name":"Titel","tag":2},{"ord":3,"name":"Zusatz","tag":3},
                        {"ord":4,"name":"Kommentar","tag":4}],
                "tmpls":[{"ord":0,"qfmt":"<script>ignored()</script>","afmt":"{{Image}}"}]}}';
            UPDATE notes SET mid=2,flds='\(image)' || char(31) || '\(masks)' || char(31) ||
                '\(header)' || char(31) || 'Explanation' || char(31) || '<script>ignored()</script>';
            UPDATE cards SET ord=2,queue=-1;
            CREATE TABLE revlog(id INTEGER PRIMARY KEY, cid, ease, time, type);
            INSERT INTO revlog VALUES (1700000000000,10,3,200,1);
            \(additionalSQL)
            """)
        return ["collection.anki21": database, "media": Data(#"{"0":"diagram.png"}"#.utf8),
                "0": try #require(Self.maskImage)]
    }

    @Test func nativeMasksUseExplicitOrdinalsOneImageAndOnlyTheMatchingHistory() throws {
        let entries = try imageEntries(additionalSQL: """
            INSERT INTO cards VALUES (11,1,1,0,0,0,0,0);
            INSERT INTO revlog VALUES (1700000000010,11,2,100,0);
            """)
        let preview = try LearningImport.preview(zip(entries), filename: "Diagram.apkg")
        let reopened = try AnkiReader.read(entries: entries)
        #expect(preview.library == reopened.library)
        #expect(preview.library.cards.count == 2)
        #expect(preview.media.count == 1)
        #expect(preview.mediaPathsBySource.count == 1)
        #expect(preview.issueCounts[.invalidHistory] == 1)
        let third = try #require(preview.library.cards.first(where: { $0.suspended }))
        let first = try #require(preview.library.cards.first(where: { !$0.suspended }))
        #expect(third.source?.kind == .note)
        #expect(first.source == third.source)
        #expect(first.front == "Question")
        #expect(first.back == "Explanation")
        #expect(first.reviews.isEmpty)
        #expect(third.reviews.map(\.rating) == [.good])
        let target = try #require(third.learning?.occlusion)
        let sibling = try #require(first.learning?.occlusion)
        #expect(preview.maskCount == 2)
        #expect(preview.textClozeCount == 0)
        #expect(target.attachmentID == sibling.attachmentID)
        let image = try #require(Self.maskImage)
        #expect(target.digest == CloudSnapshot.digest(image))
        #expect(target.masks == sibling.masks)
        #expect(target.masks.map(\.left) == [0, 5000])
        #expect(target.masks.map(\.top) == [0, 1250])
        #expect(target.masks.map(\.bottom) == [10000, 8750])
        #expect(target.covered(revealed: false).count == 2)
        #expect(target.covered(revealed: true).map(\.id) == [sibling.targetID])
        #expect(sibling.covered(revealed: true).map(\.id) == [target.targetID])
    }

    @Test func nativeMasksNeverInventCardsFromShapesOrFallBackToTextClozes() throws {
        let masks = (Self.thirdMask + Self.firstMask).replacingOccurrences(of: ":oi=1", with: "")
        let preview = try AnkiReader.read(entries: imageEntries(masks: masks, header: ""))
        #expect(preview.library.cards.count == 1)
        let value = try #require(preview.library.cards.first?.learning?.occlusion)
        #expect(!value.hideAll)
        #expect(value.covered(revealed: false).map(\.left) == [5000])
        #expect(value.covered(revealed: true).isEmpty)
        let duplicate = try AnkiReader.read(entries: imageEntries(additionalSQL:
            "INSERT INTO cards VALUES (11,1,1,2,0,99,0,0);"))
        #expect(duplicate.library.cards.isEmpty)
        #expect(duplicate.issueCounts[.duplicateIdentity] == 2)
        let disguised = try AnkiReader.read(entries: imageEntries(additionalSQL: """
            UPDATE col SET models='{"2":{"type":1,"flds":[{"ord":0,"name":"Text"}],
                "tmpls":[{"ord":0,"qfmt":"{{cloze:Text}}","afmt":"{{cloze:Text}}"}]}}';
            UPDATE notes SET flds='\(Self.thirdMask)';
            """))
        #expect(disguised.library.cards.isEmpty)
        #expect(disguised.issueCounts[.unsupportedMask] == 1)
    }

    @Test func exactEnglishFieldRolesWorkWithoutTagsButConflictingRolesDoNot() throws {
        let named = """
            UPDATE col SET models='{"2":{"type":1,"name":"Image Occlusion",
                "flds":[{"ord":0,"name":"Image"},{"ord":1,"name":"Occlusion"},
                        {"ord":2,"name":"Header"},{"ord":3,"name":"Back Extra"},
                        {"ord":4,"name":"Comments"}]}}';
            """
        let accepted = try AnkiReader.read(entries: imageEntries(additionalSQL: named))
        #expect(accepted.library.cards.first?.learning?.occlusion != nil)
        let conflict = named.replacingOccurrences(of: #""Image""#, with: #""Image","tag":0"#)
        let rejected = try AnkiReader.read(entries: imageEntries(additionalSQL: conflict))
        #expect(rejected.library.cards.isEmpty)
        #expect(rejected.issueCounts[.unsupportedMask] == 1)
        let previewOnly = try AnkiReader.read(entries: imageEntries(additionalSQL: "UPDATE cards SET queue=4;"))
        #expect(previewOnly.library.cards.isEmpty)
        #expect(previewOnly.issueCounts[.unsupportedRecord] == 1)
    }

    @Test func unsupportedGeometryRejectsTheWholeMaskSet() throws {
        let third = Self.thirdMask
        for masks in [Self.firstMask, third + third, third + "<script>x</script>",
                      third.replacingOccurrences(of: "rect", with: "ellipse"),
                      third.replacingOccurrences(of: "oi=1", with: "angle=100"),
                      third.replacingOccurrences(of: "oi=1", with: "height=.1"),
                      third.replacingOccurrences(of: "width=.5", with: "width=.5001"),
                      third.replacingOccurrences(of: "width=.5", with: "width=.49999"),
                      third.replacingOccurrences(of: "width=.5", with: "width=0"),
                      third.replacingOccurrences(of: "width=.5", with: "width=NaN"),
                      Self.firstMask + third.replacingOccurrences(of: "left=.5", with: "left=.4"),
                      Self.firstMask + third.replacingOccurrences(of: ":oi=1", with: "")] {
            let preview = try AnkiReader.read(entries: imageEntries(masks: masks))
            #expect(preview.library.cards.isEmpty)
            #expect(preview.media.isEmpty)
            #expect(preview.issueCounts[.unsupportedMask] == 1)
        }
    }

    @Test func occlusionRequiresOneExactLocalStaticRaster() throws {
        for (image, code) in [
            ("", LearningImportPreview.Code.missingMedia),
            (#"<img src="">"#, .missingMedia),
            (#"<img src="secret.png">"#, .missingMedia),
            (#"<img src="https://example.invalid/secret.png">"#, .remoteMedia),
            (#"<img src="..%2Fdiagram.png">"#, .unsafeMedia),
            (#"<img src="diagram.png" onload="secret()">"#, .unsupportedMask),
            (#"<img src="diagram.png"><img src="secret.png">"#, .unsupportedMask)
        ] {
            let preview = try AnkiReader.read(entries: imageEntries(image: image))
            #expect(preview.library.cards.isEmpty)
            #expect(preview.media.isEmpty)
            #expect(preview.issueCounts[code] == 1)
            let report = try preview.exportIssues()
            #expect(!String(decoding: report, as: UTF8.self).contains("secret"))
        }
        var entries = try imageEntries()
        entries["0"] = Data("<svg onload='x()'/>".utf8)
        let invalid = try AnkiReader.read(entries: entries)
        #expect(invalid.library.cards.isEmpty)
        #expect(invalid.issueCounts[.unsafeMedia] == 1)
        entries["0"] = nil
        let absent = try AnkiReader.read(entries: entries)
        #expect(absent.library.cards.isEmpty)
        #expect(absent.issueCounts[.missingMedia] == 1)
        let injection = try AnkiReader.read(entries: imageEntries(header: "[link](attachment:other)"))
        #expect(injection.library.cards.isEmpty)
        #expect(injection.issueCounts[.unsupportedMask] == 1)
    }
}

extension LearningImportTests {
    @Test func remNoteImageBlocksNeverBecomeUnmaskedCardsOrUnownedAttachments() throws {
        let json = #"""
        {"docs":[
         {"_id":"a","key":[{"i":"i","url":"diagram.png","clozeOrder":["one"],
            "blocks":[{"x":0.1,"y":0.2,"width":0.3,"height":0.4,"rotation":0,"cId":"one"}]}],"value":["answer"]},
         {"_id":"b","key":[{"i":"i","blocks":[{}]}]},
         {"_id":"c","key":[{"i":"i","url":"lost.png","clozeOrder":["two"]}]}
        ],"cards":[
         {"_id":"forward","remId":"a","cardType":"f"},
         {"_id":"cloze","remId":"a","type":{"clozeId":"one"}}
        ]}
        """#
        let preview = try RemNoteReader.read(entries: ["rem.json": Data(json.utf8),
                                                      "diagram.png": try #require(Self.maskImage)])
        #expect(preview.library.cards.isEmpty)
        #expect(preview.media.isEmpty)
        #expect(preview.issueCounts[.unsupportedMask] == 3)
        #expect(preview.issueCounts[.missingMedia] == 2)
    }

    @Test func remNoteRejectsDuplicateDirectionAndKeepsOnlyExplicitOppositeHistory() throws {
        let json = #"""
        {"docs":[{"_id":"a","key":["A",{"i":"i","url":"diagram.png","blocks":[],"clozeOrder":[]}],"value":["B"]}],
         "cards":[{"_id":"x","remId":"a","cardType":"f"},{"_id":"y","remId":"a","type":"forward"},
                  {"_id":"z","remId":"a","type":"backward","history":[{"date":1700000000000,"score":1,"isCram":0}]}]}
        """#
        let preview = try RemNoteReader.read(entries: ["dir/rem.json": Data(json.utf8),
                                                      "dir/diagram.png": try #require(Self.maskImage)])
        #expect(preview.library.cards.map(\.front) == ["B"])
        #expect(preview.library.cards.map(\.back) == ["A[Image]"])
        #expect(preview.media.count == 1)
        #expect(preview.issueCounts[.duplicateIdentity] == 2)
        #expect(preview.issueCounts[.invalidHistory] == 1)
        #expect(preview.cardsWithHistory == 0)
    }
}

extension LearningImportTests {
    // One raw block in a Zstandard frame without a declared size, like a streaming export.
    private func frame(_ bytes: Data) -> Data {
        precondition(bytes.count <= 131_072)
        let header = (bytes.count << 3) | 1
        let block = (0..<3).map { UInt8(truncatingIfNeeded: header >> (8 * $0)) }
        return Data([0x28, 0xb5, 0x2f, 0xfd, 0, 0x58]) + Data(block) + bytes
    }

    private func protobufBytes(_ number: UInt8, _ bytes: Data) -> Data {
        precondition(bytes.count < 128)
        return Data([number << 3 | 2, UInt8(bytes.count)]) + bytes
    }

    private func mediaEntry(_ name: String, _ bytes: Data) -> Data {
        let filename = protobufBytes(1, Data(name.utf8))
        let size = Data([16, UInt8(bytes.count)])
        let checksum = protobufBytes(3, Data(Insecure.SHA1.hash(data: bytes)))
        return protobufBytes(1, filename + size + checksum)
    }

    private func modernPackage(_ database: Data, files: [(String, Data)] = []) -> [String: Data] {
        var snapshot = database
        snapshot[18] = 2
        snapshot[19] = 2
        var entries = ["meta": Data([8, 3]), "collection.anki21b": frame(snapshot), "collection.anki2": Data([0])]
        var list = Data()
        for (index, file) in files.enumerated() {
            list += mediaEntry(file.0, file.1)
            entries[String(index)] = frame(file.1)
        }
        entries["media"] = frame(list)
        return entries
    }

    private func templateBlob(_ question: String, _ answer: String) -> String {
        let bytes = protobufBytes(1, Data(question.utf8)) + protobufBytes(2, Data(answer.utf8))
        return "x'" + bytes.map { String(format: "%02x", $0) }.joined() + "'"
    }

    private var normalizedSchema: String {
        """
        DROP TABLE col;
        CREATE TABLE col(ver);
        INSERT INTO col VALUES(18);
        CREATE TABLE decks(id INTEGER PRIMARY KEY, name TEXT);
        INSERT INTO decks VALUES(1,'Term' || char(31) || 'Topic');
        CREATE TABLE notetypes(id INTEGER PRIMARY KEY, name TEXT, config BLOB);
        CREATE TABLE fields(ntid, ord, name, config BLOB);
        CREATE TABLE templates(ntid, ord, config BLOB);
        INSERT INTO notetypes VALUES(1,'Basic',x'1a036373734801'),(3,'Cloze',x'08014805');
        INSERT INTO fields VALUES(1,1,'Back',x''),(1,0,'Front',x''),(3,0,'Text',x'5000');
        INSERT INTO templates VALUES
          (1,0,\(templateBlob("{{Front}}", "{{FrontSide}}\n\n<hr id=answer>\n\n{{Back}}"))),
          (1,1,\(templateBlob("<script>{{Back}}</script>", "{{Front}}"))),
          (3,0,\(templateBlob("{{cloze:Text}}", "{{cloze:Text}}")));
        """
    }

    @Test func modernAnkiMatchesLegacyAcrossChangedRowIDsAndMissingMediaSlots() throws {
        let history = """
            CREATE TABLE revlog(id INTEGER PRIMARY KEY, cid, ease, time, type);
            INSERT INTO revlog VALUES(1700000000001,10,3,200,1),(1700000000002,11,2,100,0);
            INSERT INTO notes VALUES(2,'other',3,'{{c1::One}} and {{c2::Two::hint}}');
            INSERT INTO cards VALUES(11,2,1,1,0,0,0,0),(12,1,1,1,0,0,0,0);
            """
        let legacy = try AnkiReader.read(entries: ["collection.anki21": collection(history)], timeZone: .gmt)
        let database = try collection("""
            \(history)
            \(normalizedSchema)
            UPDATE notes SET id=id+100;
            UPDATE cards SET id=id+100, nid=nid+100;
            UPDATE revlog SET cid=cid+100;
            """)
        var entries = modernPackage(database, files: [("unused.png", Data([1])), ("fig.png", Data([42]))])
        entries.removeValue(forKey: "0")
        let preview = try LearningImport.preview(zip(entries), filename: "Study.apkg", timeZone: .gmt)
        #expect(preview.library == legacy.library)
        #expect(preview.deckPaths.values.contains(["Term", "Topic"]))
        #expect(preview.media == ["fig.png": Data([42])])
        #expect(preview.cardsWithHistory == 1)
        #expect(preview.issueCounts[.invalidHistory] == 1)
        #expect(preview.issueCounts[.unsupportedTemplate] == 1)
        #expect(preview.library.cards.contains { $0.front == "One and [hint]" && $0.reviews.isEmpty })
        #expect(preview.library.cards.contains { $0.reviews.map(\.rating) == [.good] })
    }

    @Test func modernAnkiPreservesLocalizedRectangleRolesAndReviewIdentity() throws {
        let sql = """
            \(normalizedSchema)
            INSERT INTO notetypes VALUES(2,'Diagramme',x'08014806');
            INSERT INTO fields VALUES(2,1,'Abdeckung',x'50005801'),(2,0,'Bild',x'50015801'),
                (2,2,'Titel',x'5002'),(2,3,'Zusatz',x'5003'),(2,4,'Kommentar',x'5004');
            INSERT INTO templates VALUES(2,0,\(templateBlob("<script>ignored()</script>", "{{Bild}}")));
            """
        let image = try #require(Self.maskImage)
        func load(_ extra: String = "") throws -> LearningImportPreview {
            let entries = try imageEntries(additionalSQL: sql + "\n" + extra)
            let database = try #require(entries["collection.anki21"])
            return try AnkiReader.read(entries: modernPackage(database, files: [("diagram.png", image)]))
        }
        let legacy = try AnkiReader.read(entries: imageEntries())
        let preview = try load()
        #expect(preview.library == legacy.library)
        #expect(preview.media == legacy.media)
        #expect(preview.library.cards.first?.learning?.occlusion?.masks.count == 2)
        #expect(preview.cardsWithHistory == 1)
        let conflict = try load("UPDATE fields SET config=x'5000' WHERE ntid=2 AND ord=0;")
        #expect(conflict.library.cards.isEmpty)
        #expect(conflict.issueCounts[.unsupportedMask] == 1)
        let duplicate = try load("INSERT INTO cards VALUES(11,1,1,2,0,0,0,0);")
        #expect(duplicate.library.cards.isEmpty)
        #expect(duplicate.issueCounts[.duplicateIdentity] == 2)
    }

    @Test func modernAnkiRejectsInconsistentSchemasAndMalformedProtobuf() throws {
        for sql in ["UPDATE col SET ver=19;", "UPDATE col SET ver=11;"] {
            let entries = modernPackage(try collection(normalizedSchema + sql))
            #expect(throws: LearningImport.Failure.unsupportedVersion) { try AnkiReader.read(entries: entries) }
        }
        let missing = modernPackage(try collection(normalizedSchema + "DROP TABLE fields;"))
        #expect(throws: LearningImport.Failure.invalidDatabase) { try AnkiReader.read(entries: missing) }
        for sql in ["UPDATE templates SET config=x'0a077b';", "UPDATE notetypes SET config=x'08010800';",
                    "INSERT INTO fields VALUES(1,0,'Other',x'');", "UPDATE fields SET config=x'50ffffffffffffffffff02';"] {
            let entries = modernPackage(try collection(normalizedSchema + sql))
            #expect(throws: LearningImport.Failure.invalidData) { try AnkiReader.read(entries: entries) }
        }
        var entries = modernPackage(try collection(normalizedSchema))
        let preview = try AnkiReader.read(entries: entries)
        #expect(preview.issueCounts[.missingMedia] == 1)
        entries["collection.anki21b-wal"] = Data([1])
        #expect(throws: LearningImport.Failure.invalidDatabase) { try AnkiReader.read(entries: entries) }
        entries["meta"] = Data([8, 2])
        #expect(throws: LearningImport.Failure.unsupportedVersion) { try AnkiReader.read(entries: entries) }
    }

    @Test func modernAnkiValidatesMediaPathsSizesAndChecksumsBeforeRendering() throws {
        let database = try collection(normalizedSchema)
        let unsafe = modernPackage(database, files: [("../fig.png", Data([1]))])
        #expect(throws: LearningArchive.ReadError.unsafePath) { try AnkiReader.read(entries: unsafe) }
        let duplicate = modernPackage(database, files: [("fig.png", Data([1])), ("FIG.png", Data([2]))])
        #expect(throws: LearningArchive.ReadError.duplicatePath) { try AnkiReader.read(entries: duplicate) }
        var entries = modernPackage(database, files: [("fig.png", Data([1]))])
        entries["0"] = frame(Data([2]))
        #expect(throws: LearningImport.Failure.invalidData) { try AnkiReader.read(entries: entries) }
        entries["0"] = frame(Data([1, 2]))
        #expect(throws: LearningArchive.ReadError.limitExceeded) { try AnkiReader.read(entries: entries) }
        entries["media"] = frame(Data([10, 4, 10]))
        #expect(throws: LearningImport.Failure.invalidData) { try AnkiReader.read(entries: entries) }
    }

    @Test func modernAnkiBoundsUnknownSizeZstandardFramesAndRequiresExactlyOne() throws {
        // Compressed blocks for 150,000 copies of "A" without a frame content size.
        let compressed = try #require(Data(base64Encoded: "KLUv/QBAVAAAEEFBAQD7/znAAoNPAkE="))
        let decoded = try AnkiModernPackage.expand(compressed, limit: 150_000)
        #expect(decoded == Data(repeating: 65, count: 150_000))
        #expect(throws: LearningArchive.ReadError.limitExceeded) {
            try AnkiModernPackage.expand(compressed, limit: 149_999)
        }
        var oversizedWindow = compressed
        oversizedWindow[5] = 0x80
        for invalid in [compressed.dropLast(), compressed + compressed, compressed + Data([0]), oversizedWindow] {
            #expect(throws: LearningArchive.ReadError.invalidArchive) {
                try AnkiModernPackage.expand(invalid, limit: 150_000)
            }
        }
    }
}
