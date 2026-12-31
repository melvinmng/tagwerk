import Foundation
import TagwerkCore

/// The texts of the rule-based day planner (design §5.9, §5.10, §7, §12, §13): the reason of a placement, the reason a task
/// is left out, the warnings and the lines of the preview and of the applied plan. Whole sentences per case, so that
/// translations can inflect them.
enum DayPlanText {
    // MARK: Demand

    /// "niedrig", "mittel", "hoch": the demand as a word. The colour of a mark is only an addition (design §13).
    static func loadWord(_ level: CognitiveLoad?) -> String {
        switch level {
        case nil: String(localized: "keine Angabe")
        case .low?: String(localized: "niedrig")
        case .medium?: String(localized: "mittel")
        case .high?: String(localized: "hoch")
        }
    }

    /// "Anspruch hoch" for VoiceOver and the capsule of a block.
    static func loadPhrase(_ level: CognitiveLoad?) -> String {
        switch level {
        case nil: String(localized: "Anspruch ohne Angabe")
        case .low?: String(localized: "Anspruch niedrig")
        case .medium?: String(localized: "Anspruch mittel")
        case .high?: String(localized: "Anspruch hoch")
        }
    }

    static var movement: String { String(localized: "Bewegung") }
    static var movementUnavailable: String { String(localized: "Bewegung passt heute nicht in dein Zeitfenster.") }

    // MARK: Reasons

    static var historyAdjustment: String { String(localized: "Dauer nach Historie angepasst.") }

    static func manualBlockReason(adjusted: Bool) -> String {
        adjusted ? String(localized: "Block von Hand festgelegt. Gesamtaufwand nach Historie angepasst.")
            : String(localized: "Block von Hand festgelegt.")
    }

    static func explainEffort(_ reason: String, task: PlanInputTask?) -> String {
        guard task?.expectedMinutes != nil else { return reason }
        return historyAdjustment + " " + reason
    }

    /// The reason of one placement. `deadlineMinutes` is the wall-clock time of the deadline of a task with `deadline`.
    static func reason(for placement: DayPlacement, endMinutes: Int, deadlineMinutes: Int?, recoveryMinutes: Int,
                       calendar: Calendar, movement: MovementRule = MovementRule()) -> String {
        switch placement.reason {
        case .recovery:
            let from = DateText.time(minutes: movement.windowStartMinutes, calendar: calendar)
            let to = DateText.time(minutes: movement.windowEndMinutes, calendar: calendar)
            return String(localized: "Bewegung nach deiner Regel (\(from)–\(to)).")
        case .deadline:
            if let deadlineMinutes {
                let deadline = DateText.time(minutes: deadlineMinutes, calendar: calendar)
                let end = DateText.time(minutes: endMinutes, calendar: calendar)
                return String(localized: "Frist \(deadline) – endet \(end).")
            }
            return String(localized: "Mit Frist: der Block endet vor ihr.")
        case .pauseBefore:
            return String(localized: "Davor bleiben \(recoveryMinutes) min Erholung frei.")
        case .alternation:
            return String(localized: "Umgestellt, damit anspruchsvolle Aufgaben nicht direkt aufeinander folgen.")
        case .madeRoom:
            return String(localized: "Nach hinten gestellt, damit eine Aufgabe mit höherem Rang noch Platz findet.")
        case .firstFit:
            if let shorter = placement.earlierGapsShorterThan {
                return String(localized: "Nächste nach Rang, erste passende Lücke. Frühere Lücken sind kürzer als \(CapacityText.duration(shorter)).")
            }
            return String(localized: "Nächste nach Rang, erste passende Lücke.")
        }
    }

    /// Why a task got no block.
    static func leftOver(_ reason: LeftOverReason) -> String {
        switch reason {
        case .deadlineUnreachable(let longest):
            if longest <= 0 { return String(localized: "Bis zur Frist ist an diesem Tag keine Zeit frei.") }
            return String(localized: "Bis zur Frist sind höchstens \(CapacityText.duration(longest)) am Stück frei.")
        case .noGapLargeEnough(let needed, let longest):
            return String(localized: "Braucht \(CapacityText.duration(needed)) am Stück. Die längste freie Lücke hat \(CapacityText.duration(longest)).")
        case .takenByHigherRank(let needed, let longest):
            return String(localized: "Braucht \(CapacityText.duration(needed)) am Stück. Nach den ranghöheren Aufgaben ist die längste freie Lücke \(CapacityText.duration(longest)).")
        case .recoveryNotPlaced: return movementUnavailable
        case .validationFailed:
            return String(localized: "Die Prüfung hat diese Platzierung nicht zugelassen.")
        }
    }

    static var rejectedByUserReason: String { String(localized: "Von dir abgelehnt") }

    static func failedOnApplyReason(_ detail: String) -> String {
        String(localized: "Passt nicht mehr: \(detail)")
    }

    // MARK: Warnings

    /// One warning as a sentence. `title` names a task by its key.
    static func warning(_ warning: DayPlanWarning, title: (String) -> String) -> String {
        switch warning {
        case .strainStretch(_, _, _, let loadMinutes, let focusMinutes, let cause):
            let base = String(localized: "Anspruchsvolle Aufgaben hintereinander: \(loadMinutes) min bei einer Fokuslänge von \(focusMinutes) min.")
            switch cause {
            case .noAlternative?: return base + " " + String(localized: "Es gibt keine andere Lücke.")
            case .rankKept?: return base + " " + String(localized: "Die Reihenfolge nach Rang war wichtiger.")
            case .notExhaustive?: return base + " " + String(localized: "Eine bessere Anordnung wurde vielleicht nicht gefunden.")
            case nil: return base
            }
        case .longBlock(let key, let loadMinutes, let focusMinutes):
            return String(localized: "„\(title(key))“ allein verlangt \(loadMinutes) min bei einer Fokuslänge von \(focusMinutes) min.")
        case .recoveryNotPlaced: return movementUnavailable
        case .unratedShare(let unrated, let total):
            return String(localized: "\(unrated) von \(total) Aufgaben haben keinen Anspruch; die Abwechslung wirkt nur teilweise.")
        }
    }

    // MARK: Preview

    static func previewTitle(day: PlanDay, today: PlanDay) -> String {
        day == today ? String(localized: "Vorschlag für heute") : String(localized: "Vorschlag für diesen Tag")
    }

    static var originCaption: String { String(localized: "nach Regeln · ohne KI") }

    static func previewSummary(blocks: Int, minutes: Int) -> String {
        let count = blockCount(blocks)
        return String(localized: "\(count) · \(CapacityText.duration(minutes)) · noch nichts im Kalender")
    }

    static func leftOutSummary(_ entries: [UnscheduledTask], tasks: [TaskItem], defaultMinutes: Int) -> String {
        let minutes = entries.compactMap { entry in
            entry.adjustedRemainingMinutes ?? tasks.first { $0.id.key == entry.taskKey }
                .map { $0.estimateMinutes ?? defaultMinutes }
        }.reduce(0, +)
        return leftOutLine(count: entries.count, firstTitle: entries.first?.title, minutes: minutes)
    }

    static func leftOutLine(count: Int, firstTitle: String?, minutes: Int) -> String {
        if count == 1, let firstTitle {
            return String(localized: "1 Aufgabe passt nicht: \(firstTitle) (\(CapacityText.duration(minutes)))")
        }
        if count == 1 { return String(localized: "1 Aufgabe passt nicht (\(CapacityText.duration(minutes)))") }
        return String(localized: "\(count) Aufgaben passen nicht (\(CapacityText.duration(minutes)))")
    }

    static var outdatedHint: String {
        String(localized: "Seit dem Vorschlag hat sich etwas geändert. Der Vorschlag bleibt, wie er ist.")
    }

    static var noBlocksHint: String {
        String(localized: "Für diesen Tag gibt es nichts zu planen.")
    }

    static var nothingFitsHint: String {
        String(localized: "Keine der Aufgaben passt in die freie Zeit des Tages.")
    }

    // MARK: Applied plan

    static var appliedHeading: String { String(localized: "Plan angewendet") }

    private static func blockCount(_ blocks: Int) -> String {
        blocks == 1 ? String(localized: "1 Block") : String(localized: "\(blocks) Blöcke")
    }

    static func appliedDetail(time: String, blocks: Int) -> String {
        [time, blockCount(blocks)].joined(separator: " · ")
    }

    static func changedByHand(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 Block von Hand geändert. Es wird nichts neu berechnet.")
            : String(localized: "\(count) Blöcke von Hand geändert. Es wird nichts neu berechnet.")
    }

    static func appliedCount(applied: Int, total: Int) -> String {
        String(localized: "\(applied) von \(total) angewendet")
    }

    static func undoneNotice(kept: Int) -> String {
        switch kept {
        case 0: String(localized: "Plan zurückgenommen")
        case 1: String(localized: "Plan zurückgenommen · 1 geänderter Block bleibt")
        default: String(localized: "Plan zurückgenommen · \(kept) geänderte Blöcke bleiben")
        }
    }

    /// Spoken after a state change (design §13).
    static func previewAnnouncement(blocks: Int, warnings: Int, leftOver: Int) -> String {
        let proposal = blocks == 1 ? String(localized: "Vorschlag mit 1 Block") : String(localized: "Vorschlag mit \(blocks) Blöcken")
        let warningCount = warnings == 1 ? String(localized: "1 Warnung") : String(localized: "\(warnings) Warnungen")
        let remaining = leftOver == 1 ? String(localized: "1 Aufgabe nicht eingeplant")
                                      : String(localized: "\(leftOver) Aufgaben nicht eingeplant")
        return [proposal, warningCount, remaining].joined(separator: ", ")
    }

    static var appliedAnnouncement: String { String(localized: "Plan angewendet, Rückgängig verfügbar") }

    /// VoiceOver text of a rule-based block in the grid: title, time, demand and reason.
    static func blockAccessibility(title: String, time: String, load: CognitiveLoad?, reason: String) -> String {
        String(localized: "Vorschlag: \(title), \(time), \(loadPhrase(load)). Grund: \(reason)")
    }

    static var manualMark: String { String(localized: "von Hand") }
}
