import Foundation
import TagwerkCore

extension ExperimentKind {
    var title: String {
        switch self {
        case .buffer: String(localized: "Vorlesungspuffer")
        case .studyTime: String(localized: "Lernzeit")
        case .focusLength: String(localized: "Fokusblock")
        case .custom: String(localized: "Eigene Frage")
        }
    }

    var symbol: String {
        switch self {
        case .buffer: "pause.circle"
        case .studyTime: "sun.and.horizon"
        case .focusLength: "timer"
        case .custom: "pencil.line"
        }
    }

    func draft(start: PlanDay, calendar: Calendar) -> ExperimentPlan {
        switch self {
        case .buffer:
            ExperimentPlan(kind: self,
                           question: String(localized: "Bin ich abends entspannter, wenn ich nach der Vorlesung 30 Minuten frei lasse?"),
                           a: String(localized: "30 Min. freihalten"), b: String(localized: "Wie üblich planen"),
                           eligibility: String(localized: "Die letzte Vorlesung endet zur vereinbarten Zeit."),
                           metric: String(localized: "Wie entspannt bist du gerade?"),
                           low: String(localized: "Sehr angespannt"), high: String(localized: "Sehr entspannt"), start: start)
        case .studyTime:
            ExperimentPlan(kind: self,
                           question: String(localized: "Kann ich mich beim Lernen morgens besser konzentrieren als abends?"),
                           a: String(localized: "30 Min. ab \(DateText.time(minutes: 480, calendar: calendar)) lernen"),
                           b: String(localized: "30 Min. ab \(DateText.time(minutes: 1080, calendar: calendar)) lernen"),
                           eligibility: String(localized: "Gleiches Fach und ähnliche Aufgaben. Beide Zeiten sind möglich."),
                           metric: String(localized: "Wie konzentriert warst du beim Üben?"),
                           low: String(localized: "Gar nicht"), high: String(localized: "Sehr"), start: start)
        case .focusLength:
            ExperimentPlan(kind: self,
                           question: String(localized: "Bleibe ich bei einem kürzeren Fokusblock besser bei der Sache?"),
                           a: String(localized: "25 Min. Fokus"), b: String(localized: "50 Min. Fokus"),
                           eligibility: String(localized: "Erster Lernblock um \(DateText.time(minutes: 900, calendar: calendar)) mit ähnlichen Aufgaben."),
                           metric: String(localized: "Wie konzentriert warst du im Block?"),
                           low: String(localized: "Gar nicht"), high: String(localized: "Sehr"), start: start)
        case .custom:
            ExperimentPlan(kind: self, question: "", a: "", b: "", eligibility: "", metric: "",
                           low: String(localized: "Gar nicht"), high: String(localized: "Sehr"), start: start)
        }
    }

    var actualQuestion: String {
        switch self {
        case .buffer: String(localized: "Hattest du direkt nach der Vorlesung 30 Minuten frei?")
        case .studyTime: String(localized: "Wann hast du gelernt?")
        case .focusLength: String(localized: "Wie lang war der Fokusblock?")
        case .custom: String(localized: "Was hast du tatsächlich gemacht?")
        }
    }

    func answer(_ actual: ExperimentActual, calendar: Calendar) -> String {
        switch (self, actual) {
        case (.buffer, .a): String(localized: "Ja")
        case (.buffer, .b): String(localized: "Nein")
        case (.buffer, .other): String(localized: "Unklar")
        case (.studyTime, .a): DateText.time(minutes: 480, calendar: calendar)
        case (.studyTime, .b): DateText.time(minutes: 1080, calendar: calendar)
        case (.focusLength, .a): String(localized: "25 Min.")
        case (.focusLength, .b): String(localized: "50 Min.")
        case (.custom, .a): "A"
        case (.custom, .b): "B"
        case (_, .other): String(localized: "Anders")
        }
    }

    var cancelled: String {
        self == .buffer ? String(localized: "Vorlesung entfallen") : String(localized: "Anlass entfallen")
    }
}

extension ExperimentPlan {
    func timeWindow(calendar: Calendar) -> String {
        let start = DateText.time(minutes: lectureEnd, calendar: calendar)
        let end = DateText.time(minutes: (lectureEnd + 30) % 1440, calendar: calendar)
        return "\(start)–\(end)"
    }

    func period(through last: PlanDay, calendar: Calendar) -> String {
        "\(DateText.numericDate(start, calendar: calendar)) – \(DateText.numericDate(last, calendar: calendar))"
    }
}

extension ExperimentContext {
    var title: String {
        switch self {
        case .exam: String(localized: "Prüfung")
        case .littleSleep: String(localized: "Wenig Schlaf")
        case .timePressure: String(localized: "Zeitdruck")
        case .other: String(localized: "Anderes")
        }
    }
}

extension ExperimentConclusion {
    var title: String {
        switch self {
        case .tryA: String(localized: "A im Alltag ausprobieren")
        case .tryB: String(localized: "B im Alltag ausprobieren")
        case .repeatComparison: String(localized: "Noch einmal vergleichen")
        case .undecided: String(localized: "Offenlassen")
        }
    }
}

extension PersonalExperiment {
    func status(on today: PlanDay) -> String {
        if details.stoppedOn != nil { return String(localized: "Vorzeitig beendet") }
        if today > end { return String(localized: "Abgeschlossen") }
        if firstDay > today { return String(localized: "Geplant") }
        return String(localized: "Läuft")
    }

    var coverage: String { String(localized: "\(rated) von \(dayCount) Tagen bewertet") }

    func dayStatus(_ entry: ExperimentDay, today: PlanDay) -> String {
        if afterStop(entry.day) { return String(localized: "Nach Abbruch") }
        if entry.omission == .skipped { return String(localized: "Ausgelassen") }
        if entry.omission == .cancelled { return plan.kind.cancelled }
        if let rating = entry.rating { return String(localized: "\(rating) von 5") }
        if entry.day > today { return String(localized: "Geplant") }
        if entry.day == today { return String(localized: "Offen") }
        return String(localized: "Keine Bewertung")
    }
}

enum ExperimentText {
    static var saveError: String {
        String(localized: "Die Änderung konnte nicht gespeichert werden. Die bisherigen Werte bleiben erhalten.")
    }

    static var privacy: String {
        String(localized: "Nur verschlüsselte Tagwerk-Sicherungen enthalten deine Experimente. Bei aktiviertem iCloud-Abgleich werden auch Fragen, Antworten und Fazit über deine private iCloud synchronisiert. Gerätesicherungen des Systems können sie enthalten.")
    }

    static func date(_ day: PlanDay, calendar: Calendar) -> String {
        "\(DateText.shortWeekday(day, calendar: calendar)) \(DateText.numericDate(day, calendar: calendar))"
    }
}
