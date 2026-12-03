import Foundation
import SwiftUI
import Testing
import TagwerkCore
@testable import Tagwerk

/// The wording of the board (#355): column names, the lines of a card, notes, failures, and the colours of the options.
struct ProjectBoardTextsTests {
    private let calendar = testCalendar()
    private let now = testNow()
    private let locale = Locale(identifier: "de_DE")

    private static let statusField = ProjectBoardColumnField(id: "F_status", name: "Status", kind: .singleSelect, isStatus: true, options: [
        ProjectBoardOption(id: "O_ready", name: "Ready", color: .blue), ProjectBoardOption(id: "O_done", name: "Done", color: .green),
    ])

    private func layout(_ fields: [ProjectBoardCardField], canMove: Bool = true, viewName: String? = nil) -> ProjectBoardLayout {
        ProjectBoardLayout(kind: .field(Self.statusField), canMove: canMove, cardFields: fields, viewName: viewName)
    }

    private func fieldCard(_ fields: [ProjectBoardCardField], _ fact: ProjectItemFact) -> [ProjectBoardTexts.CardFieldText] {
        ProjectBoardTexts.cardFields(fact, layout: layout(fields), now: now, calendar: calendar, locale: locale)
    }

    // MARK: Columns

    @Test func columnTitle_localisesTheFixedColumnsAndKeepsNamesFromGitHub() {
        #expect(ProjectBoardTexts.columnTitle(.noValue, name: nil, fieldName: "Status") == "Ohne Status")
        #expect(ProjectBoardTexts.columnTitle(.noValue, name: nil, fieldName: "Priority") == "Ohne Priority")
        #expect(ProjectBoardTexts.columnTitle(.open, name: nil, fieldName: nil) == "Offen")
        #expect(ProjectBoardTexts.columnTitle(.done, name: nil, fieldName: nil) == "Erledigt")
        #expect(ProjectBoardTexts.columnTitle(.option(id: "O_ready"), name: "Ready", fieldName: "Status") == "Ready")
        #expect(ProjectBoardTexts.columnTitle(.unknown("Alt"), name: "Alt", fieldName: "Status") == "Alt")
    }

    @Test func columnValue_countsTheCards() {
        #expect(ProjectBoardTexts.columnValue(count: 1) == "1 Karte")
        #expect(ProjectBoardTexts.columnValue(count: 2) == "2 Karten")
        #expect(ProjectBoardTexts.columnValue(count: 0) == "0 Karten")
    }

    @Test func entrySubtitle_listsTheColumnsThatHaveCards() {
        let columns = [ProjectBoardColumn(key: .noValue, isTarget: false, open: [ProjectItemFact(id: "a", title: "A")]),
                       ProjectBoardColumn(key: .option(id: "b"), name: "Backlog", isTarget: true),
                       ProjectBoardColumn(key: .option(id: "r"), name: "Ready", isTarget: true,
                                          open: [ProjectItemFact(id: "b", title: "B"), ProjectItemFact(id: "c", title: "C")]),
                       ProjectBoardColumn(key: .option(id: "d"), name: "Done", isTarget: true,
                                          closed: [ProjectItemFact(id: "d", title: "D", state: .completed)])]
        #expect(ProjectBoardTexts.entrySubtitle(columns: columns, fieldName: "Status") == "Ohne Status 1 · Ready 2 · Done 1")
        #expect(ProjectBoardTexts.entrySubtitle(columns: [columns[1]], fieldName: "Status") == "")
    }

    @Test func pickerEntry_namesTheColumnAndItsCount() {
        let column = ProjectBoardColumn(key: .option(id: "r"), name: "Ready", isTarget: true, open: [ProjectItemFact(id: "b", title: "B")])
        #expect(ProjectBoardTexts.pickerEntry(column, fieldName: "Status") == "Ready (1)")
    }

    @Test func initialColumn_isTheFirstWithCardsThatIsNotWithoutValue() {
        let card = [ProjectItemFact(id: "a", title: "A")]
        let noValue = ProjectBoardColumn(key: .noValue, isTarget: false, open: card)
        let backlog = ProjectBoardColumn(key: .option(id: "b"), name: "Backlog", isTarget: true)
        let ready = ProjectBoardColumn(key: .option(id: "r"), name: "Ready", isTarget: true, open: card)
        let done = ProjectBoardColumn(key: .option(id: "d"), name: "Done", isTarget: true, open: card)
        #expect(ProjectBoardTexts.initialColumn([noValue, backlog, ready, done]) == .option(id: "r"))
        #expect(ProjectBoardTexts.initialColumn([noValue, backlog]) == .noValue, "nothing but the column without a value has cards")
        #expect(ProjectBoardTexts.initialColumn([backlog, ready.with(open: [])]) == .option(id: "b"), "no cards at all: the first column")
        #expect(ProjectBoardTexts.initialColumn([]) == nil)
    }

    @Test func shownColumn_keepsTheChoiceWhileItExists() {
        let card = [ProjectItemFact(id: "a", title: "A")]
        let noValue = ProjectBoardColumn(key: .noValue, isTarget: false, open: card)
        let ready = ProjectBoardColumn(key: .option(id: "r"), name: "Ready", isTarget: true, open: card)
        let done = ProjectBoardColumn(key: .option(id: "d"), name: "Done", isTarget: true)
        #expect(ProjectBoardTexts.shownColumn(selected: .option(id: "d"), in: [noValue, ready, done]) == .option(id: "d"), "an empty column stays")
        #expect(ProjectBoardTexts.shownColumn(selected: nil, in: [noValue, ready, done]) == .option(id: "r"))
        #expect(ProjectBoardTexts.shownColumn(selected: .noValue, in: [ready, done]) == .option(id: "r"), "the chosen column is gone after a reload")
        #expect(ProjectBoardTexts.shownColumn(selected: .option(id: "x"), in: []) == nil)
    }

    @Test func emptyColumnHint_dependsOnMovingAndTextSize() {
        #expect(ProjectBoardTexts.emptyColumnHint(canMove: false, isAccessibilitySize: false) == nil)
        #expect(ProjectBoardTexts.emptyColumnHint(canMove: true, isAccessibilitySize: false)?.contains("Ziehe eine Karte") == true)
        #expect(ProjectBoardTexts.emptyColumnHint(canMove: true, isAccessibilitySize: true)?.contains("Verschieben nach") == true)
        #expect(ProjectBoardTexts.noCards(in: "Review") == "Keine Karten in „Review“")
    }

    // MARK: Card lines

    @Test func cardMeta_showsOnlyWhatTheViewShows() {
        let fact = ProjectItemFact(id: "a", title: "A", number: 332, assignees: ["melvinmng"], estimateMinutes: 240, repository: "melvinmng/tagwerk")
        let full = layout([ProjectBoardCardField(kind: .assignees, name: "Assignees"), ProjectBoardCardField(kind: .estimate, name: "Estimate (h)")])
        #expect(ProjectBoardTexts.cardMeta(fact, layout: full) == "#332 · melvinmng · 4 h")
        let withRepository = layout([ProjectBoardCardField(kind: .repository, name: "Repository")])
        #expect(ProjectBoardTexts.cardMeta(fact, layout: withRepository) == "#332 · melvinmng/tagwerk")
        #expect(ProjectBoardTexts.cardMeta(fact, layout: layout([])) == "#332", "the number does not depend on the view")
        let withoutNumber = ProjectItemFact(id: "b", title: "B")
        #expect(ProjectBoardTexts.cardMeta(withoutNumber, layout: layout([])) == "")
    }

    @Test func cardMeta_assigneesAreLimitedAndEmptyReadsUnassigned() {
        let assignees = layout([ProjectBoardCardField(kind: .assignees, name: "Assignees")])
        let nobody = ProjectItemFact(id: "a", title: "A", number: 341)
        #expect(ProjectBoardTexts.cardMeta(nobody, layout: assignees) == "#341 · nicht zugewiesen")
        let three = ProjectItemFact(id: "b", title: "B", number: 1, assignees: ["anna", "ben", "carla"])
        #expect(ProjectBoardTexts.cardMeta(three, layout: assignees) == "#1 · anna, ben +1")
        let two = ProjectItemFact(id: "c", title: "C", number: 2, assignees: ["anna", "ben"])
        #expect(ProjectBoardTexts.cardMeta(two, layout: assignees) == "#2 · anna, ben")
    }

    @Test func cardMeta_twoEstimateFieldsGiveOneEstimate() {
        let fact = ProjectItemFact(id: "a", title: "A", number: 1, estimateMinutes: 90)
        let both = layout([ProjectBoardCardField(kind: .estimate, name: "Estimate (h)"), ProjectBoardCardField(kind: .estimate, name: "Estimate (MDs)")])
        #expect(ProjectBoardTexts.cardMeta(fact, layout: both) == "#1 · 1 h 30")
    }

    @Test func cardTags_showTheDueDateAlsoWhenTheViewDoesNot() {
        let due = DueDate(year: 2026, month: 11, day: 25)
        let fact = ProjectItemFact(id: "a", title: "A", due: due)
        let shown = ProjectBoardTexts.cardTags(fact, layout: layout([ProjectBoardCardField(kind: .due, name: "Due date")]), now: now, calendar: calendar, locale: locale)
        #expect(shown == [ProjectBoardTexts.CardTag(text: "Frist \(DueText.text(due, now: now, calendar: calendar, locale: locale))")])
        #expect(ProjectBoardTexts.cardTags(fact, layout: layout([]), now: now, calendar: calendar, locale: locale) == shown)
        #expect(ProjectBoardTexts.cardTags(ProjectItemFact(id: "b", title: "B"), layout: layout([]), now: now, calendar: calendar, locale: locale).isEmpty)
    }

    @Test func cardTags_anOverdueOpenCardIsOrangeAndSaysSo() {
        let due = DueDate(year: 2026, month: 11, day: 15)
        let view = layout([ProjectBoardCardField(kind: .due, name: "Due date")])
        let open = ProjectItemFact(id: "a", title: "A", due: due)
        let tag = ProjectBoardTexts.cardTags(open, layout: view, now: now, calendar: calendar, locale: locale).first
        #expect(tag?.isWarning == true)
        #expect(tag?.text.hasPrefix("Überfällig") == true, "the state is in the text, not only in the colour")
        let closed = ProjectItemFact(id: "b", title: "B", state: .completed, due: due)
        #expect(ProjectBoardTexts.cardTags(closed, layout: view, now: now, calendar: calendar, locale: locale).first?.isWarning == false)
        let today = ProjectItemFact(id: "c", title: "C", due: DueDate(year: 2026, month: 11, day: 18))
        #expect(ProjectBoardTexts.cardTags(today, layout: view, now: now, calendar: calendar, locale: locale).first?.isWarning == false,
                "a date without a time is overdue from the next day on")
    }

    @Test func cardTags_blockedStateDoesNotDependOnTheView() {
        let blocked = ProjectItemFact(id: "a", title: "A", openBlockedByCount: 1)
        let blocker = ProjectItemFact(id: "b", title: "B", openBlockingCount: 2)
        #expect(ProjectBoardTexts.cardTags(blocked, layout: layout([]), now: now, calendar: calendar, locale: locale).map(\.text) == ["blockiert"])
        #expect(ProjectBoardTexts.cardTags(blocker, layout: layout([]), now: now, calendar: calendar, locale: locale).map(\.text) == ["blockiert andere"])
    }

    @Test func cardFields_followTheOrderOfTheViewAndDropFieldsWithoutAValue() {
        let fields = [ProjectBoardCardField(kind: .labels, name: "Labels"),
                      ProjectBoardCardField(kind: .value, name: "Priority", fieldID: "F_priority"),
                      ProjectBoardCardField(kind: .milestone, name: "Milestone"),
                      ProjectBoardCardField(kind: .issueType, name: "Type")]
        let fact = ProjectItemFact(id: "a", title: "A", values: [ProjectCardValue(fieldID: "F_priority", content: .option(id: "P_2", name: "P2", color: .orange))],
                                   labels: ["ai", "widget"], milestone: "Beta")
        let result = fieldCard(fields, fact)
        #expect(result == [ProjectBoardTexts.CardFieldText(text: "ai"), ProjectBoardTexts.CardFieldText(text: "widget"),
                           ProjectBoardTexts.CardFieldText(text: "Priority: P2", color: .orange),
                           ProjectBoardTexts.CardFieldText(text: "Milestone: Beta")])
    }

    @Test func cardFields_formatEveryKindOfValue() {
        let fields = [ProjectBoardCardField(kind: .parentIssue, name: "Parent issue"),
                      ProjectBoardCardField(kind: .subIssuesProgress, name: "Sub-issues progress"),
                      ProjectBoardCardField(kind: .linkedPullRequests, name: "Linked pull requests"),
                      ProjectBoardCardField(kind: .value, name: "Sprint", fieldID: "F_sprint"),
                      ProjectBoardCardField(kind: .value, name: "Points", fieldID: "F_points"),
                      ProjectBoardCardField(kind: .value, name: "Target", fieldID: "F_target"),
                      ProjectBoardCardField(kind: .value, name: "Note", fieldID: "F_note"),
                      ProjectBoardCardField(kind: .value, name: "Empty", fieldID: "F_empty")]
        let target = DueDate(year: 2026, month: 12, day: 12)
        let fact = ProjectItemFact(id: "a", title: "A", values: [
            ProjectCardValue(fieldID: "F_sprint", content: .iteration(id: "IT_5", title: "Sprint 5")),
            ProjectCardValue(fieldID: "F_points", content: .number(2.5)),
            ProjectCardValue(fieldID: "F_target", content: .date(target)),
            ProjectCardValue(fieldID: "F_note", content: .text("später")),
            ProjectCardValue(fieldID: "F_empty", content: .text("")),
        ], parent: ProjectIssueLink(number: 12, title: "Epos"), subIssues: ProjectSubIssueProgress(total: 5, completed: 3),
                                   linkedPullRequests: [41, 44])
        let texts = fieldCard(fields, fact).map(\.text)
        #expect(texts == ["Parent issue: #12 Epos", "Sub-issues progress: 3 von 5", "Linked pull requests: #41, #44", "Sprint: Sprint 5",
                          "Points: 2,5", "Note: später"], "date fields are marks, not fields")
        let tags = ProjectBoardTexts.cardTags(ProjectItemFact(id: "c", title: "C", due: DueDate(year: 2026, month: 12, day: 20), values: fact.values),
                                              layout: layout(fields), now: now, calendar: calendar, locale: locale).map(\.text)
        #expect(tags == ["Target: \(DueText.text(target, now: now, calendar: calendar, locale: locale))",
                         "Frist \(DueText.text(DueDate(year: 2026, month: 12, day: 20), now: now, calendar: calendar, locale: locale))"],
                "the start date and the due date stand together, the start first")
        #expect(fieldCard([ProjectBoardCardField(kind: .value, name: "Points", fieldID: "F_points")],
                          ProjectItemFact(id: "b", title: "B", values: [ProjectCardValue(fieldID: "F_points", content: .number(3))])).map(\.text)
                == ["Points: 3"], "no needless decimals")
    }

    @Test func cardFields_neverRepeatWhatTheSecondLineAndTheMarksShow() {
        let fields = [ProjectBoardCardField(kind: .assignees, name: "Assignees"), ProjectBoardCardField(kind: .repository, name: "Repository"),
                      ProjectBoardCardField(kind: .due, name: "Due date"), ProjectBoardCardField(kind: .estimate, name: "Estimate (h)")]
        let fact = ProjectItemFact(id: "a", title: "A", number: 1, due: DueDate(year: 2026, month: 12, day: 1), assignees: ["anna"],
                                   estimateMinutes: 60, repository: "o/r")
        #expect(fieldCard(fields, fact).isEmpty)
    }

    @Test func cardAccessibilityLabel_readsTheCardAsOneSentence() {
        let fields = [ProjectBoardCardField(kind: .assignees, name: "Assignees"), ProjectBoardCardField(kind: .estimate, name: "Estimate (h)"),
                      ProjectBoardCardField(kind: .due, name: "Due date"), ProjectBoardCardField(kind: .value, name: "Priority", fieldID: "F_priority")]
        let fact = ProjectItemFact(id: "a", title: "Projektfortschritt", number: 332, due: DueDate(year: 2026, month: 11, day: 20),
                                   assignees: ["melvinmng"], estimateMinutes: 240,
                                   values: [ProjectCardValue(fieldID: "F_priority", content: .option(id: "P_1", name: "P1", color: .red))])
        let label = ProjectBoardTexts.cardAccessibilityLabel(fact, layout: layout(fields), column: "In progress", now: now, calendar: calendar, locale: locale)
        let dueText = DueText.text(DueDate(year: 2026, month: 11, day: 20), now: now, calendar: calendar, locale: locale)
        #expect(label == "Projektfortschritt, Nummer 332, zugewiesen an melvinmng, Schätzung 4 h, Priority: P1, Frist \(dueText), Spalte In progress")
        let closed = ProjectItemFact(id: "b", title: "Fertig", number: 1, state: .completed)
        let closedLabel = ProjectBoardTexts.cardAccessibilityLabel(closed, layout: layout([]), column: "Done", now: now, calendar: calendar, locale: locale)
        #expect(closedLabel == "Fertig, Nummer 1, erledigt, Spalte Done")
    }

    // MARK: Notes, failures, announcements

    @Test func notes_explainEachFallbackBoard() {
        let completion = ProjectBoardLayout(kind: .completion, canMove: false)
        let project = ProjectBoardTexts.notes(layout: completion, kind: .gitHubProject, hiddenNotPlanned: 0)
        #expect(project.leading.count == 1 && project.leading[0].contains("kein Feld „Status“"))
        let repository = ProjectBoardTexts.notes(layout: completion, kind: .gitHubRepository, hiddenNotPlanned: 0)
        #expect(repository.leading.count == 1 && repository.leading[0].contains("Ein Repository hat keinen Status"))
        let reminders = ProjectBoardTexts.notes(layout: ProjectBoardLayout(kind: .completion, canMove: true), kind: .remindersList, hiddenNotPlanned: 0)
        #expect(reminders == ProjectBoardTexts.Notes())
    }

    @Test func notes_namesReadOnlyHiddenIssuesAndTheMirroredView() {
        let readOnly = ProjectBoardTexts.notes(layout: layout([], canMove: false, viewName: "Board"), kind: .gitHubProject, hiddenNotPlanned: 0)
        #expect(readOnly.leading == [ProjectBoardTexts.readOnlyNote])
        #expect(readOnly.trailing.count == 1 && readOnly.trailing[0].contains("„Board“"))
        let writable = ProjectBoardTexts.notes(layout: layout([], canMove: true), kind: .gitHubProject, hiddenNotPlanned: 0)
        #expect(writable == ProjectBoardTexts.Notes(), "no view, no footnote; writable, no read-only note")
        let hidden = ProjectBoardTexts.notes(layout: ProjectBoardLayout(kind: .completion, canMove: true), kind: .local, hiddenNotPlanned: 1)
        #expect(hidden.leading == ["1 nicht geplantes Issue ausgeblendet"])
        let several = ProjectBoardTexts.notes(layout: ProjectBoardLayout(kind: .completion, canMove: true), kind: .local, hiddenNotPlanned: 3)
        #expect(several.leading == ["3 nicht geplante Issues ausgeblendet"])
    }

    @Test func notes_sayWhenNotAllItemsWereLoaded() {
        let writable = layout([], canMove: true)
        let truncated = ProjectBoardTexts.notes(layout: writable, kind: .gitHubProject, hiddenNotPlanned: 0, truncatedProject: "Beispiel-Projekt")
        #expect(truncated.leading == ["Bei „Beispiel-Projekt“ wurden nicht alle Einträge geladen."])
        #expect(ProjectBoardTexts.notes(layout: writable, kind: .gitHubProject, hiddenNotPlanned: 0) == ProjectBoardTexts.Notes(),
                "a complete load adds no note")
    }

    @Test func failureText_forEveryFailure() {
        func text(_ failure: ProjectMoveFailure, repository: String? = "beispiel/app") -> String {
            ProjectBoardTexts.failureText(failure, repository: repository, from: "Ready", to: "Done")
        }
        #expect(text(.offline) == "Keine Verbindung. Die Karte wurde nicht verschoben.")
        #expect(text(.notAllowed) == "Die Karte wurde nicht verschoben.")
        #expect(text(.cannotClose).contains("„beispiel/app“") && text(.cannotClose).contains("Schließen"))
        #expect(text(.cannotReopen).contains("„beispiel/app“") && text(.cannotReopen).contains("Öffnen"))
        #expect(text(.closedButNotMoved).contains("„Ready“"), "the issue is closed but still sits in the column it came from")
        #expect(text(.movedButStillClosed).contains("„Done“"), "the card is in the target column but the issue is still closed")
        #expect(text(.other(nil)) == "Die Karte wurde nicht verschoben.")
        #expect(text(.other("Rate limit")) == "Die Karte wurde nicht verschoben. Rate limit")
    }

    @Test func failureText_withoutARepositoryFallsBackToThePlainSentence() {
        #expect(ProjectBoardTexts.failureText(.cannotClose, repository: nil, from: "Ready", to: "Done") == "Die Karte wurde nicht verschoben.")
        #expect(ProjectBoardTexts.failureText(.cannotReopen, repository: nil, from: "Done", to: "Ready") == "Die Karte wurde nicht verschoben.")
    }

    @Test func moveAnnouncement_saysWhatHappenedToTheIssue() {
        #expect(ProjectBoardTexts.moveAnnouncement(column: "In progress", stateChange: nil) == "Nach „In progress“ verschoben")
        #expect(ProjectBoardTexts.moveAnnouncement(column: "Done", stateChange: .close) == "Nach „Done“ verschoben, Issue geschlossen")
        #expect(ProjectBoardTexts.moveAnnouncement(column: "Ready", stateChange: .reopen) == "Nach „Ready“ verschoben, Issue wieder geöffnet")
        #expect(ProjectBoardTexts.moveAction(to: "Ready") == "Nach „Ready“ verschieben")
    }

    @Test func loadTexts_forAnOldAndForNoState() {
        #expect(ProjectBoardTexts.unloadedText(.offline) == "Keine Verbindung. Dieses Projekt wurde auf diesem Gerät noch nicht geladen.")
        #expect(ProjectBoardTexts.unloadedText(.rateLimited) == ProjectProgressTexts.failureText(.rateLimited))
        #expect(ProjectBoardTexts.staleNote(.offline, isGitHub: true).hasSuffix("Verschieben geht erst wieder mit Verbindung."))
        #expect(ProjectBoardTexts.staleNote(.offline, isGitHub: false) == ProjectProgressTexts.failureText(.offline))
        #expect(!ProjectBoardTexts.title.isEmpty && !ProjectBoardTexts.columnPickerTitle.isEmpty && !ProjectBoardTexts.moveMenuTitle.isEmpty)
        #expect(!ProjectBoardTexts.moveButtonTitle.isEmpty && !ProjectBoardTexts.moveFailedTitle.isEmpty && !ProjectBoardTexts.notLoadedTitle.isEmpty)
    }

    // MARK: Colours

    @Test func everyOptionColourHasItsSystemColour() {
        let expected: [ProjectOptionColor: UIColor] = [.gray: .systemGray, .blue: .systemBlue, .green: .systemGreen, .yellow: .systemYellow,
                                                       .orange: .systemOrange, .red: .systemRed, .pink: .systemPink, .purple: .systemPurple]
        #expect(Set(expected.keys) == Set(ProjectOptionColor.allCases))
        for color in ProjectOptionColor.allCases { #expect(color.uiColor == expected[color]) }
    }
}

private extension ProjectBoardColumn {
    func with(open: [ProjectItemFact]) -> ProjectBoardColumn {
        var copy = self
        copy.open = open
        return copy
    }
}
