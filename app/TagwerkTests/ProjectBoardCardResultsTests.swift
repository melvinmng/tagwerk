import Testing
import TagwerkCore
@testable import Tagwerk

struct ProjectBoardCardResultsTests {
    @Test func titlesMatchIgnoringCaseAndDiacriticsInColumnOrder() {
        let open = ProjectItemFact(id: "open", title: "Grüne Widgets")
        let other = ProjectItemFact(id: "other", title: "Widgets prüfen")
        let closed = ProjectItemFact(id: "closed", title: "Grüne Schaltflächen", state: .completed)
        let column = ProjectBoardColumn(key: .option(id: "ready"), isTarget: true, open: [open, other], closed: [closed])

        let results = ProjectBoardCardResults(column: column, query: "  GRUNE\n", closedLimit: ProjectBoardRules.closedPageSize)

        #expect(results.cards == [open, closed])
    }

    @Test(arguments: ["#123", "123", " \t#123\n"])
    func issueNumberMatchesExactly(query: String) {
        let issue = ProjectItemFact(id: "issue", title: "Board öffnen", number: 123)
        let longer = ProjectItemFact(id: "longer", title: "Board wechseln", number: 1234)
        let unnumbered = ProjectItemFact(id: "local", title: "Notizen aufräumen")
        let column = ProjectBoardColumn(key: .open, isTarget: true, open: [longer, issue, unnumbered])

        let results = ProjectBoardCardResults(column: column, query: query, closedLimit: ProjectBoardRules.closedPageSize)

        #expect(results.cards == [issue])
    }

    @Test(arguments: ["#", "##123", "# 123", "+123", "99999999999999999999999999999999"])
    func malformedIssueNumbersDoNotMatchByNumber(query: String) {
        let issue = ProjectItemFact(id: "issue", title: "Board öffnen", number: 123)
        let column = ProjectBoardColumn(key: .open, isTarget: true, open: [issue])

        let results = ProjectBoardCardResults(column: column, query: query, closedLimit: ProjectBoardRules.closedPageSize)

        #expect(results.isFiltering)
        #expect(results.cards.isEmpty)
    }

    @Test(arguments: ["  @ANN\n", " Team/APP "])
    func identifiersMatchWholeValuesIgnoringCaseAndKeepTitleMatches(query: String) {
        let other = ProjectItemFact(id: "other", title: "Review", assignees: ["anna"], repository: "team/app-ios")
        let assigned = ProjectItemFact(id: "assigned", title: "Review", assignees: ["lee", "sam", "ann"], repository: "team/app")
        let title = ProjectItemFact(id: "title", title: "Ask @ann about team/app")
        let column = ProjectBoardColumn(key: .open, isTarget: true, open: [other, assigned, title])

        let results = ProjectBoardCardResults(column: column, query: query, closedLimit: ProjectBoardRules.closedPageSize)

        #expect(results.cards == [assigned, title])
    }

    @Test(arguments: ["@", "ann", "app", "team/", "other/app"])
    func incompleteOrUnrelatedIdentifiersDoNotMatchMetadata(query: String) {
        let issue = ProjectItemFact(id: "issue", title: "Review", assignees: ["ann"], repository: "team/app")
        let column = ProjectBoardColumn(key: .open, isTarget: true, open: [issue])

        let results = ProjectBoardCardResults(column: column, query: query, closedLimit: ProjectBoardRules.closedPageSize)

        #expect(results.cards.isEmpty)
    }

    @Test func searchUsesOnlyCardsInTheSelectedColumn() throws {
        let open = ProjectItemFact(id: "open", title: "Board prüfen")
        let closed = ProjectItemFact(id: "closed", title: "Board prüfen", state: .completed)
        let archived = ProjectItemFact(id: "archived", title: "Board prüfen", state: .completed, isArchived: true)
        let notPlanned = ProjectItemFact(id: "not-planned", title: "Board prüfen", state: .closedNotPlanned)
        let columns = ProjectBoardRules.columns(facts: [open, closed, archived, notPlanned], layout: .init(kind: .completion, canMove: true))
        let column = try #require(columns.first { $0.key == .done })

        let results = ProjectBoardCardResults(column: column, query: "Board", closedLimit: ProjectBoardRules.closedPageSize)

        #expect(results.cards == [closed])
    }

    @Test func searchIncludesCardsBeyondTheExpandedPageAndClearingRestoresIt() throws {
        let pageSize = ProjectBoardRules.closedPageSize
        let expandedLimit = 2 * pageSize
        let closed = (1...(expandedLimit + 1)).map { number in
            ProjectItemFact(id: "issue-\(number)", title: "Board-Aufgabe", number: number, state: .completed,
                            assignees: ["user-\(number)"], repository: "team/repo-\(number)")
        }
        let column = ProjectBoardColumn(key: .done, isTarget: true, closed: closed)
        let last = try #require(closed.last)
        let before = ProjectBoardCardResults(column: column, query: "", closedLimit: expandedLimit)
        let matchingTitle = ProjectBoardCardResults(column: column, query: "Aufgabe", closedLimit: expandedLimit)
        let matchingNumber = ProjectBoardCardResults(column: column, query: "#\(expandedLimit + 1)", closedLimit: expandedLimit)
        for query in ["@user-\(expandedLimit + 1)", "team/repo-\(expandedLimit + 1)"] {
            let results = ProjectBoardCardResults(column: column, query: query, closedLimit: expandedLimit)
            #expect(results.cards == [last])
            #expect(!results.hasMore)
        }
        let cleared = ProjectBoardCardResults(column: column, query: " \n", closedLimit: expandedLimit)

        #expect(before.cards == Array(closed.prefix(expandedLimit)))
        #expect(before.hasMore)
        #expect(matchingTitle.cards == closed)
        #expect(!matchingTitle.hasMore)
        #expect(matchingNumber.cards == [last])
        #expect(cleared.cards == before.cards)
        #expect(cleared.hasMore)
        #expect(!cleared.isFiltering)
    }
}
