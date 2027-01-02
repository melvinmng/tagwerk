import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct ReadingPaceTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let day = PlanDay(year: 2026, month: 12, day: 31)

    private var book: ReadingBook {
        ReadingBook(id: String(repeating: "a", count: 64), title: "Test", pages: 40, last: 40,
                    chapters: [.init(title: "Chapter", start: 1)], position: .init(read: 0, next: day))
    }

    @Test func legacyBooksAndUntimedSessionsDoNotSuggestAPace() throws {
        let data = try JSONEncoder().encode(book)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("readingSeconds") && !text.contains("paceReviewed"))
        var item = try JSONDecoder().decode(ReadingBook.self, from: data)
        item.recordSession(through: 4, on: day, calendar: calendar)
        item.recordSession(through: nil, on: item.position.next, calendar: calendar, readingSeconds: 640)
        item.recordSession(through: 3, on: item.position.next, calendar: calendar, readingSeconds: 500)
        item.recordSession(through: 5, on: item.position.next, calendar: calendar, readingSeconds: 0)
        #expect(item.readingMeasurements == .init())
        #expect(item.paceSuggestion == nil)
        #expect(item.valid)
    }

    @Test(arguments: [true, false])
    func pageWeightedReviewRequiresThreeMeasuredSectionsAndExplicitChoice(accept: Bool) throws {
        var item = book
        item.recordSession(through: 1, on: day, calendar: calendar, readingSeconds: 60)
        item.change { $0.budget = 9 }
        #expect(item.readingSeconds(on: day) == 60)
        item.recordSession(through: 2, on: item.position.next, calendar: calendar, readingSeconds: 60)
        #expect(item.paceSuggestion == nil)
        item.recordSession(through: nil, on: item.position.next, calendar: calendar)
        let lastDay = item.position.next
        item.recordSession(through: 10, on: lastDay, calendar: calendar, readingSeconds: 1_680)
        let measured = try #require(item.paceSuggestion)
        #expect(measured == .init(sections: 3, pages: 10, seconds: 1_800))
        #expect(measured.minutesPerPage == 3)
        #expect(item.position.minutesPerPage == 2)
        let prior = item.position
        item.reviewPace(accept: accept)
        #expect(item.position.minutesPerPage == (accept ? 3 : 2))
        #expect(item.position.read == prior.read && item.position.next == prior.next && item.position.budget == prior.budget)
        #expect(item.paceSuggestion == nil && item.readingMeasurements == measured)
        #expect(item.readingSeconds(on: lastDay) == 1_680)
        let copy = try JSONDecoder().decode(ReadingBook.self, from: JSONEncoder().encode(item))
        #expect(copy == item && copy.valid)
        item.undo()
        #expect(item.position == prior && item.paceSuggestion == measured)
        item.reviewPace(accept: false)
        item.recordSession(through: 11, on: item.position.next, calendar: calendar, readingSeconds: 180)
        #expect(item.paceSuggestion?.sections == 4)
        item.undo()
        #expect(item.readingMeasurements == measured && item.paceSuggestion == nil)
    }

    @Test func timerUsesExistingLimitsButMeasurementsHaveNoMinuteOrSampleCap() {
        var item = book
        item.position.budget = 1
        #expect(item.readingTimerMinutes == FocusTimerSettings.workRange.lowerBound)
        item.position.budget = 8
        item.position.minutesPerPage = Int.max
        #expect(item.readingTimerMinutes == FocusTimerSettings.workRange.upperBound)
        for page in 1...40 {
            item.recordSession(through: page, on: item.position.next, calendar: calendar, readingSeconds: 12_030)
        }
        #expect(item.paceSuggestion?.minutesPerPage == 201)
        #expect(item.paceSuggestion?.sections == 40)
        #expect(ReadingBook.Measurements(sections: 3, pages: 20, seconds: 4).minutesPerPage == 1)
    }

    @Test func privateManifestPreservesTimedHistoryAndReviewWithoutChangingAssets() throws {
        var item = book
        for page in 1...3 {
            item.recordSession(through: page, on: item.position.next, calendar: calendar, readingSeconds: 240)
        }
        item.reviewPace(accept: true)
        let rows = try BookPlanSync.localRows(books: [item.id: item], activeIDs: [item.id])
        var manifest = try BookPlanSync.manifest(rows, activeIDs: [item.id])
        manifest.files["BookFile/" + item.id] = UUID()
        let received = try BookPlanSync.contents(of: BookPlanSync.remoteRows(manifest))
        let restored = try #require(received.books[item.id])
        #expect(restored == item && received.activeIDs == [item.id])
        #expect(restored.position.minutesPerPage == 4 && restored.position.paceReviewed == true)
        #expect(restored.readingMeasurements == .init(sections: 3, pages: 3, seconds: 720))
        let backup = try ReadingLibraryBackup(books: [item], activeIDs: [item.id])
        let decoded = try JSONDecoder().decode(ReadingLibraryBackup.self, from: JSONEncoder().encode(backup))
        try decoded.validate()
        #expect(decoded.books == [restored])
    }

    @Test func invalidMeasurementsCannotEnterBackupOrPrivateSync() throws {
        var item = book
        item.recordSession(through: 1, on: day, calendar: calendar, readingSeconds: 60)
        item.recordSession(through: 2, on: item.position.next, calendar: calendar, readingSeconds: 90)
        let corruptions: [(inout ReadingBook) -> Void] = [
            { $0.position.readingSeconds = -1 }, { $0.history[1].readingSeconds = 0 },
            { $0.history[0].readingSeconds = 30 }, { $0.position.skipped = true },
            { $0.position.action = nil }, { $0.position.read = 1 },
            { $0.position.readingSeconds = Int.max }
        ]
        for change in corruptions {
            var invalid = item
            change(&invalid)
            #expect(!invalid.valid)
            #expect(throws: ReadingLibraryBackup.Failure.invalidMetadata) {
                try ReadingLibraryBackup(books: [invalid], activeIDs: [])
            }
            let rows = try BookPlanSync.localRows(books: [invalid.id: invalid], activeIDs: [])
            #expect(throws: CloudFailure.invalidData) { try BookPlanSync.contents(of: rows) }
        }
    }
}
