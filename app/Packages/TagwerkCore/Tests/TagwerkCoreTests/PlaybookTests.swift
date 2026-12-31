import Foundation
import TagwerkCore
import Testing

struct PlaybookTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func day(_ month: Int, _ day: Int) -> PlanDay {
        PlanDay(year: 2026, month: month, day: day)
    }

    @Test func signedOffsetsAcrossBothClockChangesPreserveOrderAndIdentity() throws {
        let steps = [2, -2, 0].map { PlaybookStep(title: "Review", offsetDays: $0) }
        let template = PlaybookTemplate(title: "Release", steps: steps)
        for target in [day(3, 29), day(10, 25)] {
            let rows = try template.preview(target: target, calendar: calendar)
            #expect(rows.map(\.step) == steps)
            #expect(rows.map(\.due) == [day(target.month, target.day + 2), day(target.month, target.day - 2), target])
            #expect(rows.map(\.original) == rows.map(\.due))
        }
    }

    @Test func rollbackSkipsConsecutiveHolidaysAndWeekendAfterOffsetOnlyWhenEnabled() throws {
        let template = PlaybookTemplate(title: "Release", steps: [
            PlaybookStep(title: "Prepare", offsetDays: -1, movesToPreviousWorkday: true),
            PlaybookStep(title: "Deliver", offsetDays: 2, movesToPreviousWorkday: true),
            PlaybookStep(title: "Publish", offsetDays: 2),
            PlaybookStep(title: "Validate", offsetDays: 3, movesToPreviousWorkday: true)
        ], holidays: [day(4, 3), day(4, 6), day(4, 7)])
        let rows = try template.preview(target: day(4, 5), calendar: calendar)
        #expect(rows.map(\.original) == [day(4, 4), day(4, 7), day(4, 7), day(4, 8)])
        #expect(rows.map(\.due) == [day(4, 2), day(4, 2), day(4, 7), day(4, 8)])
    }

    @Test func usesWeekendOfProvidedCalendarAndCrossesYearBoundary() throws {
        var regional = calendar
        regional.locale = Locale(identifier: "he_IL")
        let template = PlaybookTemplate(title: "Release", steps: [
            PlaybookStep(title: "Friday", offsetDays: 1, movesToPreviousWorkday: true),
            PlaybookStep(title: "Sunday", offsetDays: 3, movesToPreviousWorkday: true)
        ])
        let rows = try template.preview(target: day(12, 31), calendar: regional)
        #expect(rows.map(\.due) == [day(12, 31), PlanDay(year: 2027, month: 1, day: 3)])
    }

    @Test func rejectsInvalidInputAndDuplicateIdentities() throws {
        var template = PlaybookTemplate(title: "Release")
        #expect(!template.isValid)
        let step = PlaybookStep(title: "Review")
        template.steps = [step, step]
        #expect(throws: PlaybookTemplate.Failure.invalidTemplate) {
            try template.preview(target: day(1, 1), calendar: calendar)
        }
        template.steps = [step]
        #expect(throws: PlaybookTemplate.Failure.invalidDate) {
            try template.preview(target: day(2, 29), calendar: calendar)
        }
        #expect(!PlaybookStep(title: "  \n").isValid)
        #expect(!PlaybookStep(title: "Review", offsetDays: .min).isValid)
        #expect(!PlaybookStep(title: "Review", estimateMinutes: 0).isValid)
    }

    @Test func manyStepsAndAllSourcesRoundTrip() throws {
        let steps = (0..<500).map { index in
            PlaybookStep(title: "Review", offsetDays: index, estimateMinutes: 15, load: .high, priority: .p1,
                         source: TaskSource.allCases[index % TaskSource.allCases.count], checklist: ["A", "B"], note: "Note")
        }
        let template = PlaybookTemplate(title: "Release", steps: steps, holidays: [day(1, 1)])
        let decoded = try JSONDecoder().decode(PlaybookTemplate.self, from: JSONEncoder().encode(template))
        #expect(decoded == template)
        #expect(try decoded.preview(target: day(1, 1), calendar: calendar).map(\.step) == steps)
    }
}

extension PlaybookTests {
    @Test func eventWindowIncludesOnlyVisibleOrDeadlineStartsAndExcludesCancelledEvents() {
        let start = day(3, 29).startDate(in: calendar)
        let end = day(3, 30).startDate(in: calendar)
        func event(_ id: String, _ calendarID: String, _ date: Date) -> CalendarEvent {
            CalendarEvent(id: id, externalID: nil, calendarID: calendarID, title: "Test", start: date,
                          end: end, isAllDay: false, url: nil, isBusy: true, version: "1")
        }
        var cancelled = event("cancelled", "work", start)
        cancelled.isCancelled = true
        let events = [event("meeting", "work", start.addingTimeInterval(60)), event("private", "hidden", start),
                      event("deadline", "hidden", start), cancelled, event("next", "work", end),
                      event("ongoing", "work", start.addingTimeInterval(-60))]
        let options = PlaybookEventOptions(events: events, visible: ["work"], deadlines: ["deadline", "cancelled"],
                                           interval: DateInterval(start: start, end: end))
        #expect(options.events.map(\.id) == ["deadline", "meeting"])
    }
}
