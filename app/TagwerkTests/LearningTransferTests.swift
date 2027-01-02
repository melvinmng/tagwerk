import Foundation
import SwiftData
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct LearningTransferTests {
    @MainActor
    private final class Fixture {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let container: ModelContainer
        let store: RecallStore
        let notes: NoteStore
        let attachments: NoteAttachmentStore
        let settings: AppSettings
        let key = BackupCrypto.KeyMaterial(key: Data(repeating: 1, count: 32),
                                           salt: Data(repeating: 2, count: 16), iterations: 1)
        var failCopy = false
        var plaintext = false
        var copies = 0

        init() throws {
            container = try ModelContainerFactory.make(inMemory: true)
            let context = container.mainContext
            settings = try AppSettings.current(in: context)
            ModuleController(settings: settings, context: context).setEnabled(true, for: .recall)
            settings.notesModuleEnabled = true
            attachments = NoteAttachmentStore(context: context, directory: root.appending(path: "files"))
            notes = NoteStore(context: context, attachments: attachments)
            let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
            let books = BookLibrary(folder: root.appending(path: "books"))
            store = RecallStore(context: context, sources: .init(notes: notes, lock: lock, books: books, settings: settings))
            try context.save()
        }

        var transfer: LearningTransfer {
            LearningTransfer(store: store, journal: root.appending(path: "history"),
                             copies: root.appending(path: "copies"), key: { self.key }, makeSafetyCopy: {
                self.copies += 1
                if self.failCopy { throw CocoaError(.fileWriteOutOfSpace) }
                let data = Data("Synthetic backup".utf8)
                return self.plaintext ? data : try BackupCrypto.encrypt(data, with: self.key)
            })
        }

        func cleanup() { try? FileManager.default.removeItem(at: root) }

        func rem(_ answer: String) throws -> LearningTransfer.Source {
            let json = """
            {"docs":[{"_id":"a","key":"Class"},{"_id":"b","key":"Question","value":"\(answer)","parent":"a"}],
             "cards":[{"_id":"c","remId":"b","cardType":"f","history":[{"date":1700000000000,"score":1}]}]}
            """
            return try .init(data: Data(json.utf8), filename: "example.rem")
        }

        func markdown() throws -> LearningTransfer.Source {
            try .init(entries: ["Term/Quiz.md": Data("- A <> B\n![figure](chart.png)".utf8),
                                "Term/chart.png": Data([1, 2, 3])])
        }
    }

    @Test func openingLearningFilesRequiresLocalSupportedInput() {
        for ext in ["rem", "apkg", "Md", "markdown", "ZIP", "Json", "csv"] {
            #expect(LearningFileRequest(URL(fileURLWithPath: "/sample." + ext)) != nil)
        }
        #expect(LearningFileRequest(URL(fileURLWithPath: "/sample.ics")) == nil)
        #expect(LearningFileRequest(URL(string: "https://example.invalid/sample.rem")!) == nil)
    }

    @Test func fileSelectionRechecksEveryFileAndRejectsLinks() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let root = f.root.appending(path: "selection", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "Quiz.md")
        try Data("A >> B".utf8).write(to: url)
        let selection = try LearningTransferFiles.preview(root, folder: true)
        let single = try LearningTransferFiles.preview(url, folder: false)
        #expect(selection.digest == single.digest)
        #expect(try LearningTransferFiles.digest(root, folder: true) == selection.digest)
        try Data("A >> C".utf8).write(to: url)
        #expect(try LearningTransferFiles.digest(root, folder: true) != selection.digest)
        let outside = f.root.appending(path: "outside.md")
        try Data("Not selected".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "alias.md"), withDestinationURL: outside)
        #expect(throws: (any Error).self) { try LearningTransferFiles.preview(root, folder: true) }
    }

    @Test func previewIsReadOnlyAndReimportPreservesLocalHistoryAndUndoRestoresPriorValues() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let first = try f.rem("Original")
        let plan = try f.transfer.preview(first)
        #expect(try f.store.library().cards.isEmpty)
        #expect(f.notes.notes().isEmpty)
        #expect(f.copies == 0)
        try f.transfer.commit(plan, digest: first.digest)
        let original = try #require(f.store.library().cards.first)
        #expect(original.learning?.importBatchID == plan.id)
        #expect(original.reviews.count == 1)
        #expect(original.source?.kind == .note)
        #expect(try f.transfer.preview(first).isEmpty)
        let event = RecallReview(day: PlanDay(year: 2028, month: 1, day: 2), rating: .good)
        try f.store.review(original, event: event)
        let reviewed = try f.store.library()
        let next = try f.rem("Revised")
        #expect(try f.transfer.preview(next, policy: .addNew).isEmpty)
        let edit = try f.transfer.preview(next, policy: .updateText)
        #expect(edit.updatedCards == 1)
        try f.transfer.commit(edit, digest: next.digest)
        let revised = try #require(f.store.library().cards.first)
        #expect(revised.reviews == original.reviews + [event])
        #expect(revised.back == "Revised")
        #expect(try f.transfer.history().count == 2)
        #expect(try f.transfer.undo(edit.id).preserved == 0)
        #expect(try f.store.library() == reviewed)
        #expect(f.notes.notes().contains { $0.text.contains("Original") })
        #expect(try f.transfer.undo(plan.id).preserved > 0)
        #expect(try f.store.library() == reviewed)
        let owner = try #require(original.source?.id)
        #expect(f.notes.note(id: owner) != nil)
    }

    @Test func undoingAnAddedDirectionKeepsTheOriginalNoteAndCard() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let first = try f.rem("Original")
        try f.transfer.commit(f.transfer.preview(first), digest: first.digest)
        let before = try f.store.library()
        let json = """
        {"docs":[{"_id":"a","key":"Class"},{"_id":"b","key":"Question","value":"Original","parent":"a"}],
         "cards":[{"_id":"c","remId":"b","cardType":"f"},{"_id":"reverse","remId":"b","cardType":"b"}]}
        """
        let extended = try LearningTransfer.Source(data: Data(json.utf8), filename: "example.json")
        let plan = try f.transfer.preview(extended, policy: .addNew)
        #expect(plan.addedCards == 1)
        #expect(plan.batch.notes.isEmpty)
        try f.transfer.commit(plan, digest: extended.digest)
        #expect(try f.store.library().cards.count == 2)
        #expect(try f.transfer.undo(plan.id).preserved == 0)
        #expect(try f.store.library() == before)
    }

    @Test func markdownBindsPromptsAndRemovesOnlyUnchangedRowsAndFiles() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        let plan = try f.transfer.preview(input)
        try f.transfer.commit(plan, digest: input.digest)
        let library = try f.store.library()
        #expect(library.cards.count == 2)
        #expect(library.cards.allSatisfy { $0.learning?.prompt != nil })
        #expect(try f.transfer.preview(input).isEmpty)
        let file = try #require(f.store.context.fetch(FetchDescriptor<NoteAttachmentRecord>()).first)
        let url = f.attachments.fileURL(for: file)
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
        let text = try #require(f.notes.notes().first?.text)
        #expect(MarkdownText.attachmentIDs(in: text) == [file.id])
        #expect(try f.transfer.preview(input, policy: .addNew).isEmpty)
        let folder = try #require(f.notes.folders().first)
        let other = try #require(f.notes.create(text: "Keep me", folderID: folder.id))
        #expect(try f.transfer.undo(plan.id).preserved == 1)
        #expect(try f.store.library().decks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(f.notes.notes().map(\.id) == [other.id])
        #expect(f.notes.folder(id: folder.id) != nil)
        #expect(try f.transfer.history().isEmpty)
    }

    @Test func existingMediaChangedAfterPreviewBlocksAnOtherwiseValidAddition() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        let plan = try f.transfer.preview(input)
        try f.transfer.commit(plan, digest: input.digest)
        let extended = try LearningTransfer.Source(entries: [
            "Term/Quiz.md": Data("- A <> B\n![figure](chart.png)".utf8),
            "Term/chart.png": Data([1, 2, 3]),
            "Term/More.md": Data("C >> D".utf8)
        ])
        let more = try f.transfer.preview(extended, policy: .addNew)
        #expect(more.addedCards == 1)
        let url = try #require(plan.mediaURLs.first)
        try Data([3, 2, 1]).write(to: url)
        #expect(throws: RecallStore.Failure.changed) { try f.transfer.commit(more, digest: extended.digest) }
        #expect(f.copies == 1)
        #expect(try f.store.library().cards.count == 2)
        #expect(try Data(contentsOf: url) == Data([3, 2, 1]))
    }

    @Test func missingNoteIdentityCannotReactivateAnUnrelatedHiddenCard() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        let plan = try f.transfer.preview(input)
        let id = try #require(plan.batch.notes.first?.id)
        let deck = try f.store.createDeck(name: "Other")
        let storage = try RecallStorage(f.store.context)
        var archive = storage.archive
        archive.cards.append(try RecallCardBackup(id: UUID(), position: 0, deckID: deck, front: "Hidden", back: "Hidden",
                                                   source: RecallSource(kind: .note, id: id), reviews: []))
        try storage.save(archive)
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.transfer.preview(input, policy: .addNew) }
        #expect(try f.store.library().cards.isEmpty)
        #expect(f.notes.notes().isEmpty)
    }

    @Test func staleInputDestinationAndDisabledModuleCannotCommit() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        let plan = try f.transfer.preview(input)
        #expect(throws: RecallStore.Failure.changed) { try f.transfer.commit(plan, digest: Data()) }
        _ = try f.store.createDeck(name: "Later")
        #expect(throws: RecallStore.Failure.changed) { try f.transfer.commit(plan, digest: input.digest) }
        let fresh = try f.transfer.preview(input)
        f.settings.notesModuleEnabled = false
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.transfer.commit(fresh, digest: input.digest) }
        #expect(f.copies == 0)
        #expect(f.notes.notes().isEmpty)
    }

    @Test func failedOrUnencryptedSafetyCopyAndFileCollisionLeaveNoPartialImport() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        let plan = try f.transfer.preview(input)
        f.failCopy = true
        #expect(throws: (any Error).self) { try f.transfer.commit(plan, digest: input.digest) }
        f.failCopy = false
        f.plaintext = true
        #expect(throws: (any Error).self) { try f.transfer.commit(plan, digest: input.digest) }
        f.plaintext = false
        let url = try #require(plan.mediaURLs.first)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([99]).write(to: url)
        #expect(throws: (any Error).self) { try f.transfer.commit(plan, digest: input.digest) }
        #expect(try Data(contentsOf: url) == Data([99]))
        #expect(try f.store.library().decks.isEmpty)
        #expect(f.notes.notes().isEmpty)
        #expect(f.notes.folders().isEmpty)
        #expect(try f.transfer.history().isEmpty)
    }

    @Test func failedJournalReservationRollsBackStagedMediaAndPreservesExistingFile() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        let plan = try f.transfer.preview(input)
        let journal = f.transfer.journal
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: true)
        let collision = journal.appending(path: plan.id.uuidString + ".batch")
        try Data([99]).write(to: collision)
        #expect(throws: (any Error).self) { try f.transfer.commit(plan, digest: input.digest) }
        #expect(try Data(contentsOf: collision) == Data([99]))
        #expect(plan.mediaURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        #expect(try f.store.library().cards.isEmpty)
        #expect(f.notes.notes().isEmpty)
    }

    @Test func failedUndoBackupAndPrivateAncestorDoNotDeleteRows() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        let plan = try f.transfer.preview(input)
        try f.transfer.commit(plan, digest: input.digest)
        let receipt = f.transfer.journal.appending(path: plan.id.uuidString + ".batch")
        #expect(BackupCrypto.isEncrypted(try Data(contentsOf: receipt)))
        let row = try #require(f.notes.folders().first)
        f.failCopy = true
        #expect(throws: (any Error).self) { try f.transfer.undo(plan.id) }
        #expect(try f.store.library().cards.count == 2)
        f.failCopy = false
        row.roleRaw = NoteFolderRole.journal.rawValue
        try f.store.context.save()
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.transfer.undo(plan.id) }
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.transfer.preview(input) }
        #expect(try f.transfer.history().count == 1)
    }

    @Test func protectedSourcesBlockReimportAndUndoAndLaterMediaEditsSurvive() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        let plan = try f.transfer.preview(input)
        try f.transfer.commit(plan, digest: input.digest)
        let note = try #require(f.notes.notes().first)
        note.isLocked = true
        try f.store.context.save()
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.transfer.preview(input) }
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.transfer.undo(plan.id) }
        note.isLocked = false
        try f.store.context.save()
        let file = try #require(plan.mediaURLs.first)
        try Data([3, 2, 1]).write(to: file)
        #expect(try f.transfer.undo(plan.id).preserved > 0)
        #expect(try Data(contentsOf: file) == Data([3, 2, 1]))
        #expect(f.notes.note(id: note.id) != nil)
    }

    @Test(arguments: LearningPackage.Format.allCases)
    func standaloneReturnPreservesOutlineMasksHistoryAndExamAnswers(format: LearningPackage.Format) throws {
        let origin = try Fixture()
        let target = try Fixture()
        defer { origin.cleanup(); target.cleanup() }
        origin.settings.studyGoalsModuleEnabled = true
        target.settings.studyGoalsModuleEnabled = true
        let input = try origin.markdown()
        try origin.transfer.commit(origin.transfer.preview(input), digest: input.digest)
        let deck = try #require(try origin.store.library().decks.first)
        let folder = try #require(origin.notes.folders().first)
        let note = try #require(origin.notes.create(text: "Diagram", folderID: folder.id))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { canvas in
            UIColor.blue.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        let file = try origin.attachments.addImage(image, to: note.id)
        note.text += "\n" + MarkdownText.reference(for: file.id, name: "Figure", isImage: true)
        let lookup = RecallSources.Lookup(origin.store.sources)
        let selection = try lookup.selectImage(noteID: note.id, attachmentID: file.id)
        let mask = LearningMask(rect: .init(left: 500, top: 50, right: 900, bottom: 200), front: "What?", back: "Blue")
        try origin.store.saveMasks([mask], on: selection, deckID: deck.id, hideAll: true)
        let card = try #require(try origin.store.library().cards.last)
        let day = PlanDay(year: 2028, month: 1, day: 1)
        try origin.store.review(card, event: RecallReview(day: day, rating: .good, durationMilliseconds: 1_200))
        let unit = StudyUnit(title: "Unit", sources: [.note(note.id)], initialMinutes: 5, reviewMinutes: 2)
        var goal = try StudyGoalArchive(goal: StudyGoal(title: "Exam", exam: .manual(day), units: [unit],
            scopes: [.folder(folder.id), .deck(deck.id)], cardPace: StudyCardPace()))
        try goal.record(.init(unitID: unit.id, day: day, rating: .good))
        origin.store.context.insert(try StudyGoalBackup(goal).makeRecord())
        try origin.store.context.save()
        let package = try origin.transfer.package()
        let bytes = try package.encode(as: format)
        var tampered = package
        let imageIndex = try #require(tampered.attachments.firstIndex { $0.id == file.id })
        tampered.attachments[imageIndex].data.append(0)
        #expect(throws: (any Error).self) { try tampered.validate() }
        let url = origin.root.appending(path: "Transfer." + format.rawValue)
        try bytes.write(to: url)
        guard case .standalone(let restored, let digest) = try LearningTransferFiles.selection(url, folder: false) else {
            Issue.record("Expected a complete learning archive")
            return
        }
        #expect(try LearningTransferFiles.digest(url, folder: false) == digest)
        let plan = try target.transfer.preview(restored, digest: digest)
        #expect(plan.batch.media.count == 2)
        #expect(plan.batch.goals?.count == 1)
        #expect(try target.store.library().cards.isEmpty)
        target.failCopy = true
        #expect(throws: (any Error).self) { try target.transfer.commit(plan, digest: digest) }
        #expect(try StudyGoalBackup.collect(in: target.store.context).isEmpty)
        target.failCopy = false
        try target.transfer.commit(plan, digest: digest)
        #expect(try target.store.library() == origin.store.library())
        #expect(try target.transfer.package() == package)
        #expect(try target.transfer.preview(restored, digest: digest).isEmpty)
        #expect(try target.transfer.undo(plan.id).preserved == 0)
        #expect(try StudyGoalBackup.collect(in: target.store.context).isEmpty)
        #expect(try target.store.library().cards.isEmpty)
        #expect(target.notes.notes().isEmpty)
        #expect(plan.mediaURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test func exportingLinkedOutlineRechecksTaskVisibility() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        try f.transfer.commit(f.transfer.preview(input), digest: input.digest)
        let note = try #require(f.notes.notes().first)
        let task = TaskID(source: .local, rawValue: UUID().uuidString)
        var document = try JSONDecoder().decode(LearningDocument.self, from: #require(note.learningData))
        document.taskID = task
        note.learningData = try JSONEncoder().encode(document)
        try f.store.context.save()
        var transfer = f.transfer
        transfer.allowsExternalSource = { $0 == .task(task) }
        let preview = try transfer.exportPreview(.json)
        #expect(preview.notes == 1)
        transfer.allowsExternalSource = { _ in false }
        #expect(throws: RecallStore.Failure.changed) { try transfer.exportData(preview) }
        let filtered = try transfer.package()
        #expect(filtered.excluded && filtered.notes.isEmpty && filtered.recall.cards.isEmpty)
        #expect(filtered.attachments.isEmpty)
    }

    @Test func standaloneFiltersProtectedDependenciesAndRejectsStaleExport() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        try f.transfer.commit(f.transfer.preview(input), digest: input.digest)
        let preview = try f.transfer.exportPreview(.json)
        let note = try #require(f.notes.notes().first)
        let deck = try f.store.createDeck(name: "Public")
        _ = try f.store.createCard(deckID: deck, front: "Password: hidden", back: "Value")
        _ = try f.store.createCard(deckID: deck, front: "Safe", back: "Value")
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.store.exportArchive(as: .json) }
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.store.exportSides(deckID: deck, as: .anki) }
        note.isLocked = true
        try f.store.context.save()
        let safe = try f.transfer.package()
        #expect(safe.excluded)
        #expect(safe.notes.isEmpty && safe.attachments.isEmpty)
        #expect(try safe.recall.library().cards.map(\.front) == ["Safe"])
        #expect(throws: RecallStore.Failure.changed) { try f.transfer.exportData(preview) }
        note.isLocked = false
        let folder = try #require(f.notes.folders().first)
        folder.roleRaw = NoteFolderRole.journal.rawValue
        try f.store.context.save()
        #expect(try f.transfer.package().notes.isEmpty)
    }

    @Test func standaloneRejectsCorruptFilesInvalidBindingsAndConflictingDestinations() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let input = try f.markdown()
        try f.transfer.commit(f.transfer.preview(input), digest: input.digest)
        let package = try f.transfer.package()
        for format in LearningPackage.Format.allCases {
            var bytes = try package.encode(as: format)
            bytes[bytes.count / 2] ^= 1
            #expect(throws: (any Error).self) { try LearningPackage.decode(bytes) }
        }
        let data = try package.encode(as: .json)
        var fields = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["header"] = ["format": "tagwerk.learning", "version": 2]
        let future = try JSONSerialization.data(withJSONObject: fields)
        #expect(throws: LearningPackage.Failure.unsupportedVersion) { try LearningPackage.decode(future) }
        var invalid = package
        invalid.folders[0].parentID = invalid.folders[0].id
        #expect(throws: (any Error).self) { try invalid.validate() }
        invalid = package
        invalid.notes[0].isLocked = true
        #expect(throws: (any Error).self) { try invalid.validate() }
        invalid = package
        invalid.attachments[0].noteID = UUID()
        #expect(throws: (any Error).self) { try invalid.validate() }
        invalid = package
        invalid.recall.version = 3
        #expect(throws: (any Error).self) { try invalid.validate() }
        invalid = package
        invalid.notes[0].text += " changed"
        #expect(throws: (any Error).self) { try invalid.validate() }
        let note = try #require(f.notes.notes().first)
        note.text += " local"
        try f.store.context.save()
        #expect(throws: (any Error).self) { try f.transfer.preview(package, digest: Data()) }
        #expect(note.text.hasSuffix(" local"))
    }

    @Test func laterExamAnswerProtectsImportedMaterialAndDisabledGoalsRejectCommit() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        f.settings.studyGoalsModuleEnabled = true
        let day = PlanDay(year: 2028, month: 1, day: 1)
        let unit = StudyUnit(title: "Unit", initialMinutes: 5, reviewMinutes: 2)
        let deck = RecallDeckBackup(id: UUID(), position: 0, name: "Study")
        let goal = try StudyGoalArchive(goal: StudyGoal(title: "Exam", exam: .manual(day), units: [unit],
                                                        scopes: [.deck(deck.id)]))
        var package = LearningPackage()
        package.recall.decks = [deck]
        package.recall.cards = [try RecallCardBackup(id: UUID(), position: 0, deckID: deck.id, front: "A", back: "B",
                                                      source: nil, reviews: [])]
        package.goals = [try StudyGoalBackup(goal)]
        let digest = CloudSnapshot.digest(try package.encode(as: .json))
        let plan = try f.transfer.preview(package, digest: digest)
        f.settings.studyGoalsModuleEnabled = false
        #expect(throws: RecallStore.Failure.changed) { try f.transfer.commit(plan, digest: digest) }
        f.settings.studyGoalsModuleEnabled = true
        try f.transfer.commit(plan, digest: digest)
        let goals = StudyGoalStore(context: f.store.context, settings: f.settings)
        _ = try goals.record(.init(unitID: unit.id, day: day, rating: .good), in: goal)
        #expect(try f.transfer.undo(plan.id).preserved == 3)
        #expect(try goals.load().first?.answers.count == 1)
        #expect(try f.store.library().cards.count == 1)
    }

    @Test func pausedFoldersAndAccessibleExternalExamReferencesRoundTripWithoutEnablingStudy() throws {
        let f = try Fixture()
        let target = try Fixture()
        defer { f.cleanup(); target.cleanup() }
        f.settings.studyGoalsModuleEnabled = true
        target.settings.studyGoalsModuleEnabled = true
        let folder = try f.notes.createFolder(name: "Paused")
        try f.notes.setLearningFolder(folder.id, paused: true)
        let child = try f.notes.createFolder(name: "Child", parentID: folder.id)
        let note = try #require(f.notes.create(text: "Subject", folderID: child.id))
        _ = f.notes.create(text: "Unrelated")
        let task = TaskID(source: .local, rawValue: UUID().uuidString)
        let goal = try StudyGoalArchive(goal: StudyGoal(title: "Exam", exam: .manual(.init(year: 2029, month: 4, day: 1)),
            units: [], scopes: [.task(task), .note(note.id)]))
        f.store.context.insert(try StudyGoalBackup(goal).makeRecord())
        try f.store.context.save()
        #expect(try f.transfer.package().goals.isEmpty)
        var transfer = f.transfer
        transfer.allowsExternalSource = { $0 == .task(task) }
        let value = try transfer.package()
        #expect(value.folders.map(\.id) == [folder.id, child.id])
        #expect(value.notes.map(\.id) == [note.id])
        #expect(try value.goals.first?.archive() == goal)
        let digest = CloudSnapshot.digest(try value.encode(as: .json))
        let plan = try target.transfer.preview(value, digest: digest)
        try target.transfer.commit(plan, digest: digest)
        #expect(LearningFolders.choices(target.notes.folders()).isEmpty)
        #expect(try target.transfer.undo(plan.id).preserved == 0)
    }

    @Test func excludedDocumentLinksCannotDiscloseLockedIDsOrBeRevivedOnReturn() throws {
        let f = try Fixture()
        let target = try Fixture()
        defer { f.cleanup(); target.cleanup() }
        let folder = try f.notes.createFolder(name: "Public")
        try f.notes.setLearningFolder(folder.id, paused: false)
        let hidden = try #require(f.notes.create(text: "Protected", folderID: folder.id))
        let link = LearningLink.document(hidden.id, label: "Secret label")
        let middle = try #require(f.notes.create(text: link, folderID: folder.id))
        _ = f.notes.create(text: LearningLink.document(middle.id, label: "Reference"), folderID: folder.id)
        let deck = try f.store.createDeck(name: "Study")
        _ = try f.store.createCard(deckID: deck, front: link, back: "Answer")
        let value = try f.transfer.package()
        #expect(value.notes.count == 3)
        _ = target.notes.create(text: link)
        #expect(throws: (any Error).self) { try target.transfer.preview(value, digest: Data()) }
        hidden.isLocked = true
        try f.store.context.save()
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.store.exportArchive(as: .json) }
        let filtered = try f.transfer.package()
        #expect(filtered.excluded)
        #expect(filtered.notes.isEmpty && filtered.recall.cards.isEmpty)
        let data = try filtered.encode(as: .markdown)
        #expect(data.range(of: Data(hidden.id.uuidString.utf8)) == nil)
        #expect(data.range(of: Data("Secret label".utf8)) == nil)
    }
}

extension LearningTransferTests {
    @Test func imageSiblingsShareOneVerifiedNoteAcrossImportsAndUndo() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let reader = LearningImportTests()
        let input = try LearningTransfer.Source(entries: reader.imageEntries())
        let plan = try f.transfer.preview(input)
        #expect(plan.addedCards == 1)
        #expect(plan.batch.notes.count == 1)
        #expect(plan.batch.media.count == 1)
        let file = try #require(plan.mediaURLs.first)
        try f.transfer.commit(plan, digest: input.digest)
        let original = try f.store.library()
        let card = try #require(original.cards.first)
        let source = try #require(card.source)
        let value = try #require(card.learning?.occlusion)
        #expect(value.attachmentID == plan.batch.media.first?.metadata.id)
        #expect(plan.batch.media.first?.metadata.noteID == source.id)
        let lookup = RecallSources.Lookup(f.store.sources)
        let selected = try lookup.selectImage(noteID: source.id, attachmentID: value.attachmentID)
        #expect(selected.digest == value.digest)
        #expect(lookup.image(selected) != nil)
        #expect(try f.transfer.preview(input, policy: .addNew).isEmpty)
        let more = try LearningTransfer.Source(entries: reader.imageEntries(additionalSQL:
            "INSERT INTO cards VALUES (11,1,1,0,0,0,0,0);"))
        let addition = try f.transfer.preview(more, policy: .addNew)
        #expect(addition.addedCards == 1)
        #expect(addition.batch.notes.isEmpty)
        #expect(addition.batch.media.isEmpty)
        #expect(addition.reusedMedia.count == 1)
        try f.transfer.commit(addition, digest: more.digest)
        let library = try f.store.library()
        #expect(library.cards.count == 2)
        #expect(library.cards.allSatisfy { $0.source == source && $0.learning?.occlusion?.attachmentID == value.attachmentID })
        #expect(try f.transfer.preview(more, policy: .updateText).isEmpty)
        #expect(try f.transfer.undo(addition.id).preserved == 0)
        #expect(try f.store.library() == original)
        #expect(try f.transfer.undo(plan.id).preserved == 0)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(f.notes.notes().isEmpty)
    }

    @Test func reimportCannotRetargetMasksOrReuseAnAlteredImage() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let reader = LearningImportTests()
        let input = try LearningTransfer.Source(entries: reader.imageEntries())
        let plan = try f.transfer.preview(input)
        try f.transfer.commit(plan, digest: input.digest)
        let changed = LearningImportTests.thirdMask.replacingOccurrences(of: "top=.125", with: "top=.2")
        let revised = try LearningTransfer.Source(entries: reader.imageEntries(masks: changed, header: "Changed"))
        #expect(try f.transfer.preview(revised, policy: .updateText).isEmpty)
        let more = try LearningTransfer.Source(entries: reader.imageEntries(additionalSQL:
            "INSERT INTO cards VALUES (11,1,1,0,0,0,0,0);"))
        let addition = try f.transfer.preview(more, policy: .addNew)
        let file = try #require(plan.mediaURLs.first)
        try Data(repeating: 0, count: try #require(LearningImportTests.maskImage).count).write(to: file)
        #expect(throws: RecallStore.Failure.changed) { try f.transfer.commit(addition, digest: more.digest) }
        #expect(try f.transfer.preview(more, policy: .addNew).isEmpty)
        #expect(try f.store.library().cards.isEmpty)
    }
}
