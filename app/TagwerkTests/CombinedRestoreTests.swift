import Foundation
import SwiftData
import TagwerkCore
import Testing
import UniformTypeIdentifiers
@testable import Tagwerk

@MainActor
struct CombinedRestoreTests {
    private static let bookBytes = Data("Synthetic local book".utf8)

    /// Keep value snapshots independent of the SwiftData objects deleted during replacement.
    @MainActor
    private struct Device {
        let root: URL
        let container: ModelContainer
        let settings: AppSettings
        let keys = BackupKeyStore.inMemory()
        let files: NoteAttachmentStore
        let books: BookLibrary
        let profiles: FocusProfileStore

        let note: NoteBackup
        let attachment: NoteAttachmentBackup
        let account: FinanceAccountBackup
        let finance: FinanceSettingsBackup
        let night: Night
        let foreignNight: Night
        let experiments: [ExperimentBackup]
        let metadata: ReadingLibraryBackup
        let readingDraft = UUID()
        let goal: StudyGoalBackup
        let recall: RecallArchive
        let profile: FocusProfile
        let selection = UUID()
        let sessionID = UUID()
        let decision: DecisionCard
        let playbook: PlaybookBackup
        let alarm: WakePlan

        init(root: URL, incoming: Bool) throws {
            self.root = root
            let name = incoming ? "Incoming" : "Original"
            let day = PlanDay(year: 2028, month: 2, day: 29)
            let now = testNow()
            let container = try ModelContainerFactory.make(inMemory: true)
            self.container = container
            let context = container.mainContext
            let settings = try AppSettings.current(in: context)
            self.settings = settings
            settings.notesModuleEnabled = true
            settings.recallModuleEnabled = true
            settings.studyGoalsModuleEnabled = !incoming
            settings.booksModuleEnabled = !incoming
            settings.experimentsModuleEnabled = incoming
            settings.noteLockEnabled = incoming
            settings.noteLockPrivateFolders = !incoming
            settings.decisionsModuleEnabled = !incoming
            settings.decisionReviewNotifications = !incoming
            settings.decisionLockEnabled = incoming
            settings.financeEnabled = true
            settings.financeInBackup = incoming
            settings.financeLockEnabled = !incoming
            settings.financeBufferCents = incoming ? 125 : 350
            finance = FinanceSettingsBackup(settings)
            let account = FinanceAccountRecord(name: "\(name) account", kind: .cash, createdAt: now)
            context.insert(account)
            self.account = FinanceAccountBackup(account)

            let note = NoteRecord(text: "\(name) source", now: now)
            note.isLocked = incoming
            context.insert(note)
            self.note = NoteBackup(note)
            files = NoteAttachmentStore(context: context, directory: root.appending(path: "files"), now: { now })
            let bytes = Data("\(name) attachment".utf8)
            let file = try files.addData(bytes, fileName: "source.txt", type: .plainText, role: .plain, to: note.id)
            attachment = NoteAttachmentBackup(file, data: bytes)

            // Both devices own the same file, with different progress and chapter metadata.
            books = BookLibrary(folder: root.appending(path: "books"))
            let copy = books.temporary()
            try CombinedRestoreTests.bookBytes.write(to: copy)
            var book = ReadingBook(id: try BookPDF.digest(copy), title: name, pages: 24, last: 22,
                                   chapters: [.init(title: name, start: 1)], position: .init(read: 0, next: day))
            book.recordSession(through: incoming ? 7 : 3, on: day, calendar: testCalendar(), readingSeconds: incoming ? 420 : 180)
            try books.install(book, copy: copy)
            try books.setReadingFocusID(readingDraft, for: book)
            metadata = try books.backupMetadata()

            let unit = StudyUnit(title: name, sources: [.note(note.id), .book(id: book.id, chapterID: book.chapters[0].id)],
                                 initialMinutes: 30, reviewMinutes: 5)
            let exam = StudyGoal(title: name, exam: .manual(day.adding(days: 10, calendar: testCalendar())), units: [unit])
            var archive = try StudyGoalArchive(goal: exam)
            try archive.record(.init(unitID: unit.id, day: day, rating: .again))
            goal = try StudyGoalBackup(archive)
            context.insert(goal.makeRecord())
            let deck = RecallDeckBackup(id: UUID(), position: 0, name: name)
            let card = try RecallCardBackup(id: UUID(), position: 0, deckID: deck.id, front: name, back: "Answer",
                                            source: RecallSource(kind: .note, id: note.id), reviews: [.init(day: day, rating: .hard)])
            recall = RecallArchive(decks: [deck], cards: [card])
            context.insert(deck.makeRecord())
            context.insert(card.makeRecord())

            night = Night(start: now, end: now.addingTimeInterval(3600), snores: incoming ? 3 : 1, timeZoneID: "Europe/Berlin")
            context.insert(SleepNightRecord(night))
            foreignNight = Night(start: now, end: now.addingTimeInterval(7200), snores: nil)
            let foreign = SleepNightRecord(foreignNight)
            foreign.sourceRaw = "healthKit"
            context.insert(foreign)

            profiles = FocusProfileStore(file: root.appending(path: "profiles.json"))
            profile = try profiles.save(FocusProfile(name: name), selectionID: selection)
            try profiles.select(.focusFilter(profile.id))
            let run = FocusProfileRun(name: name, load: .high, selectionID: selection)
            context.insert(FocusSessionRecord(id: sessionID, taskKey: nil, blockEventID: nil, title: name,
                                              state: .init(start: now, settings: profile.timer), profile: run))
            var decision = DecisionTransferTests.card(project: incoming ? .local : .remindersList("device-only-list"))
            if incoming { decision.review = DecisionTransferTests.review(true) }
            self.decision = decision
            context.insert(try DecisionRecord(card: decision))

            let template = PlaybookTemplate(title: name, steps: [.init(title: "Prepare", offsetDays: -2),
                                                                 .init(title: "Review", offsetDays: 1)], holidays: [day])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let record = PlaybookRecord(id: template.id, payload: try encoder.encode(template))
            playbook = PlaybookBackup(record)
            context.insert(record)
            alarm = WakePlan(title: name, time: incoming ? 420 : 510, date: now)
            try context.save()
            try ExperimentSamples.insert(in: container)
            experiments = try ExperimentBackup.collect(in: context)
            try #require(experiments.count == 2)
        }

        func service(restoreAlarms: @escaping @MainActor ([WakePlan]) throws -> Void = { _ in },
                     afterRestore: @escaping @MainActor () -> Void = {}) -> BackupService {
            BackupService(context: container.mainContext, settings: settings, attachments: files, keyStore: keys,
                          safetyCopyDirectory: root.appending(path: "copies"), canProtectNotes: { true },
                          books: books, focusProfiles: profiles, wakePlansProvider: { [alarm] }, wakePlansRestorer: restoreAlarms,
                          afterRestore: afterRestore)
        }
    }

    private func key(_ password: String, saltByte: UInt8) -> BackupCrypto.KeyMaterial {
        let salt = Data(repeating: saltByte, count: 16)
        return .init(key: BackupCrypto.deriveKey(password: password, salt: salt, iterations: 1_000), salt: salt, iterations: 1_000)
    }

    @Test(arguments: [false, true], [false, true])
    func settingsImportCommitsOrRecoversAllGroups(localPassword: Bool, failAlarms: Bool) throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Device(root: root.appending(path: "source"), incoming: true)
        let target = try Device(root: root.appending(path: "target"), incoming: false)
        let writer = source.service()
        let password = "Synthetic import password"
        try writer.enableEncryption(with: key(password, saltByte: 1))
        let data = try writer.makeBackupFile(includePrivate: true).data
        var attempts = 0
        var checkedReplacement = false
        var afterRestoreCalls = 0
        let reader = target.service(restoreAlarms: { plans in
            attempts += 1
            #expect(plans == [source.alarm])
            #expect(afterRestoreCalls == 0)
            // The new library is staged on disk but must not be published before the alarm commit.
            #expect(try target.books.backupMetadata() == target.metadata)
            #expect(target.books.pendingReadingIDs == [target.readingDraft])
            try verify(target, matches: source, imported: true, localPassword: localPassword)
            checkedReplacement = true
            if failAlarms { throw CocoaError(.fileWriteOutOfSpace) }
        }, afterRestore: { afterRestoreCalls += 1 })
        let localKey = localPassword ? key("Synthetic device password", saltByte: 2) : nil
        if let localKey { try reader.enableEncryption(with: localKey) }
        #expect(throws: BackupService.BackupError.passwordRequired) { try reader.inspectFile(data) }
        let incoming = try reader.inspectFile(data, password: password)
        let result = BackupSettingsView.performRestore(incoming, service: reader)
        let message = BackupService.message(for: .wakePlansRestoreFailed)
        #expect(result == (failAlarms ? .failed(message) : .restored))
        if failAlarms { #expect(result.message(decisionsExcludedFromCopy: !localPassword) == message) }
        #expect(attempts == 1 && checkedReplacement && afterRestoreCalls == 1)
        #expect(target.keys.material() == localKey)
        let expected = failAlarms ? target : source
        try verify(target, matches: expected, imported: !failAlarms, localPassword: localPassword)
        #expect(try target.books.backupMetadata() == expected.metadata)
        #expect(target.books.pendingReadingIDs == (failAlarms ? [target.readingDraft] : []))
        try verifySafetyCopy(reader, original: target, encrypted: localPassword)
    }

    /// Read committed rows and reopen both file stores so a stale object cannot satisfy rollback checks.
    private func verify(_ target: Device, matches expected: Device, imported: Bool, localPassword: Bool) throws {
        let context = ModelContext(target.container)
        let settings = try #require(try context.fetch(FetchDescriptor<AppSettings>()).first)
        #expect(settings.backupEncryptionEnabled == localPassword)
        #expect(settings.notesModuleEnabled == true)
        #expect(settings.noteLockEnabled == imported && settings.noteLockPrivateFolders)
        #expect(settings.decisionLockEnabled == imported)
        #expect(settings.decisionsModuleEnabled == !imported && settings.decisionReviewNotifications == !imported)
        #expect(settings.experimentsModuleEnabled == imported)
        #expect(settings.booksModuleEnabled && settings.studyGoalsModuleEnabled && settings.recallModuleEnabled)
        #expect(FinanceSettingsBackup(settings) == expected.finance)
        #expect(try context.fetch(FetchDescriptor<FinanceAccountRecord>()).map(FinanceAccountBackup.init) == [expected.account])
        #expect(try context.fetch(FetchDescriptor<NoteRecord>()).map(NoteBackup.init) == [expected.note])
        let files = try context.fetch(FetchDescriptor<NoteAttachmentRecord>()).map { file in
            try NoteAttachmentBackup(file, data: Data(contentsOf: target.files.fileURL(for: file)))
        }
        #expect(files == [expected.attachment])
        #expect(try SleepHistoryStore(context: context).nights() == [expected.night])
        let foreign = try context.fetch(FetchDescriptor<SleepNightRecord>()).filter { $0.sourceRaw == "healthKit" }
        #expect(foreign.map(\.night) == [target.foreignNight])
        #expect(try ExperimentBackup.collect(in: context) == expected.experiments)
        #expect(try StudyGoalBackup.collect(in: context) == [expected.goal])
        #expect(try RecallStorage(context).archive == expected.recall)
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let sources = RecallSources(notes: NoteStore(context: context), lock: lock, books: target.books, settings: settings)
        let visible = try RecallStore(context: context, sources: sources).library()
        #expect(visible.cards.map(\.id) == (imported ? [] : expected.recall.cards.map(\.id)))
        let decisions = try context.fetch(FetchDescriptor<DecisionRecord>()).map { try $0.card() }
        #expect(decisions == [expected.decision])
        let playbook = imported ? try expected.playbook.canonicalized() : expected.playbook
        #expect(try PlaybookBackup.collect(in: context) == [playbook])

        let books = BookLibrary(folder: target.root.appending(path: "books"))
        #expect(try books.backupMetadata() == expected.metadata)
        #expect(books.pendingReadingIDs == (imported ? [] : [target.readingDraft]))
        let book = try #require(expected.metadata.books.first)
        #expect(try Data(contentsOf: books.file(book.id)) == Self.bookBytes)
        for store in [target.profiles, FocusProfileStore(file: target.root.appending(path: "profiles.json"))] {
            #expect(store.catalog.profiles == [expected.profile])
            #expect(store.selectionID(for: expected.profile) == (imported ? nil : target.selection))
            #expect(store.preferred == (imported ? nil : target.profile))
            #expect(store.usesFocusFilter == !imported)
        }
        let sessions = try context.fetch(FetchDescriptor<FocusSessionRecord>())
        #expect(sessions.map(\.id) == [target.sessionID])
        #expect(sessions.first?.isRunning == true && sessions.first?.profile?.selectionID == target.selection)
    }

    private func verifySafetyCopy(_ service: BackupService, original: Device, encrypted: Bool) throws {
        let copies = service.safetyCopies()
        try #require(copies.count == 1)
        let data = try service.safetyCopyData(copies[0])
        #expect(BackupCrypto.isEncrypted(data) == encrypted)
        let json = try original.keys.material().map { try BackupCrypto.decrypt(data, key: $0.key) } ?? data
        for marker in [original.readingDraft.uuidString, original.selection.uuidString, original.sessionID.uuidString,
                       original.foreignNight.id.uuidString, "device-only-list", "noteLockEnabled", "decisionReviewNotifications"] {
            #expect(json.range(of: Data(marker.utf8)) == nil)
        }
        let copy = try service.inspectFile(data)
        let rows = copy.entities
        #expect(rows.wakePlans == [original.alarm])
        #expect(rows.notes == [original.note] && rows.noteAttachments == [original.attachment])
        #expect(rows.financeAccounts == (encrypted ? [original.account] : []))
        #expect(rows.financeSettings == (encrypted ? original.finance : nil))
        #expect(copy.readingLibrary == (encrypted ? original.metadata : nil))
        #expect(rows.sleepNights?.map(\.night) == (encrypted ? [original.night] : nil))
        #expect(rows.experiments == (encrypted ? original.experiments : nil))
        #expect(rows.studyGoals == (encrypted ? [original.goal] : nil))
        #expect(rows.recall == (encrypted ? original.recall : nil))
        #expect(rows.focusProfiles?.profiles == (encrypted ? [original.profile] : nil))
        let decisions = DecisionArchive(decisionsModuleEnabled: true, records: [DecisionBackup(original.decision)])
        #expect(rows.decisions == (encrypted ? decisions : nil))
        let template = try original.playbook.canonicalized()
        #expect(rows.playbooks == (encrypted ? [template] : nil))
    }
}
