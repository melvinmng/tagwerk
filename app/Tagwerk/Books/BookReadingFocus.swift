import Foundation
import TagwerkCore

extension BookLibrary {
    func startReading(_ book: ReadingBook, on day: PlanDay) async throws(UpdateFailure) {
        guard let focus = readingTimer, focus.canStartReading, book.due(day),
              let minutes = book.readingTimerMinutes else { throw .changed }
        let id = readingFocusID(for: book.id) ?? UUID()
        try setReadingFocusID(id, for: book)
        await focus.start(task: nil, block: nil, choice: .minutes(minutes), readingID: id)
    }

    /// The timer can also end via the Live Activity or the system control. Its persisted work
    /// intervals remain available for retry until this exact book revision is successfully saved.
    func finishReading(_ expected: ReadingBook, through page: Int?, on day: PlanDay, calendar: Calendar) async throws(UpdateFailure) {
        guard book(expected.id) == expected, activeIDs.contains(expected.id) else { throw .changed }
        var seconds: Int?
        if let id = readingFocusID(for: expected.id) {
            guard let focus = readingTimer else { throw .changed }
            await focus.stopReading(id)
            guard readingFocusID(for: expected.id) == id, focus.session?.readingID != id else { throw .changed }
            if let page, page > expected.position.read {
                do { seconds = try focus.readingSeconds(for: id) }
                catch { throw .write(String(localized: "Lesezeit konnte nicht geladen werden. Versuche es erneut.")) }
            }
        }
        try saveUpdate(expected) {
            $0.recordSession(through: page, on: day, calendar: calendar, readingSeconds: seconds)
        }
    }
}
