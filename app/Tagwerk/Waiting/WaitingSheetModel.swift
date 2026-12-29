import Foundation
import Observation
import TagwerkCore

/// The state of the sheet "Warte auf …": what is entered, and every text and decision the sheet derives from it. A plain model
/// without views, so the rules are tested without a screen.
@MainActor
@Observable
final class WaitingSheetModel {
    /// The choices of "Nachfassen am".
    enum FollowUpChoice: Hashable {
        /// A quick choice, that many days from today (`WaitingRule.quickFollowUpDays`).
        case days(Int)
        case beforeDue(Int)
        /// A day picked with "Datum …".
        case date(PlanDay)
        /// No follow-up date.
        case none
    }

    struct QuickChoice: Identifiable, Hashable {
        var choice: FollowUpChoice
        var title: String
        /// A short stable word for tests and the accessibility identifier ("1", "3", "7", "14", "date", "none").
        var key: String
        var id: String { key }
    }

    let tasks: [TaskItem]
    /// Recurring tasks of a selection that were left out.
    let skippedRecurring: Int
    let existing: WaitingMarkValue?
    private let defaultDays: Int
    let today: PlanDay
    let calendar: Calendar
    let locale: Locale
    /// Keep a snapshot per task. The editor can move a deadline before the user saves.
    private var plannedDays: [TaskID: PlanDay] = [:]
    private var blockCounts: [TaskID: Int] = [:]
    private var editorDue: DueDate?
    private var selectedChoice: FollowUpChoice

    /// The remote dependency is read-only. Only the local follow-up can be changed here.
    var isGitHubFollowUp: Bool {
        guard tasks.count == 1, let task = tasks.first, task.id.source.isRemote else { return false }
        return existing?.isGitHubFollowUp ?? (task.blockerLogins != nil)
    }

    var personName: String
    /// Set while the text equals the name of a picked friend.
    private(set) var friendID: UUID?
    private var pickedName: String?
    var note: String
    var choice: FollowUpChoice {
        get { selectedChoice }
        set { updateSchedule(choice: newValue, due: editorDue) }
    }
    /// Deleting calendar blocks cannot be undone. Each form starts with deletion off.
    var deleteFutureBlocks = false

    init(tasks: [TaskItem], skippedRecurring: Int = 0, existing: WaitingMarkValue? = nil, defaultDays: Int, today: PlanDay,
         calendar: Calendar, locale: Locale = .current, plannedDayOf: (TaskID) -> PlanDay? = { _ in nil },
         blockCountOf: (TaskID) -> Int = { _ in 0 }) {
        self.defaultDays = defaultDays
        self.tasks = tasks
        self.editorDue = tasks.first?.due
        self.skippedRecurring = skippedRecurring
        self.existing = existing
        self.today = today
        self.calendar = calendar
        self.locale = locale
        self.personName = existing?.personName ?? ""
        self.friendID = existing?.friendID
        self.pickedName = existing?.friendID == nil ? nil : existing?.personName
        self.note = existing?.note ?? ""
        let choice: FollowUpChoice
        if let lead = existing?.leadDays, lead > 0, tasks.first?.due != nil {
            choice = .beforeDue(lead)
        } else if let existing {
            choice = Self.choice(for: existing.followUp, today: today, calendar: calendar)
        } else if defaultDays <= 0 {
            choice = .none
        } else if tasks.contains(where: { $0.due != nil }) {
            choice = .beforeDue(defaultDays)
        } else if WaitingRule.quickFollowUpDays.contains(defaultDays) {
            choice = .days(defaultDays)
        } else {
            choice = .date(today.adding(days: defaultDays, calendar: calendar))
        }
        self.selectedChoice = choice
        for task in tasks {
            if let day = plannedDayOf(task.id), day >= today { plannedDays[task.id] = day }
            blockCounts[task.id] = blockCountOf(task.id)
        }
    }

    private static func choice(for followUp: PlanDay?, today: PlanDay, calendar: Calendar) -> FollowUpChoice {
        guard let followUp else { return .none }
        let distance = today.days(to: followUp, calendar: calendar)
        return WaitingRule.quickFollowUpDays.contains(distance) ? .days(distance) : .date(followUp)
    }

    // MARK: Entered values

    /// The day of the follow-up, `nil` for "Ohne".
    var followUp: PlanDay? {
        followUp(for: editorDue)
    }

    private func followUp(for due: DueDate?) -> PlanDay? {
        switch choice {
        case .beforeDue(let days):
            WaitingDefaultFollowUp.date(days: days, due: due, since: existing?.since ?? today, calendar: calendar)
        case .days(let count): today.adding(days: count, calendar: calendar)
        case .date(let day): day
        case .none: nil
        }
    }

    /// The text of the person field changed: the link to a friend holds only while the text stays the friend's name.
    func personTextChanged() {
        if let pickedName, personName != pickedName { friendID = nil; self.pickedName = nil }
    }

    func pick(_ suggestion: WaitingPersonSuggestions.Suggestion) {
        personName = suggestion.name
        friendID = suggestion.friendID
        pickedName = suggestion.friendID == nil ? nil : suggestion.name
    }

    var draft: WaitingDraft {
        let lead: Int?
        if case .beforeDue(let days) = choice {
            lead = days
        } else if editorDue == nil, existing?.followUp == followUp, let days = existing?.leadDays, days > 0 {
            lead = days
        } else {
            lead = nil
        }
        return WaitingDraft(personName: personName, friendID: friendID, note: note, followUp: followUp, leadDays: lead)
    }

    /// The tasks the mark is set on (a selection leaves recurring ones out before it gets here).
    var taskCount: Int { tasks.count }

    // MARK: Follow-up choices

    /// Offer deadline offsets first. Explicit offsets from today always remain available.
    var quickChoices: [QuickChoice] {
        var result = WaitingRule.quickFollowUpDays.map { count -> QuickChoice in
            let weekday = DateText.shortWeekday(today.adding(days: count, calendar: calendar), calendar: calendar, locale: locale)
            let title: String = switch count {
            case 1: String(localized: "Morgen · \(weekday)")
            case 3: String(localized: "In 3 Tagen · \(weekday)")
            case 7: String(localized: "In 1 Woche · \(weekday)")
            default: String(localized: "In 2 Wochen · \(weekday)")
            }
            return QuickChoice(choice: .days(count), title: title, key: "\(count)")
        }
        let hasDeadline = tasks.count == 1 ? editorDue != nil : tasks.contains { $0.due != nil }
        if hasDeadline {
            var offsets = WaitingRule.quickFollowUpDays
            for days in [defaultDays, existing?.leadDays ?? 0] where days > 0 && !offsets.contains(days) {
                offsets.append(days)
            }
            let before = offsets.sorted().map { days in
                QuickChoice(choice: .beforeDue(days), title: WaitingDefaultFollowUp.title(days: days), key: "before-\(days)")
            }
            result.insert(contentsOf: before, at: 0)
        }
        result.append(QuickChoice(choice: .date(pickedDate), title: String(localized: "Datum …"), key: "date"))
        result.append(QuickChoice(choice: .none, title: String(localized: "Ohne"), key: "none"))
        return result
    }

    /// The picker offers future dates only. Opening an overdue mark must not move its follow-up.
    var pickedDate: PlanDay {
        max(earliestDay, followUp ?? today.adding(days: 7, calendar: calendar))
    }

    /// Whether the chip belongs to the current choice ("Datum …" holds every date that is not a quick choice).
    func isSelected(_ quick: QuickChoice) -> Bool {
        switch (quick.choice, choice) {
        case (.date, .date(let day)): day >= earliestDay
        default: quick.choice == choice
        }
    }

    /// The first day a follow-up can be set to (tomorrow).
    var earliestDay: PlanDay { today.adding(days: 1, calendar: calendar) }

    /// The chosen day, spelled out ("Do., 17. Dez."); empty for "Ohne".
    var chosenDayText: String {
        if tasks.count > 1, case .beforeDue = choice {
            return String(localized: "Je Aufgabe nach Fälligkeit, ohne Frist ab heute")
        }
        guard let followUp else { return "" }
        let day = WaitingText.dayText(followUp, calendar: calendar, locale: locale)
        return followUp < today ? String(localized: "überfällig seit \(day)") : day
    }

    // MARK: Hint, planning and footer

    func updateEditorDue(_ due: DueDate?) {
        var choice = self.choice
        if due == nil, case .beforeDue(let days) = choice {
            choice = .days(days)
        } else if editorDue == nil, due != nil, existing == nil, defaultDays > 0, choice == .days(defaultDays) {
            choice = .beforeDue(defaultDays)
        }
        updateSchedule(choice: choice, due: due)
    }

    /// Compare the final deadline and follow-up together. A hidden switch must not restore an earlier deletion choice.
    private func updateSchedule(choice: FollowUpChoice, due: DueDate?) {
        guard choice != selectedChoice || due != editorDue else { return }
        let previous = deleteFutureBlocks ? blockDeletionTaskIDs : nil
        editorDue = due
        selectedChoice = choice
        if let previous, previous != blockDeletionTaskIDs { deleteFutureBlocks = false }
    }

    private var restingTasks: [TaskItem] {
        tasks.filter { rests(withDue: tasks.count == 1 ? editorDue : $0.due) }
    }

    private var blockDeletionTaskIDs: Set<TaskID> {
        Set(restingTasks.compactMap { (blockCounts[$0.id] ?? 0) > 0 ? $0.id : nil })
    }

    private var futureBlockCount: Int {
        restingTasks.reduce(0) { $0 + (blockCounts[$1.id] ?? 0) }
    }

    /// "Bis dahin ruht die Aufgabe." or, when the own due day comes first, the day the task comes back at the latest.
    var hint: String {
        let many = tasks.count > 1
        if !many, case .beforeDue = choice, let editorDue, PlanDay(editorDue) <= today {
            return String(localized: "Die Aufgabe ist bereits fällig und bleibt sichtbar.")
        }
        if !many, let followUp, followUp <= today {
            return String(localized: "Das Nachfassdatum ist erreicht: Die Aufgabe steht unter „Nachfassen“.")
        }
        if isGitHubFollowUp { return String(localized: "Die Aufgabe bleibt sichtbar und kann manuell geplant werden.") }
        if many, case .beforeDue = choice, restingTasks.count == tasks.count {
            return String(localized: "Bis dahin ruhen die Aufgaben.")
        }
        if many && restingTasks.count < tasks.count {
            return String(localized: "Bereits fällige Aufgaben bleiben sichtbar. Nur die übrigen Aufgaben ruhen.")
        }
        if !many, let editorDue {
            let dueDay = PlanDay(editorDue)
            if dueDay <= today {
                return String(localized: "Die Aufgabe ist bereits fällig und bleibt sichtbar.")
            }
            let due = WaitingText.dayText(dueDay, calendar: calendar, locale: locale)
            if followUp.map({ dueDay < $0 }) ?? true {
                return String(localized: "Fällig \(due): Die Aufgabe kommt spätestens dann zurück.")
            }
        }
        if followUp != nil {
            return many ? String(localized: "Bis dahin ruhen die Aufgaben.") : String(localized: "Bis dahin ruht die Aufgabe.")
        }
        return many
            ? String(localized: "Ohne Nachfassdatum ruhen die Aufgaben, bis du sie zurückholst.")
            : String(localized: "Ohne Nachfassdatum ruht die Aufgabe, bis du sie zurückholst.")
    }

    /// Whether the single task rests after saving when its due date is `due` (the editor may have changed it).
    func rests(withDue due: DueDate?) -> Bool {
        !isGitHubFollowUp && WaitingRule.state(followUp: followUp(for: due), due: due, today: today) == .dormant
    }

    /// The section "Planung": only when saving puts a task to rest that has a planned day from today on or future time blocks.
    var showsPlanning: Bool {
        restingTasks.contains { plannedDays[$0.id] != nil || (blockCounts[$0.id] ?? 0) > 0 }
    }

    /// "Geplant für heute wird entfernt" / "Geplante Tage ab heute werden entfernt"; `nil` without a planned day.
    var plannedDaysText: String? {
        let days = Set(restingTasks.compactMap { plannedDays[$0.id] })
        guard let first = days.first else { return nil }
        if days.count > 1 || tasks.count > 1 { return String(localized: "Geplante Tage ab heute werden entfernt") }
        let day: String
        switch today.days(to: first, calendar: calendar) {
        case 0: day = String(localized: "heute")
        case 1: day = String(localized: "morgen")
        default: day = WaitingText.dayText(first, calendar: calendar, locale: locale)
        }
        return String(localized: "Geplant für \(day) wird entfernt")
    }

    /// "2 künftige Zeitblöcke löschen" / "1 künftigen Zeitblock löschen"; `nil` without future blocks.
    var futureBlocksText: String? {
        guard futureBlockCount > 0 else { return nil }
        return futureBlockCount == 1
            ? String(localized: "1 künftigen Zeitblock löschen")
            : String(localized: "\(futureBlockCount) künftige Zeitblöcke löschen")
    }

    /// Whether the blocks are deleted when saving: the switch is on and the task rests.
    var deletesBlocks: Bool { deleteFutureBlocks && futureBlockCount > 0 }

    /// "Nur in Tagwerk. Es wird nichts gesendet." and what the source keeps showing.
    var footer: String {
        let base = String(localized: "Nur in Tagwerk. Es wird nichts gesendet.")
        let sources = Set(tasks.map(\.id.source))
        if sources == [.reminders] { return base + " " + String(localized: "Die Erinnerungen-App zeigt die Aufgabe unverändert.") }
        if sources == [.jira] { return base + " " + String(localized: "Der Jira-Vorgang bleibt unverändert.") }
        if sources == [.github] { return base + " " + String(localized: "GitHub zeigt das Issue unverändert.") }
        if sources.count > 1 || sources.contains(.reminders) || sources.contains(.github) {
            return base + " " + String(localized: "Die Quellen zeigen die Aufgaben unverändert.")
        }
        return base
    }

    /// "1 wiederkehrende Aufgabe wird übersprungen"; `nil` when nothing was left out.
    var skippedText: String? {
        switch skippedRecurring {
        case 0: nil
        case 1: String(localized: "1 wiederkehrende Aufgabe wird übersprungen")
        default: String(localized: "\(skippedRecurring) wiederkehrende Aufgaben werden übersprungen")
        }
    }

    /// The head of the sheet: the title of the task, or "3 Aufgaben".
    var headTitle: String {
        tasks.count == 1 ? tasks[0].title : String(localized: "\(tasks.count) Aufgaben")
    }

    /// "Lokal · fällig Fr., 18. Dez." under the title of a single task.
    var headDetail: String? {
        guard tasks.count == 1 else { return nil }
        let task = tasks[0]
        var parts = [task.container.name]
        if let due = task.due {
            parts.append(String(localized: "fällig \(WaitingText.dayText(PlanDay(due), calendar: calendar, locale: locale))"))
        }
        return parts.joined(separator: " · ")
    }
}
