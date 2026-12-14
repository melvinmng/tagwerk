import Foundation
import TagwerkCore

/// Texts and small rules of the rating "Anspruch" (day planner design §4.2, §12): the field is called "Anspruch" because "Aufwand"
/// means the duration in the app (DT1a). Levels appear as words; colour is only an addition.
enum TaskLoadText {
    /// The four choices of the editor, in order: no rating, then the three levels.
    static let choices: [CognitiveLoad?] = [nil, .low, .medium, .high]

    /// "Keine Angabe", "Niedrig", "Mittel", "Hoch": the label of a choice.
    static func choiceName(_ level: CognitiveLoad?) -> String {
        switch level {
        case nil: String(localized: "Keine Angabe")
        case .low?: String(localized: "Niedrig")
        case .medium?: String(localized: "Mittel")
        case .high?: String(localized: "Hoch")
        }
    }

    /// The short mark on the segment of a choice: a dash for "no rating", else the level name.
    static func segmentTitle(_ level: CognitiveLoad?) -> String {
        level == nil ? "–" : choiceName(level)
    }

    /// The raw name of a choice for accessibility identifiers.
    static func identifierName(_ level: CognitiveLoad?) -> String { level?.rawValue ?? "none" }

    /// Where the rating comes from, next to the title of the row. `listName` is the name of the list whose default applies.
    static func caption(for rated: RatedLoad?, listName: String) -> String {
        switch rated?.source {
        case nil: String(localized: "keine Angabe")
        case .manual?: String(localized: "von dir gesetzt")
        case .derived?: String(localized: "Standard der Liste „\(listName)“")
        case .ai?: String(localized: "von der KI geschätzt")
        }
    }

    /// The footer under the row: what the current state means.
    static func footer(for rated: RatedLoad?) -> String {
        switch rated?.source {
        case nil:
            String(localized: "Ohne Angabe zählt die Aufgabe für den Planer weder als anstrengend noch als Entlastung.")
        case .manual?:
            String(localized: "Wie viel Konzentration die Aufgabe verlangt. Deine Angabe geht jeder anderen vor.")
        case .derived?:
            String(localized: "Für diese Aufgabe gilt der Standard ihrer Liste. Tippe eine Stufe an, um sie hier festzulegen.")
        case .ai?:
            String(localized: "Geschätzt, weil du die KI-Einstufung eingeschaltet hast. Tippe eine Stufe an, um sie zu bestätigen oder zu ändern.")
        }
    }

    /// The value of the menu entry in the context menu of a task: the level, or "keine Angabe".
    static func menuValue(for rated: RatedLoad?) -> String {
        rated.map { choiceName($0.level) } ?? String(localized: "keine Angabe")
    }

    /// The announcement after a choice from the context menu.
    static func announcement(for level: CognitiveLoad?) -> String {
        switch level {
        case nil: String(localized: "Anspruch entfernt")
        case .low?: String(localized: "Anspruch niedrig gesetzt")
        case .medium?: String(localized: "Anspruch mittel gesetzt")
        case .high?: String(localized: "Anspruch hoch gesetzt")
        }
    }
}

/// A change of the rating that waits for "Sichern" in the editor.
enum PendingTaskLoad: Equatable {
    /// The person chose a level.
    case set(CognitiveLoad)
    /// The person chose "Keine Angabe": the own rating is removed.
    case clear

    init(choice: CognitiveLoad?) {
        if let choice { self = .set(choice) } else { self = .clear }
    }
}

extension DayPlannerSettings {
    /// The effective rating of a task of this list: its own rating, else the default of the list, else a stored AI estimate (only
    /// while AI rating is on), else none (design §4.2).
    func rating(inContainer containerID: String, stored: StoredTaskLoad?) -> RatedLoad? {
        resolveLoad(manual: stored?.source == .manual ? stored?.level : nil,
                    listDefault: loadDefaults[containerID],
                    ai: stored?.source == .ai ? stored?.level : nil,
                    aiEnabled: aiRatingEnabled)
    }
}

extension TaskLoadStore {
    /// The stored rating after a pending change of the editor: what the store would hold once the change is saved.
    func stored(for id: TaskID, applying pending: PendingTaskLoad?, at date: Date = .now) -> StoredTaskLoad? {
        switch pending {
        case nil: stored(for: id)
        case .set(let level)?: StoredTaskLoad(level: level, source: .manual, updatedAt: date)
        case .clear?: nil
        }
    }

    /// Writes a change that waited for "Sichern". A change that does not alter anything leaves the store untouched.
    func apply(_ pending: PendingTaskLoad, to id: TaskID, at date: Date = .now) {
        switch pending {
        case .set(let level):
            // An AI estimate confirmed with the same level turns into the person's own rating.
            if let current = stored(for: id), current.source == .manual, current.level == level { return }
            setManual(level, for: id, at: date)
        case .clear:
            setManual(nil, for: id, at: date)
        }
    }
}

/// The lists of the page "Tagesplaner" that can carry a default rating.
enum TaskLoadLists {
    /// The lists to offer: the Reminders lists and the lists of the tasks that are loaded (repositories, "Lokal"), once per list
    /// identifier, sorted by name. A list that has a default but no task loaded keeps showing, so the default stays reachable.
    static func containers(reminderLists: [TaskContainer], loaded: [TaskContainer], withDefaults defaults: [String: CognitiveLoad]) -> [TaskContainer] {
        var byID: [String: TaskContainer] = [:]
        for container in reminderLists + loaded where byID[container.id] == nil { byID[container.id] = container }
        for (id, _) in defaults where byID[id] == nil {
            byID[id] = TaskContainer(id: id, name: String(localized: "Unbekannte Liste"), colorHex: nil)
        }
        return byID.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
