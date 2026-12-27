import Foundation
import TagwerkCore

/// The wording of the project board (#355). Pure functions of the facts and the layout, so the sentences are tested without a view.
/// Names that come from GitHub (columns, fields, options, iterations, labels, views) are never translated; they are returned as they are.
enum ProjectBoardTexts {
    // MARK: Fixed texts

    /// The row on the project page and the title of the board page.
    static var title: String { String(localized: "Board") }
    static func openTitle(for source: TaskSource) -> String {
        source == .jira ? String(localized: "In Jira öffnen") : String(localized: "Auf GitHub öffnen")
    }
    /// The picker that replaces the column bar at accessibility text sizes.
    static var columnPickerTitle: String { String(localized: "Spalte") }
    static var moveMenuTitle: String { String(localized: "Verschieben nach") }
    /// The button at accessibility text sizes and the label of the "•••" menu.
    static var moveButtonTitle: String { String(localized: "Verschieben …") }
    static var moveFailedTitle: String { String(localized: "Verschieben nicht möglich") }
    static var notLoadedTitle: String { String(localized: "Board nicht geladen") }
    static var readOnlyNote: String { String(localized: "Nur lesbar: In diesem Projekt darfst du keine Einträge ändern.") }
    static var movingNeedsConnection: String { String(localized: "Verschieben geht erst wieder mit Verbindung.") }

    /// The VoiceOver action of a card: "Nach „Ready“ verschieben".
    static func moveAction(to column: String) -> String { String(localized: "Nach „\(column)“ verschieben") }

    /// What VoiceOver announces after a written move.
    static func moveAnnouncement(column: String, stateChange: ProjectBoardMove.StateChange?) -> String {
        switch stateChange {
        case .close?: String(localized: "Nach „\(column)“ verschoben, Issue geschlossen")
        case .reopen?: String(localized: "Nach „\(column)“ verschoben, Issue wieder geöffnet")
        case nil: String(localized: "Nach „\(column)“ verschoben")
        }
    }

    // MARK: Columns

    /// The name of a column. "Ohne Status", "Offen" and "Erledigt" are localised; a name from the source stays as it is.
    static func columnTitle(_ key: ProjectBoardColumn.Key, name: String?, fieldName: String?) -> String {
        switch key {
        case .noValue: String(localized: "Ohne \(fieldName ?? "")")
        case .open: String(localized: "Offen")
        case .done: String(localized: "Erledigt")
        case .option, .unknown: name ?? ""
        }
    }

    static func columnTitle(_ column: ProjectBoardColumn, fieldName: String?) -> String {
        columnTitle(column.key, name: column.name, fieldName: fieldName)
    }

    /// The name of the column field of a layout; `nil` in the completion layout.
    static func fieldName(of layout: ProjectBoardLayout) -> String? { layout.columnField?.name }

    /// The value VoiceOver reads after the name of a column: "2 Karten".
    static func columnValue(count: Int) -> String { String(localized: "\(count) Karte(n)") }

    /// An entry of the picker at accessibility text sizes: "Ready (2)".
    static func pickerEntry(_ column: ProjectBoardColumn, fieldName: String?) -> String {
        "\(columnTitle(column, fieldName: fieldName)) (\(column.count))"
    }

    /// The subtitle of the row "Board" on the project page: the columns that have cards, "Ready 2 · In progress 1 · Done 4". Empty
    /// without any card.
    static func entrySubtitle(columns: [ProjectBoardColumn], fieldName: String?) -> String {
        columns.filter { $0.count > 0 }.map { "\(columnTitle($0, fieldName: fieldName)) \($0.count)" }.joined(separator: " · ")
    }

    /// The column that is shown first: the first one with cards that is not "Ohne …", otherwise the first one.
    static func initialColumn(_ columns: [ProjectBoardColumn]) -> ProjectBoardColumn.Key? {
        let withCards = columns.first { $0.count > 0 && $0.key != .noValue }
        return (withCards ?? columns.first)?.key
    }

    /// The column that is shown: the chosen one while it exists, otherwise the first one with cards (a column can disappear after a
    /// reload, for example "Ohne Status" once its last card is moved).
    static func shownColumn(selected: ProjectBoardColumn.Key?, in columns: [ProjectBoardColumn]) -> ProjectBoardColumn.Key? {
        if let selected, columns.contains(where: { $0.key == selected }) { return selected }
        return initialColumn(columns)
    }

    static func noCards(in column: String) -> String { String(localized: "Keine Karten in „\(column)“") }

    /// The hint under the sentence of an empty column; `nil` when cards cannot be moved at all.
    static func emptyColumnHint(canMove: Bool, isAccessibilitySize: Bool) -> String? {
        guard canMove else { return nil }
        return isAccessibilitySize
            ? String(localized: "Wähle bei einer Karte „Verschieben nach“, um sie hierher zu legen.")
            : String(localized: "Ziehe eine Karte auf die Spalte oder wähle „Verschieben nach“.")
    }

    // MARK: Notes and states

    /// The notes of a board: the ones that belong above the cards and the footnote below them.
    struct Notes: Equatable {
        var leading: [String] = []
        var trailing: [String] = []
    }

    /// What the board says about itself: a project that is read-only (Z4), why a project or repository only has two columns (Q2), the
    /// closed-as-not-planned issues the two columns leave out, and the view of GitHub the board mirrors.
    /// `truncatedProject` is the title of a project whose items were not all loaded (the load hit its limit); it gets the sentence the
    /// overview of the projects uses for that case.
    static func notes(layout: ProjectBoardLayout, kind: ProjectProgressReference.Kind, hiddenNotPlanned: Int,
                      truncatedProject: String? = nil) -> Notes {
        var notes = Notes()
        if let truncatedProject {
            notes.leading.append(String(localized: "Bei „\(truncatedProject)“ wurden nicht alle Einträge geladen."))
        }
        switch layout.kind {
        case .field:
            if kind == .jira {
                notes.trailing.append(String(localized: "Zum direkten Verschieben muss Jira genau einen Übergang ins Ziel anbieten. Er darf keine weiteren Angaben erfordern."))
            } else if !layout.canMove { notes.leading.append(readOnlyNote) }
        case .completion:
            switch kind {
            case .gitHubProject:
                notes.leading.append(String(localized: "Dieses Projekt hat kein Feld „Status“. Das Board zeigt offene und erledigte Issues."))
            case .gitHubRepository:
                notes.leading.append(String(localized: "Ein Repository hat keinen Status. Das Board zeigt offene und erledigte Issues."))
            case .jira, .remindersList, .local: break
            }
        }
        if hiddenNotPlanned > 0 {
            notes.leading.append(String(localized: "\(hiddenNotPlanned) nicht geplante(s) Issue(s) ausgeblendet"))
        }
        if kind == .jira {
            if let view = layout.viewName {
                notes.trailing.append(String(localized: "Spalten wie im Jira-Board „\(view)“."))
            } else {
                notes.trailing.append(String(localized: "Die Spalten entsprechen den Jira-Status."))
            }
        } else if let view = layout.viewName {
            notes.trailing.append(String(localized: "Spalten und Felder wie in der Ansicht „\(view)“ auf GitHub."))
        }
        return notes
    }

    /// The text of a board that could not be loaded and has no stored state (Z2).
    static func unloadedText(_ failure: ProjectLoadFailure) -> String {
        failure == .offline
            ? String(localized: "Keine Verbindung. Dieses Projekt wurde auf diesem Gerät noch nicht geladen.")
            : ProjectProgressTexts.failureText(failure)
    }

    /// The orange note above an old state after a failed load (Z1); remote boards say that moving needs a connection.
    static func staleNote(_ failure: ProjectLoadFailure, isRemote: Bool) -> String {
        let reason = ProjectProgressTexts.failureText(failure)
        return isRemote ? reason + " " + movingNeedsConnection : reason
    }

    /// Why a card was not moved. `from` and `to` are the names of the columns of the move: a half-written move names the column the
    /// issue sits in on GitHub (closed but not moved: `from`; moved but still closed: `to`).
    static func failureText(_ failure: ProjectMoveFailure, repository: String?, from: String, to: String) -> String {
        let plain = String(localized: "Die Karte wurde nicht verschoben.")
        switch failure {
        case .offline: return String(localized: "Keine Verbindung. Die Karte wurde nicht verschoben.")
        case .notAllowed: return plain
        case .cannotClose:
            guard let repository else { return plain }
            return String(localized: "Zum Schließen dieses Issues fehlt dir das Recht im Repository „\(repository)“. Die Karte wurde nicht verschoben.")
        case .cannotReopen:
            guard let repository else { return plain }
            return String(localized: "Zum Öffnen dieses Issues fehlt dir das Recht im Repository „\(repository)“. Die Karte wurde nicht verschoben.")
        case .closedButNotMoved:
            return String(localized: "Das Issue ist geschlossen, steht aber noch in „\(from)“. Bitte prüfe es auf GitHub.")
        case .movedButStillClosed:
            return String(localized: "Das Issue steht in „\(to)“, ist aber noch geschlossen. Bitte prüfe es auf GitHub.")
        case .jira(let text): return text
        case .other(let text):
            guard let text, !text.isEmpty else { return plain }
            return plain + " " + text
        }
    }

    // MARK: Cards

    /// A mark under the title of a card: the due date, "blockiert". A warning is shown in orange, always with its text.
    struct CardTag: Equatable {
        var text: String
        var isWarning = false
    }

    /// One field of the view under the title of a card. `color` is the dot of a single-select option; the text itself is never coloured.
    struct CardFieldText: Equatable {
        var text: String
        var color: ProjectOptionColor?
    }

    /// The second line of a card (rule 14): "#332 · melvinmng · 4 h". The number is always there; the assignees, the repository and the
    /// estimate only when the view shows them. Several estimate fields give one estimate.
    static func cardMeta(_ fact: ProjectItemFact, layout: ProjectBoardLayout) -> String {
        var parts: [String] = []
        if let number = fact.number { parts.append("#\(number)") }
        var estimateShown = false
        for field in layout.cardFields {
            switch field.kind {
            case .assignees: parts.append(assigneesText(fact.assignees))
            case .repository: if let repository = fact.repository { parts.append(repository) }
            case .estimate:
                if !estimateShown, let minutes = fact.estimateMinutes, minutes > 0 {
                    parts.append(CapacityText.duration(minutes))
                    estimateShown = true
                }
            default: break
            }
        }
        return parts.joined(separator: " · ")
    }

    /// At most two names, then "+1"; "nicht zugewiesen" without any.
    static func assigneesText(_ assignees: [String]) -> String {
        guard !assignees.isEmpty else { return String(localized: "nicht zugewiesen") }
        let names = assignees.prefix(2).joined(separator: ", ")
        return assignees.count > 2 ? names + " +\(assignees.count - 2)" : names
    }

    /// The marks of a card, in this order: the date fields of the view ("Start date: 23. Nov."), the due date ("Frist 12. Dez.";
    /// overdue in orange with the word) and the state "blockiert". The dates stand together at the front, before the other fields.
    /// The due date is shown whatever fields the view shows: the cards are sorted by it, so it has to be visible.
    static func cardTags(_ fact: ProjectItemFact, layout: ProjectBoardLayout, now: Date, calendar: Calendar,
                         locale: Locale = .current) -> [CardTag] {
        var tags: [CardTag] = []
        for field in layout.cardFields where field.kind == .value {
            guard let id = field.fieldID, let value = fact.values.first(where: { $0.fieldID == id }),
                  case .date(let date) = value.content else { continue }
            tags.append(CardTag(text: "\(field.name): \(DueText.text(date, now: now, calendar: calendar, locale: locale))"))
        }
        if let due = fact.due {
            let day = DueText.text(due, now: now, calendar: calendar, locale: locale)
            if fact.isOpen, isOverdue(due, now: now, calendar: calendar) {
                tags.append(CardTag(text: String(localized: "Überfällig: Frist \(day)"), isWarning: true))
            } else {
                tags.append(CardTag(text: String(localized: "Frist \(day)")))
            }
        }
        if fact.isBlocked { tags.append(CardTag(text: String(localized: "blockiert"))) }
        if fact.isBlocker { tags.append(CardTag(text: String(localized: "blockiert andere"))) }
        return tags
    }

    /// A due date without a time is overdue from the next day on, one with a time from that time on.
    static func isOverdue(_ due: DueDate, now: Date, calendar: Calendar) -> Bool {
        due.startDate(in: calendar) < (due.hasTime ? now : calendar.startOfDay(for: now))
    }

    /// The fields of the view that are not in the second line or among the marks, in the order of the view (rule 14). Date fields are
    /// among the marks (`cardTags`). A field without a value is left out. A label is a mark of its own; every other field reads "Feldname: Wert".
    static func cardFields(_ fact: ProjectItemFact, layout: ProjectBoardLayout, now: Date, calendar: Calendar,
                           locale: Locale = .current) -> [CardFieldText] {
        var result: [CardFieldText] = []
        for field in layout.cardFields {
            func named(_ value: String) -> CardFieldText { CardFieldText(text: "\(field.name): \(value)") }
            switch field.kind {
            case .assignees, .repository, .due, .estimate: continue
            case .labels:
                result += fact.labels.map { CardFieldText(text: $0) }
            case .milestone:
                if let milestone = fact.milestone { result.append(named(milestone)) }
            case .issueType:
                if let type = fact.issueType { result.append(named(type)) }
            case .parentIssue:
                if let parent = fact.parent { result.append(named("#\(parent.number) \(parent.title)")) }
            case .subIssuesProgress:
                if let progress = fact.subIssues {
                    result.append(named(String(localized: "\(progress.completed) von \(progress.total)")))
                }
            case .linkedPullRequests:
                if !fact.linkedPullRequests.isEmpty { result.append(named(fact.linkedPullRequests.map { "#\($0)" }.joined(separator: ", "))) }
            case .value:
                guard let id = field.fieldID, let value = fact.values.first(where: { $0.fieldID == id }) else { continue }
                switch value.content {
                case .option(_, let name, let color): result.append(CardFieldText(text: "\(field.name): \(name)", color: color))
                case .iteration(_, let title): result.append(named(title))
                case .number(let number): result.append(named(number.formatted(.number.locale(locale))))
                case .date: continue
                case .text(let text): if !text.isEmpty { result.append(named(text)) }
                }
            }
        }
        return result
    }

    /// What VoiceOver reads for a card, as one element: title, number, assignees, the values of the fields, due date, estimate, state
    /// and column.
    static func cardAccessibilityLabel(_ fact: ProjectItemFact, layout: ProjectBoardLayout, column: String, now: Date, calendar: Calendar,
                                       locale: Locale = .current) -> String {
        var parts = [fact.title]
        if let number = fact.number { parts.append(String(localized: "Nummer \(number)")) }
        var estimateShown = false
        for field in layout.cardFields {
            switch field.kind {
            case .assignees:
                parts.append(fact.assignees.isEmpty ? assigneesText([]) : String(localized: "zugewiesen an \(fact.assignees.joined(separator: ", "))"))
            case .repository: if let repository = fact.repository { parts.append(repository) }
            case .estimate:
                if !estimateShown, let minutes = fact.estimateMinutes, minutes > 0 {
                    parts.append(String(localized: "Schätzung \(CapacityText.duration(minutes))"))
                    estimateShown = true
                }
            default: break
            }
        }
        parts += cardFields(fact, layout: layout, now: now, calendar: calendar, locale: locale).map(\.text)
        parts += cardTags(fact, layout: layout, now: now, calendar: calendar, locale: locale).map(\.text)
        if !fact.isOpen { parts.append(String(localized: "erledigt")) }
        parts.append(String(localized: "Spalte \(column)"))
        return parts.joined(separator: ", ")
    }
}
