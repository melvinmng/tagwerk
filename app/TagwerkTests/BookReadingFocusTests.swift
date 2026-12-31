import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct BookReadingFocusTests {
    private let day = PlanDay(year: 2026, month: 12, day: 31)
    private let calendar = Calendar(identifier: .gregorian)
    private let clock = FocusTestClock()
    private let activity = FakeFocusActivity()
    private let notifications = FakeFocusNotifications()
    private let container: ModelContainer
    private let store: FocusStore
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = FocusStore(context: container.mainContext)
    }

    private func timer() -> FocusTimerModel {
        FocusTimerModel(store: store, settings: { .init() }, activity: activity, notifications: notifications,
                        now: { [clock] in clock.now }, wakesAtPhaseEnd: false)
    }

    private func install(_ character: String, in library: BookLibrary) throws -> ReadingBook {
        let file = library.temporary()
        try Data(character.utf8).write(to: file)
        let book = ReadingBook(id: String(repeating: character, count: 64), title: "Private title", pages: 20, last: 20,
                               chapters: [.init(title: "Private chapter", start: 1)], position: .init(read: 0, next: day, budget: 4))
        try library.install(book, copy: file)
        return book
    }

    @Test func pauseRelaunchAndEarlyStopAccumulateOnlyConfirmedWork() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let book = try install("a", in: library)
        let other = try install("b", in: library)
        let initial = try library.backupMetadata()
        let first = timer()
        library.readingTimer = first
        try await library.startReading(book, on: day)
        let id = try #require(library.readingFocusID(for: book.id))
        #expect(first.session?.readingID == id && first.session?.taskKey == nil && !first.isPresented)
        #expect(activity.latest?.phaseSeconds == 480 && activity.latest?.hasTask == false)
        #expect(activity.latest?.title == String(localized: "Lesefokus"))
        #expect(notifications.pending?.taskTitle == activity.latest?.title)
        #expect(try library.backupMetadata() == initial)
        clock.advance(minutes: 0.5)
        await first.handle(.togglePause, for: try #require(first.session?.id))
        #expect(activity.latest?.pausedRemaining == 450)
        clock.advance(minutes: 15)
        let restored = BookLibrary(folder: folder)
        let focus = timer()
        restored.readingTimer = focus
        await focus.restore()
        #expect(focus.session?.readingID == id && activity.started.count == 1)
        try await restored.finishReading(other, through: 4, on: day, calendar: calendar)
        #expect(restored.book(other.id)?.position.readingSeconds == nil && focus.isRunning)
        await focus.stop()
        #expect(restored.book(book.id) == book)
        #expect(try focus.readingSeconds(for: id) == 30)
        try await restored.startReading(book, on: day)
        clock.advance(minutes: 2)
        await focus.pause()
        clock.advance(minutes: 4)
        await focus.resume()
        clock.advance(minutes: 1)
        try await restored.finishReading(book, through: 3, on: day, calendar: calendar)
        #expect(!focus.isRunning && !activity.isActive && notifications.pending == nil)
        let saved = try #require(BookLibrary(folder: folder).book(book.id))
        #expect(saved.position.read == 3 && saved.readingSeconds(on: day) == 210)
        #expect(saved.readingMeasurements == .init(sections: 1, pages: 3, seconds: 210))
        #expect(restored.readingFocusID(for: book.id) == nil)
        restored.update(saved) { $0.undo() }
        #expect(restored.book(book.id) == book && restored.readingFocusID(for: book.id) == nil)
    }

    @Test func followUpAndControlStopSurviveBookmarkAndFailedWriteWithoutDoubleCounting() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let book = try install("a", in: library)
        let focus = timer()
        library.readingTimer = focus
        try await library.startReading(book, on: day)
        let id = try #require(focus.session?.readingID)
        clock.advance(minutes: 12)
        await focus.handle(.keepGoing, for: try #require(focus.session?.id))
        #expect(focus.session?.readingID == id)
        clock.advance(minutes: 2)
        #expect(await focus.setRunning(false))
        try library.saveUpdate(book) { $0.lastViewedPage = 3 }
        let latest = try #require(library.book(book.id))
        await #expect(throws: BookLibrary.UpdateFailure.changed) {
            try await library.finishReading(book, through: 4, on: day, calendar: calendar)
        }
        let moved = folder.appendingPathExtension("moved")
        try FileManager.default.moveItem(at: folder, to: moved)
        defer { try? FileManager.default.removeItem(at: moved) }
        await #expect(throws: BookLibrary.UpdateFailure.self) {
            try await library.finishReading(latest, through: 4, on: day, calendar: calendar)
        }
        #expect(library.book(book.id) == latest && library.readingFocusID(for: book.id) == id)
        try FileManager.default.moveItem(at: moved, to: folder)
        try await library.finishReading(latest, through: 4, on: day, calendar: calendar)
        #expect(library.book(book.id)?.readingSeconds(on: day) == 600)
    }

    @Test func plainRestorePreservesOnlyPendingReadingIntervalsAcrossRelaunch() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let book = try install("a", in: library)
        let focus = timer()
        library.readingTimer = focus
        let context = container.mainContext
        let backup = try BackupService(context: context, settings: AppSettings.current(in: context),
                                       keyStore: .inMemory(), safetyCopyDirectory: folder.appending(path: "copies"), books: library)
        let empty = try backup.inspect(backup.makeBackupData())
        try await library.startReading(book, on: day)
        let id = try #require(focus.session?.readingID)
        clock.advance(minutes: 0.5)
        await focus.stop()
        let plain = try backup.makeBackupData()
        let text = String(decoding: plain, as: UTF8.self)
        for value in [book.id, book.title, book.chapters[0].title, id.uuidString, "readingID", "readingFocusIDs"] {
            #expect(!text.contains(value))
        }
        let older = try backup.inspect(plain)
        let portable = try #require(older.entities.focusSessions?.first)
        #expect(portable.title.isEmpty && portable.taskKey == nil && portable.blockEventID == nil)
        #expect(portable.makeRecord().readingID == nil)
        try await library.startReading(book, on: day)
        clock.advance(minutes: 2)
        await focus.stop()
        await focus.start(task: nil, block: nil)
        clock.advance(minutes: 3)
        await focus.stop()

        // The archive collides with one interval and omits the other. Neither may be lost or counted twice.
        try backup.restoreSavingSafetyCopy(older)
        #expect(store.finishedSessions().count == 2)
        #expect(try focus.readingSeconds(for: id) == 150)
        try backup.restore(empty)
        let restored = BookLibrary(folder: folder)
        let reopened = timer()
        restored.readingTimer = reopened
        #expect(restored.readingFocusID(for: book.id) == id)
        #expect(store.finishedSessions().count == 2)
        #expect(try reopened.readingSeconds(for: id) == 150)
        try await restored.finishReading(book, through: 3, on: day, calendar: calendar)
        #expect(restored.book(book.id)?.readingSeconds(on: day) == 150)
        let current = try BackupService(context: context, settings: AppSettings.current(in: context),
                                        keyStore: .inMemory(), books: restored)
        try current.restore(empty)
        #expect(store.finishedSessions().isEmpty)
    }

    @Test(arguments: [true, false])
    func followUpRechecksThePlanAfterTimerTeardown(delete: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let book = try install("a", in: library)
        let focus = timer()
        library.readingTimer = focus
        try await library.startReading(book, on: day)
        focus.isPresented = true
        clock.advance(minutes: 9)
        let gate = Gate()
        activity.endGate = gate
        let continuation = Task { await focus.finish(.keepGoing) }
        await gate.waitUntilEntered()
        library.update(book, activate: false, delete: delete)
        gate.open()
        await continuation.value
        #expect(library.readingFocusID(for: book.id) == nil)
        #expect(!focus.isRunning && !focus.isPresented && store.openSessions().isEmpty)
        #expect(activity.started.count == 1 && !activity.isActive && notifications.pending == nil)
    }

    @Test func planChangesOnlyReleaseTheAssociatedTimer() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let book = try install("a", in: library)
        let other = try install("b", in: library)
        let focus = timer()
        library.readingTimer = focus
        try await library.startReading(book, on: day)
        let id = try #require(focus.session?.readingID)
        library.update(other, activate: false)
        #expect(library.readingFocusID(for: book.id) == id && focus.session?.readingID == id)
        library.update(book, activate: false)
        await waitUntil { !focus.isRunning && !self.activity.isActive }
        #expect(!focus.isRunning && !activity.isActive && library.readingFocusID(for: book.id) == nil)
        #expect(library.book(book.id) == book)
        library.resume(book, on: day)
        try await library.startReading(book, on: day)
        #expect(focus.session?.readingID != id)
        clock.advance(minutes: 1)
        library.update(book) { $0.change { $0.budget = 2 } }
        await waitUntil { !focus.isRunning }
        #expect(!focus.isRunning && library.readingFocusID(for: book.id) == nil)
        #expect(library.book(book.id)?.readingMeasurements == .init())
    }

    @Test func markingReadBeforeForegroundRestoreUsesTheOpenTimer() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let book = try install("a", in: library)
        let first = timer()
        library.readingTimer = first
        try await library.startReading(book, on: day)
        clock.advance(minutes: 1.5)
        let second = timer()
        library.readingTimer = second
        #expect(!second.canStartReading)
        try await library.finishReading(book, through: 4, on: day, calendar: calendar)
        #expect(!second.isRunning && !activity.isActive)
        #expect(library.book(book.id)?.readingSeconds(on: day) == 90)
    }

    @Test func unrelatedFocusSkipAndDiscardNeverSupplyReadingEvidence() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let book = try install("a", in: library)
        let focus = timer()
        library.readingTimer = focus
        await focus.start(task: nil, block: nil)
        let existing = try #require(focus.session)
        await #expect(throws: BookLibrary.UpdateFailure.changed) {
            try await library.startReading(book, on: day)
        }
        #expect(focus.session == existing && library.readingFocusID(for: book.id) == nil)
        await focus.stop()
        try await library.startReading(book, on: day)
        clock.advance(minutes: 2)
        await focus.stop()
        try library.setReadingFocusID(nil, for: book)
        try await library.startReading(book, on: day)
        clock.advance(minutes: 1)
        try await library.finishReading(book, through: nil, on: day, calendar: calendar)
        let skipped = try #require(library.book(book.id))
        #expect(skipped.position.skipped && skipped.readingMeasurements == .init())
        #expect(!focus.isRunning && library.readingFocusID(for: book.id) == nil)
    }
}
