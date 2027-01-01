import Foundation
import Testing
import TagwerkCore

struct ProjectStatusDraftTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private var range: ProjectRange {
        let start = PlanDay(year: 2026, month: 3, day: 23)
        return ProjectRange(start: start.startDate(in: calendar), end: start.adding(days: 7, calendar: calendar).startDate(in: calendar))
    }

    private func draft(_ facts: [ProjectItemFact], seconds: Double? = nil) -> ProjectStatusDraft {
        ProjectStatusDraft(facts: facts, waitingIDs: ["private key"], range: range, fetchedAt: range.end,
                           now: range.end, calendar: calendar, investedSeconds: seconds)
    }

    @Test func occurrencesRespectSnapshotAndWeekBoundariesWithoutRepeatingTheFinalCompletion() {
        let now = range.end.addingTimeInterval(-120)
        let final = ProjectItemFact(id: "a", title: "Hidden", closedAt: now, state: .completed)
        let dates = [range.start.addingTimeInterval(-1), range.start, now, now.addingTimeInterval(1), range.end]
        let result = ProjectStatusDraft(facts: [final], waitingIDs: [], range: range, fetchedAt: now, now: range.end,
                                        calendar: calendar, completedOccurrences: dates)
        #expect(result.render(blocks: [.completed], format: .plain, language: .english).hasSuffix("3 tasks"))
    }

    @Test func halfOpenWeekAcrossClockChange() {
        let dates: [Date?] = [range.start.addingTimeInterval(-1), range.start, range.end.addingTimeInterval(-1), range.end, nil]
        var facts = dates.enumerated().map {
            ProjectItemFact(id: String($0.offset), title: "Hidden", closedAt: $0.element, state: .completed)
        }
        facts.append(ProjectItemFact(id: "duplicate", title: "", closedAt: range.start, state: .closedNotPlanned))
        #expect(draft(facts).render(blocks: [.completed], format: .plain, language: .german) == """
        Projektstatus · 2026-03-23 – 2026-03-29
        Projektstand · 2026-03-30

        Erledigt im Zeitraum
        2 Aufgaben
        """)
    }

    @Test func noFreeTextOrImplicitTimeAndNoBacklogAsActiveWork() {
        let facts = [
            ProjectItemFact(id: "private key", title: "# Private\n[link](secret)", number: 12345, status: "In progress",
                            assignees: ["Person"], url: URL(string: "https://example.org"), taskKey: "Secret",
                            estimateMinutes: 555, values: [.init(fieldID: "notes", content: .text("Journal"))],
                            repository: "repo", labels: ["Health"], milestone: "Finance", parent: .init(number: 7, title: "Friend")),
            ProjectItemFact(id: "2", title: "", status: "Ready"),
            ProjectItemFact(id: "3", title: "", status: "In Arbeit"),
            ProjectItemFact(id: "4", title: "", status: "Waiting for Person", openBlockedByCount: 2),
            ProjectItemFact(id: "5", title: "", status: "Blocked", isArchived: true),
            ProjectItemFact(id: "6", title: "", status: "Waiting"),
        ]
        let output = draft(facts, seconds: 3600).render(format: .markdown, language: .english)
        #expect(output == """
        # Status update · 2026-03-23 – 2026-03-29
        As of · 2026-03-30

        ## Completed during the period
        - No data

        ## In progress
        - 1 task

        ## Blocked or waiting
        - 3 tasks

        ## Upcoming deadlines
        - No data
        """)
        #expect(output == draft(facts.reversed()).render(format: .markdown, language: .english))
    }

    @Test func allUpcomingDaysInOrder() {
        let facts = [4, 3, 0, 0, -1, 2].enumerated().map { index, offset in
            ProjectItemFact(id: String(index), title: "", due: DueDate(date: calendar.date(byAdding: .day, value: offset, to: range.end)!,
                                                                        includeTime: false, calendar: calendar))
        }
        let output = draft(facts).render(blocks: [.deadlines], format: .plain, language: .english)
        #expect(output.hasSuffix("Upcoming deadlines\n2026-03-30 · 2 tasks\n2026-04-01 · 1 task\n2026-04-02 · 1 task\n2026-04-03 · 1 task"))
        #expect(!output.contains("In progress"))
    }

    @Test func onlyApprovedProjectTitleAndUnambiguousIssueNumbersAreIncluded() {
        let facts = [
            ProjectItemFact(id: "1", title: "Hidden", number: 31, status: "In progress"),
            ProjectItemFact(id: "2", title: "Hidden", number: 8, status: "Blocked"),
            ProjectItemFact(id: "3", title: "Hidden", number: 8, status: "In progress"),
            ProjectItemFact(id: "4", title: "Hidden", number: 10, closedAt: range.start, state: .completed, isArchived: true),
            ProjectItemFact(id: "5", title: "Hidden", number: 9, closedAt: range.start, state: .completed),
        ]
        let title = "Roadmap\n# [A](x) <tag>\u{202e}*B*"
        let anonymous = draft(facts).render(format: .plain, language: .english)
        #expect(!anonymous.contains("#"))
        let numbered = ProjectStatusDraft(facts: facts, waitingIDs: [], range: range, fetchedAt: range.end,
                                          now: range.end, calendar: calendar, includeIssueNumbers: true)
        let markdown = numbered.render(format: .markdown, language: .english, approvedProjectTitle: title)
        #expect(markdown.contains(##"Roadmap \# \[A\]\(x\) \<tag\> \*B\*"##))
        #expect(markdown.contains(##"\#31"##) && markdown.contains(##"\#9"##))
        #expect(!markdown.contains("#8") && !markdown.contains("#10") && !markdown.contains("Hidden"))
        let plain = numbered.render(blocks: [.completed], format: .plain, language: .english)
        #expect(plain.hasSuffix("1 task · #9") && !plain.contains("Roadmap"))
        let titleOnly = draft(facts).render(format: .plain, language: .english, approvedProjectTitle: "Roadmap")
        #expect(titleOnly.contains("Roadmap") && !titleOnly.contains("#31"))
    }

    @Test func distinguishesBlockingFromWaitingWithoutNamingPeople() {
        let facts = [
            ProjectItemFact(id: "a", title: "Hidden", number: 2, openBlockedByCount: 1),
            ProjectItemFact(id: "b", title: "Hidden", number: 7, openBlockingCount: 1),
        ]
        let status = ProjectStatusDraft(facts: facts, waitingIDs: ["a"], range: range, fetchedAt: range.end,
                                        now: range.end, calendar: calendar, includeIssueNumbers: true)
        let text = status.render(blocks: [.waiting], format: .plain, language: .english)
        #expect(text.hasSuffix("Blocked or waiting · 1 task · #2\nBlocking others · 1 task · #7"))
    }

    @Test func timedDeadlinesUseTheCurrentInstantEvenForAPastWeek() {
        let now = range.end.addingTimeInterval(3600)
        let dueDates = [DueDate(year: 2026, month: 3, day: 30, hour: 0, minute: 59),
                        DueDate(year: 2026, month: 3, day: 30, hour: 1),
                        DueDate(year: 2026, month: 3, day: 30),
                        DueDate(year: 2026, month: 4, day: 31)]
        let facts = dueDates.enumerated().map { ProjectItemFact(id: String($0.offset), title: "", due: $0.element) }
        let status = ProjectStatusDraft(facts: facts, waitingIDs: [], range: range, fetchedAt: now, now: now, calendar: calendar)
        #expect(status.render(blocks: [.deadlines], format: .plain, language: .english)
            .hasSuffix("Upcoming deadlines\n2026-03-30 · 2 tasks"))
    }

    @Test func allBlockCombinationsInBothFormats() {
        let status = draft([], seconds: 30)
        let blocks = ProjectStatusDraft.Block.allCases
        for mask in 0..<(1 << blocks.count) {
            let selected = Set(blocks.enumerated().compactMap { mask & (1 << $0.offset) == 0 ? nil : $0.element })
            for format in [ProjectStatusDraft.Format.plain, .markdown] {
                let output = status.render(blocks: selected, format: format, language: .german)
                #expect(output.isEmpty == selected.isEmpty)
                for block in blocks {
                    #expect(output.contains(block.title(.german)) == selected.contains(block))
                }
                #expect(output.contains("< 1 min") == selected.contains(.time))
            }
        }
    }

    @Test func timeRequiresSelectionAndValidMeasurement() {
        #expect(draft([]).render(blocks: [], format: .markdown, language: .english).isEmpty)
        for seconds in [Double.nan, .infinity, -1, 0, 9999999] {
            #expect(draft([], seconds: seconds).render(blocks: [.time], format: .plain, language: .english).hasSuffix("No data"))
        }
        #expect(draft([], seconds: 3600).render(blocks: [.time], format: .plain, language: .english).hasSuffix("60 min"))
    }
}
